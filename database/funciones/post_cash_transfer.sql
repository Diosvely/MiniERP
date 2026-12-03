-- =====================================================================
-- erp.post_cash_transfer · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances   →   la vigente es la de 0103_treasury_accounts_transfers_advances
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_cash_transfer(p jsonb)
 RETURNS TABLE(transfer_id uuid, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'transfer_date')::date;
  v_amount  numeric := round((p->>'amount')::numeric, 2);
  v_from    erp.gl_accounts;
  v_to      erp.gl_accounts;
  v_fy      uuid;
  v_entry   uuid;
  v_desc    text;
  v_id      uuid;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_date is null then raise exception 'The transfer date is required'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The amount must be greater than zero'; end if;
  select g.* into v_from from erp.gl_accounts g join erp.cash_accounts ca on ca.gl_account_id = g.id
  where g.company_id = v_company and g.account_no = p->>'from_account_no' and ca.active;
  if not found then raise exception 'Choose an active cash account to transfer from'; end if;
  select g.* into v_to from erp.gl_accounts g join erp.cash_accounts ca on ca.gl_account_id = g.id
  where g.company_id = v_company and g.account_no = p->>'to_account_no' and ca.active;
  if not found then raise exception 'Choose an active cash account to transfer to'; end if;
  if v_from.id = v_to.id then raise exception 'Choose two different accounts'; end if;

  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;
  v_desc := coalesce(nullif(btrim(p->>'description'), ''), 'Traspaso ' || v_from.account_no || ' → ' || v_to.account_no);
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (v_company, v_fy, v_date, left(v_desc, 250)) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
    (v_entry, v_company, 1, v_to.id, v_amount, 0),
    (v_entry, v_company, 2, v_from.id, 0, v_amount);
  entry_no := erp.post_entry(v_entry);
  insert into erp.cash_transfers (company_id, transfer_date, from_account_id, to_account_id, amount, description, entry_id)
  values (v_company, v_date, v_from.id, v_to.id, v_amount, v_desc, v_entry) returning id into v_id;
  transfer_id := v_id;
  return next;
end $function$
;
