-- =====================================================================
-- erp.loan_year_end_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0062_loans 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.loan_year_end_preview(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r jsonb := '[]'; l erp.loans; pos jsonb; a jsonb; v_late record;
begin
  if not erp.can_read(p_company) then raise exception 'No permission to read this company'; end if;
  -- 0167: los que debían dinero a esa fecha, aunque hoy estén pagados
  for l in select * from erp.loans where company_id = p_company and status <> 'cancelled' and start_date <= p_date order by code loop
    pos := erp.loan_position(l.id, p_date);
    continue when (pos->>'paid')::int >= l.periods;
    select jsonb_agg(to_jsonb(x) order by x.n) into a from erp.loan_accrual_rows(l.id, p_date) x;
    select min(x.due_date) filter (where x.overdue) as due, count(*) filter (where x.overdue) as n, coalesce(sum(x.amount), 0) as amount,
           (array_agg(x.n order by x.n desc))[1] as last_n, (array_agg(x.days order by x.n desc))[1] as days, (array_agg(x.fraction order by x.n desc))[1] as fraction
      into v_late from jsonb_to_recordset(coalesce(a, '[]')) as x(n int, due_date date, overdue boolean, days int, fraction numeric, amount numeric);
    r := r || jsonb_build_object('loan_id', l.id, 'code', l.code, 'kind', l.kind, 'description', l.description,
      'accrual', v_late.amount, 'accrual_n', v_late.last_n, 'accruals', coalesce(a, '[]'), 'fraction', v_late.fraction, 'days', v_late.days,
      'overdue', v_late.n > 0, 'overdue_due_date', v_late.due, 'overdue_count', v_late.n,
      'later', (select min(e.event_date) from erp.loan_events e where e.loan_id = l.id and e.status = 'posted' and e.event_date > p_date),
      'short_now', (pos->>'short')::numeric, 'short_target', erp.loan_short_target(l.id, p_date),
      'reclassification', erp.loan_short_target(l.id, p_date) - (pos->>'short')::numeric,
      'outstanding', (pos->>'short')::numeric + (pos->>'long')::numeric, 'accrued', (pos->>'accrued')::numeric);
  end loop;
  return jsonb_build_object('date', p_date, 'loans', r,
    'accrual_total', (select coalesce(sum((x->>'accrual')::numeric), 0) from jsonb_array_elements(r) x),
    'reclassification_total', (select coalesce(sum((x->>'reclassification')::numeric), 0) from jsonb_array_elements(r) x),
    'overdue', (select count(*) from jsonb_array_elements(r) x where (x->>'overdue')::boolean));
end $function$
;
