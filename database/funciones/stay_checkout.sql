-- =====================================================================
-- erp.stay_checkout · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case 0133_online_store_case 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stay_checkout(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_ids uuid[]; v_company uuid; v_partner uuid; v_tax text; v_date date; v_collect boolean := coalesce((p->>'collect')::boolean, true);
  s record; a record; b record; x jsonb; v_lines jsonb := '[]'::jsonb; v_inv uuid; v_inv_no text; v_total numeric; v_dep numeric;
  v_entry uuid; v_pay uuid; v_fy erp.fiscal_years; v_partner_acc uuid; v_dep_acc uuid; v_desc text;
  v_codes text; v_old numeric;
begin
  v_ids := case when jsonb_typeof(p->'stay_ids') = 'array' then (select array_agg(value::uuid) from jsonb_array_elements_text(p->'stay_ids'))
                else array[nullif(p->>'stay_id', '')::uuid] end;
  if v_ids is null or array_length(v_ids, 1) is null or v_ids[1] is null then raise exception 'Choose the stay to invoice'; end if;
  select min(company_id::text)::uuid into v_company from erp.stays where id = any (v_ids);
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to invoice stays in this company'; end if;
  if (select count(distinct company_id) from erp.stays where id = any (v_ids)) > 1
     or (select count(distinct partner_id) from erp.stays where id = any (v_ids)) > 1
     or (select count(distinct tax_code) from erp.stays where id = any (v_ids)) > 1 then
    raise exception 'One invoice: the stays must be of the same customer and tax rate';
  end if;
  if (select count(*) from erp.stays where id = any (v_ids)) <> array_length(v_ids, 1) then raise exception 'Unknown stay'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || v_company));
  for s in select * from erp.stays where id = any (v_ids) loop
    if s.status = 'invoiced' then raise exception 'Stay % is already invoiced', s.code; end if;
    if s.status = 'no_show' then raise exception 'Stay % was a no-show: there is nothing to invoice', s.code; end if;
    if s.status = 'cancelled' then raise exception 'Stay % is cancelled', s.code; end if;
    if s.collect_model = 'virtual_card' and v_collect then raise exception 'Stay % is paid with a virtual card: charge the card instead', s.code; end if;   -- v1.8.0
  end loop;
  select partner_id, tax_code, max(check_out), string_agg(code, ', ' order by code) into v_partner, v_tax, v_date, v_codes
  from erp.stays where id = any (v_ids) group by partner_id, tax_code;
  v_date := coalesce(nullif(btrim(p->>'date'), '')::date, v_date);
  if exists (select 1 from erp.stays where id = any (v_ids) and v_date < check_out - 1) then
    raise exception 'The check-out invoice goes from the last night on: % has nights after %', v_codes, to_char(v_date, 'DD/MM/YYYY');
  end if;
  v_fy := erp.open_year_of(v_company, v_date);

  -- 1. Se revierte lo devengado en meses anteriores (la factura lleva la estancia entera)
  for a in select ac.* from erp.stay_accruals ac where ac.stay_id = any (v_ids) and ac.reversal_entry_id is null order by ac.year, ac.month loop
    perform erp.adjust_reverse(a.entry_id, v_date, 'Salida facturada: se revierte el devengo');
    update erp.stay_accruals set reversal_entry_id = (select reversed_by from erp.journal_entries where id = a.entry_id) where id = a.id;
  end loop;

  -- 2. Las líneas: una por parte de cada paquete, sobre el total de ese paquete (un solo redondeo)
  for b in select st.bundle_id, sum(st.rooms * (st.check_out - st.check_in)) as nights, sum(st.rooms * (st.check_out - st.check_in) * st.price) as amount
           from erp.stays st where st.id = any (v_ids) group by st.bundle_id order by 1 loop
    for x in select * from jsonb_array_elements(erp.bundle_split(b.bundle_id, b.amount)) loop
      if (x->>'amount')::numeric <> 0 then
        v_lines := v_lines || jsonb_build_object('account_no', x->>'account_no', 'amount', (x->>'amount')::numeric, 'tax_code', v_tax,
          'description', (x->>'name') || ' · ' || b.nights || ' noches');
      end if;
    end loop;
  end loop;
  -- 0133 · AF-138: los depósitos se descuentan en la factura, con su IGIC ya declarado al cobrarlos: el que tiene su factura de
  -- anticipo la señala; el de la apertura (cobrado el año anterior) va directo contra la 438
  v_dep_acc := erp.adjust_account(v_company, '438', 'Anticipos de clientes');
  for s in select * from erp.stays st where st.id = any (v_ids) and st.deposit > 0 and (st.deposit_invoice_id is not null or st.deposit_entry_id is null) order by st.code loop
    v_lines := v_lines || (jsonb_build_object('account_no', (select g.account_no from erp.gl_accounts g where g.id = v_dep_acc), 'amount', s.deposit,
      'tax_code', v_tax, 'description', 'Depósito de la reserva ' || s.code || ', ya facturado')
      || case when s.deposit_invoice_id is null then '{}'::jsonb else jsonb_build_object('advance_invoice_id', s.deposit_invoice_id) end);
  end loop;
  v_desc := 'Estancia ' || v_codes;
  perform set_config('erp.stay_engine', 'on', true);
  select invoice_id, invoice_no into v_inv, v_inv_no from erp.post_invoice(jsonb_build_object('company_id', v_company, 'invoice_type', 'sale',
    'document_kind', 'invoice', 'partner_id', v_partner, 'invoice_date', v_date, 'description', v_desc, 'lines', v_lines));
  perform set_config('erp.stay_engine', 'off', true);
  select total_amount into v_total from erp.invoices where id = v_inv;

  -- 3. Los depósitos registrados antes de la v0.94.0 (sin factura de anticipo) se aplican como cobro: 438 D / 430 H
  select coalesce(sum(deposit), 0), coalesce(sum(deposit) filter (where deposit_invoice_id is null and deposit_entry_id is not null), 0)
    into v_dep, v_old from erp.stays where id = any (v_ids);
  if v_old > v_total then raise exception 'The deposits (%) are more than the invoice (%)', v_old, v_total; end if;
  if v_old > 0 then
    select gl_account_id into v_partner_acc from erp.business_partners where id = v_partner;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_company, v_fy.id, v_date, 'Depósito aplicado en la factura ' || v_inv_no, v_inv_no) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
      (v_entry, v_company, 1, v_dep_acc, v_old, 0, v_partner, 'Depósito de la reserva'),
      (v_entry, v_company, 2, v_partner_acc, 0, v_old, v_partner, 'Se descuenta de la factura ' || v_inv_no);
    perform erp.post_entry(v_entry);
    insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
    values (v_company, 'collection', v_partner, v_date, v_dep_acc, v_old, 'Depósito aplicado (438)', v_entry) returning id into v_pay;
    insert into erp.payment_applications (payment_id, invoice_id, company_id, amount) values (v_pay, v_inv, v_company, v_old);
  end if;

  -- 4. Lo que falta se cobra al salir (el turoperador paga a su plazo)
  if v_collect and v_total - v_old > 0 then
    perform erp.post_payment(jsonb_build_object('company_id', v_company, 'payment_type', 'collection', 'partner_id', v_partner,
      'payment_date', v_date, 'cash_account_no', erp.bank_account_of(v_company, p->>'bank_account_no'),
      'applications', jsonb_build_array(jsonb_build_object('invoice_id', v_inv, 'amount', v_total - v_old))));
  end if;
  update erp.stays set status = 'invoiced', invoice_id = v_inv, applied_payment_id = v_pay where id = any (v_ids);
  return jsonb_build_object('invoice_id', v_inv, 'invoice_no', v_inv_no, 'total', v_total, 'deposit', v_dep,
    'collected', case when v_collect then v_total - v_old else 0 end, 'lines', v_lines);
end $function$
;
