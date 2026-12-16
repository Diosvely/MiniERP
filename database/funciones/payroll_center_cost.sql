-- =====================================================================
-- erp.payroll_center_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.payroll_center_cost(p_run uuid)
 RETURNS TABLE(employee_id uuid, center_id uuid, hours numeric, amount numeric, indemnity numeric, holidays numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with r as (select * from erp.payroll_runs where id = p_run),
  s as (
    select ps.employee_id, ps.salary + ps.extra_accrual + ps.ss_employer - x.hol - x.comp as cost,
           ps.indemnity, x.hol + x.comp as holidays
    from erp.payslips ps join r on r.id = ps.run_id
    cross join lateral (
      select coalesce(sum(l.amount) filter (where r.kind = 'termination' and l.section = 'earning' and l.concept = 'holidays'), 0) as hol,
             coalesce(sum(l.amount) filter (where r.kind = 'termination' and l.section = 'employer' and l.concept like 'comp\_%'), 0) as comp
      from erp.payslip_lines l where l.run_id = ps.run_id and l.employee_id = ps.employee_id) x),
  h as (
    select s.*, ph.center_id, ph.normal_hours + ph.extra_hours as hrs,
           sum(ph.normal_hours + ph.extra_hours) over (partition by s.employee_id) as tot,
           row_number() over (partition by s.employee_id order by cc.sort, cc.code) as k,
           count(*) over (partition by s.employee_id) as n
    from s join r on true
    join erp.payroll_hours ph on ph.employee_id = s.employee_id and ph.period = r.period
    join erp.cost_centers cc on cc.id = ph.center_id
    where ph.normal_hours + ph.extra_hours > 0),
  shares as (select h.*, round(h.cost * h.hrs / h.tot, 2) as share from h)
  select x.employee_id, x.center_id, x.hrs,
         case when x.k = x.n then x.cost - coalesce(sum(x.share) over (partition by x.employee_id order by x.k rows between unbounded preceding and 1 preceding), 0)
              else x.share end,
         case when x.k = 1 then x.indemnity else 0 end, case when x.k = 1 then x.holidays else 0 end
  from shares x
  union all
  select s.employee_id, null, 0, s.cost, s.indemnity, s.holidays from s where not exists (select 1 from h where h.employee_id = s.employee_id);
$function$
;
