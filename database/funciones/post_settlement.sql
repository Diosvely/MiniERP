-- =====================================================================
-- erp.post_settlement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_settlement(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(btrim(p->>'date'), '')::date;
  v_gross numeric := round(nullif(btrim(p->>'gross'), '')::numeric, 2);
  v_com numeric := round(coalesce(nullif(btrim(p->>'commission'), '')::numeric, 0), 2);
  v_ref numeric := round(coalesce(nullif(btrim(p->>'refunds'), '')::numeric, 0), 2);
  v_net numeric := round(nullif(btrim(p->>'net'), '')::numeric, 2);
  i erp.payment_intermediaries; v_fy erp.fiscal_years; v_pend numeric; v_pref numeric; v_bank uuid;
  v_entry uuid; v_id uuid; v_no int; v_n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register settlements in this company'; end if;
  select * into i from erp.payment_intermediaries where company_id = v_company and code = upper(btrim(p->>'intermediary'));
  if i.id is null then raise exception 'Choose the intermediary of the settlement'; end if;
  if v_date is null then raise exception 'Choose the date of the settlement'; end if;
  if v_gross is null or v_gross <= 0 then raise exception 'Write what the intermediary collected'; end if;
  if v_com < 0 or v_ref < 0 then raise exception 'The commission and the refunds cannot be negative'; end if;
  if v_net is null then raise exception 'Write the net amount that reaches the bank'; end if;
  if v_net <> v_gross - v_com - v_ref then
    raise exception 'The settlement does not add up: % − % − % = %, not %', v_gross, v_com, v_ref, v_gross - v_com - v_ref, v_net;
  end if;
  if v_net < 0 then raise exception 'The net of the settlement cannot be negative'; end if;
  v_fy := erp.open_year_of(v_company, v_date);
  perform pg_advisory_xact_lock(hashtext('settlements/' || v_company));
  -- lo que ha cobrado y no ha liquidado (a la fecha y, si hay liquidaciones posteriores, también después)
  v_pend := least(erp.account_balance_in_year(i.account_id, v_fy.id, v_date), erp.account_balance_in_year(i.account_id, v_fy.id, v_fy.ending_date));
  if v_gross > v_pend then
    raise exception 'The settlement does not add up: % has collected % and not yet settled, not %', i.name, v_pend, v_gross;
  end if;
  select coalesce(sum(r.total), 0) into v_pref from erp.sales_returns r
  where r.intermediary_id = i.id and r.settlement_id is null and r.return_date <= v_date;
  if v_ref <> v_pref then
    raise exception 'The settlement does not add up: the returns registered and not yet settled are %, not %', v_pref, v_ref;
  end if;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_date, 'Liquidación de ' || i.name, 'LIQ-' || i.code || '-' || to_char(v_date, 'YYYYMMDD')) returning id into v_entry;
  if v_net > 0 then
    v_bank := erp.retail_account(v_company, erp.bank_account_of(v_company, p->>'bank_account_no'), '572', 'Banco');
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, v_bank, v_net, 0, 'Neto que llega al banco');
  end if;
  if v_com > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, i.commission_account_id, v_com, 0, 'Comisión que retiene');
  end if;
  if v_ref > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    select v_entry, v_company, v_n, bp.gl_account_id, v_ref, 0, bp.id, 'Reembolsos que ya hizo a los clientes'
    from erp.business_partners bp where bp.id = erp.cash_customer(v_company);
  end if;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n + 1, i.account_id, 0, v_gross, i.partner_id, 'Ventas que cobró por la empresa');
  v_no := erp.post_entry(v_entry);
  insert into erp.settlements (company_id, intermediary_id, settlement_date, gross, commission, refunds, net, entry_id)
  values (v_company, i.id, v_date, v_gross, v_com, v_ref, v_net, v_entry) returning id into v_id;
  update erp.sales_returns set settlement_id = v_id where intermediary_id = i.id and settlement_id is null and return_date <= v_date;
  return jsonb_build_object('id', v_id, 'entry_no', v_no, 'gross', v_gross, 'commission', v_com, 'refunds', v_ref, 'net', v_net,
    'pending', v_pend - v_gross);
end $function$
;
