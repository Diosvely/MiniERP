-- =====================================================================
-- erp.save_statement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_statement(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_acc  erp.gl_accounts;
  v_from date := (p->>'period_from')::date;
  v_to   date := (p->>'period_to')::date;
  v_open numeric;
  v_id   uuid;
  l      jsonb;
  v_n    int := 0;
  v_sum  numeric := 0;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to change this company'; end if;
  select g.* into v_acc from erp.gl_accounts g join erp.cash_accounts ca on ca.gl_account_id = g.id
  where g.company_id = v_company and g.account_no = p->>'account_no' and ca.kind = 'bank' and ca.active;
  if not found then raise exception 'Choose an open bank account (572-575)'; end if;
  if v_from is null or v_to is null or v_to < v_from then raise exception 'Choose a valid period'; end if;
  if jsonb_array_length(coalesce(p->'lines', '[]')) = 0 then raise exception 'The statement has no lines'; end if;
  perform erp.check_statement_period(v_acc.id, v_from, v_to);
  v_open := coalesce(nullif(p->>'opening_balance', '')::numeric, erp.statement_opening(v_acc.id, v_from));
  insert into erp.bank_statements (company_id, gl_account_id, period_from, period_to, opening_balance, closing_balance, source)
  values (v_company, v_acc.id, v_from, v_to, v_open, v_open, 'manual') returning id into v_id;
  for l in select x from jsonb_array_elements(p->'lines') with ordinality t(x, i) order by (x->>'booking_date')::date, i loop
    v_n := v_n + 1;
    if nullif(l->>'booking_date', '') is null or (l->>'booking_date')::date not between v_from and v_to then
      raise exception 'Statement line %: the date must be within the period', v_n;
    end if;
    if coalesce(nullif(l->>'amount', '')::numeric, 0) = 0 then raise exception 'Statement line %: the amount cannot be zero', v_n; end if;
    insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount, reference)
    values (v_company, v_id, v_n, (l->>'booking_date')::date, nullif(l->>'value_date', '')::date,
            left(coalesce(nullif(btrim(l->>'concept'), ''), '—'), 120), round((l->>'amount')::numeric, 2), nullif(l->>'reference', ''));
    v_sum := v_sum + round((l->>'amount')::numeric, 2);
  end loop;
  if nullif(p->>'closing_balance', '') is not null and round((p->>'closing_balance')::numeric, 2) <> v_open + v_sum then
    raise exception 'The closing balance does not match: opening % plus the lines gives %', v_open, v_open + v_sum;
  end if;
  update erp.bank_statements set closing_balance = v_open + v_sum where id = v_id;
  return v_id;
end $function$
;
