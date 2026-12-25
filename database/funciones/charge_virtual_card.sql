-- =====================================================================
-- erp.charge_virtual_card · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.charge_virtual_card(p_stay uuid, p_date date DEFAULT NULL::date, p_fee_pct numeric DEFAULT 1.5, p_bank_account text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare s erp.stays; v_date date; v_inv uuid; v_no text; v_total numeric; v_fee numeric; v_bank uuid; v_client uuid; v_fy erp.fiscal_years; v_entry uuid; v_entry_no int; v_pay uuid; v_desc text;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_write(s.company_id) then raise exception 'No permission to register stays in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || s.company_id));
  select * into s from erp.stays where id = p_stay;
  if s.collect_model <> 'virtual_card' then raise exception 'Stay % is not paid with a virtual card', s.code; end if;
  if s.status in ('cancelled', 'no_show') then raise exception 'Stay % did not take place: there is nothing to charge', s.code; end if;
  if p_fee_pct is null or p_fee_pct < 0 or p_fee_pct >= 100 then raise exception 'The bank fee goes from 0 to less than 100 %%'; end if;
  v_date := coalesce(p_date, s.check_out);
  if v_date < s.check_out then raise exception 'The virtual card is charged from the check-out on (%)', to_char(s.check_out, 'DD/MM/YYYY'); end if;
  v_fy := erp.open_year_of(s.company_id, v_date);
  v_inv := coalesce(s.invoice_id, (erp.stay_checkout(jsonb_build_object('stay_id', s.id, 'date', v_date, 'collect', false))->>'invoice_id')::uuid);
  select o.pending, o.invoice_no into v_total, v_no from erp.open_items(s.company_id, '9999-12-31') o where o.invoice_id = v_inv;
  if coalesce(v_total, 0) <= 0 then raise exception 'The invoice of stay % is already collected', s.code; end if;
  v_fee := round(v_total * p_fee_pct / 100, 2);
  select g.id into v_bank from erp.gl_accounts g where g.company_id = s.company_id and g.account_type = 'posting' and g.account_no = erp.bank_account_of(s.company_id, p_bank_account);
  if v_bank is null or (select left(g.account_no, 3) from erp.gl_accounts g where g.id = v_bank) <> '572' then raise exception 'Choose the bank account (572)'; end if;
  select b.gl_account_id into v_client from erp.business_partners b where b.id = s.partner_id;
  v_desc := 'Cobro con tarjeta virtual de la factura ' || v_no || ' · ' || s.code;
  -- el banco abona el neto y se queda su comisión; la factura queda cobrada entera
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no) values (s.company_id, v_fy.id, v_date, v_desc, v_no) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values (v_entry, s.company_id, 1, v_bank, v_total - v_fee, 0, 'Abono del banco');
  if v_fee > 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values (v_entry, s.company_id, 2, erp.adjust_account(s.company_id, '626', 'Servicios bancarios (comisiones de tarjeta)'), v_fee, 0, 'Comisión del banco');
  end if;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values (v_entry, s.company_id, case when v_fee > 0 then 3 else 2 end, v_client, 0, v_total, s.partner_id, 'La agencia paga la factura ' || v_no);
  v_entry_no := erp.post_entry(v_entry);
  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
  values (s.company_id, 'collection', s.partner_id, v_date, v_bank, v_total - v_fee, v_desc, v_entry) returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount) values (v_pay, v_inv, s.company_id, v_total);
  return jsonb_build_object('stay_id', s.id, 'code', s.code, 'invoice_id', v_inv, 'invoice_no', v_no, 'total', v_total, 'fee', v_fee, 'bank', v_total - v_fee, 'entry_no', v_entry_no);
end $function$
;
