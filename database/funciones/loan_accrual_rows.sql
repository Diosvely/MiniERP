-- =====================================================================
-- erp.loan_accrual_rows · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.loan_accrual_rows(p_loan uuid, p_date date)
 RETURNS TABLE(n integer, due_date date, overdue boolean, days integer, fraction numeric, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with l as (select * from erp.loans where id = p_loan and start_date <= p_date),
  paid as (select (erp.loan_position(p_loan, p_date)->>'paid')::int as k),
  s as (select x.*, coalesce(prev.due_date + 1, l.start_date) as since, coalesce(prev.balance, l.net_amount) as owed, l.effective_rate, l.start_date, l.first_due_date, l.frequency
        from l cross join paid join erp.loan_schedule x on x.loan_id = l.id and x.n > paid.k
        left join erp.loan_schedule prev on prev.loan_id = l.id and prev.n = x.n - 1
        where coalesce(prev.due_date + 1, l.start_date) <= p_date),
  f as (select s.*, erp.loan_days360(s.since, p_date + 1) as d,
               -- una primera cuota antes de tiempo lleva todo su interés en menos días
               case when s.n = 1 and s.first_due_date < (s.start_date + make_interval(months => 12 / s.frequency))::date - 1
                    then least(360 / s.frequency, greatest(1, erp.loan_days360(s.start_date, s.first_due_date + 1))) else 360 / s.frequency end as period from s)
  select f.n, f.due_date, f.due_date <= p_date, f.d, round(least(1, greatest(0, f.d::numeric / f.period)), 6),
         greatest(0, case when f.due_date <= p_date then f.interest
                          else least(f.interest, round(f.owed * (power(1 + f.effective_rate, least(1, greatest(0, f.d::numeric / f.period))) - 1), 2)) end
                     - coalesce((select sum(e.amount) from erp.loan_events e where e.loan_id = p_loan and e.kind = 'accrual' and e.n = f.n and e.status = 'posted' and e.event_date <= p_date), 0))
  from f order by f.n;
$function$
;
