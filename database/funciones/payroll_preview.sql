-- =====================================================================
-- erp.payroll_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.payroll_preview(p_company uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_period date; v_start date; v jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'The month is required'; end if;
  v_period := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  v_start := date_trunc('month', p_month)::date;
  with emp as (
    select x.*, erp.payslip_calc(x.id, v_period) as c from erp.employees x
    where x.company_id = p_company and x.hire_date <= v_period and (x.end_date is null or x.end_date >= v_start)
      and (x.contract_type <> 'fixed_discontinuous' or erp.activity_days(x.id, v_start, v_period) > 0)),   -- v1.10.0
  rows as (
    select e.code, e.name, (e.c->>'salary')::numeric as salary, (e.c->>'extra_accrual')::numeric as extra,
           (e.c->>'ss_employer')::numeric as ss, (e.c->>'employer_cost')::numeric as cost,
           exists (select 1 from erp.terminations t where t.employee_id = e.id and t.status = 'posted'
                   and t.termination_date between v_start and v_period) as leaving
    from emp e)
  select jsonb_build_object('period', v_period, 'status', 'draft',
           'posted', exists (select 1 from erp.payroll_runs r where r.company_id = p_company and r.period = v_period
                             and r.kind = 'monthly' and r.status = 'posted'),
           'hours', exists (select 1 from erp.payroll_hours h where h.company_id = p_company and h.period = v_period),
           'employees', coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'salary', salary, 'extra_accrual', extra,
                          'ss_employer', ss, 'employer_cost', cost, 'leaving', leaving) order by code), '[]'),
           'gross', coalesce(sum(salary + extra), 0), 'ss_employer', coalesce(sum(ss), 0), 'employer_cost', coalesce(sum(cost), 0))
  into v from rows;
  -- v1.10.0 · quién está en inactividad ese mes
  v := v || jsonb_build_object('inactive', (select coalesce(jsonb_agg(jsonb_build_object('code', x.code, 'name', x.name,
      'since', (select max(a.end_date) + 1 from erp.activity_periods a where a.employee_id = x.id and a.status <> 'cancelled' and a.end_date < v_start),
      'next', (select min(a.start_date) from erp.activity_periods a where a.employee_id = x.id and a.status <> 'cancelled' and a.start_date > v_period)) order by x.code), '[]')
    from erp.employees x where x.company_id = p_company and x.contract_type = 'fixed_discontinuous' and x.hire_date <= v_period and (x.end_date is null or x.end_date >= v_start)
      and erp.activity_days(x.id, v_start, v_period) = 0));
  return v;
end $function$
;
