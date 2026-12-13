-- =====================================================================
-- erp.payroll_center_split · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0116_payroll_agreement 0118_payroll_termination   →   la vigente es la de 0118_payroll_termination
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.payroll_center_split(p_run uuid)
 RETURNS TABLE(employee_id uuid, center_id uuid, center_code text, hours numeric, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with r as (select * from erp.payroll_runs where id = p_run and erp.can_read(company_id)),
  s as (select ps.employee_id, ps.salary + ps.extra_accrual + ps.indemnity + ps.ss_employer as cost
        from erp.payslips ps join r on r.id = ps.run_id),
  h as (select s.employee_id, s.cost, ph.center_id, cc.code, cc.sort, ph.normal_hours + ph.extra_hours as hrs,
               sum(ph.normal_hours + ph.extra_hours) over (partition by s.employee_id) as tot,
               row_number() over (partition by s.employee_id order by cc.sort, cc.code) as k,
               count(*) over (partition by s.employee_id) as n
        from s join r on true
        join erp.payroll_hours ph on ph.employee_id = s.employee_id and ph.period = r.period
        join erp.cost_centers cc on cc.id = ph.center_id
        where ph.normal_hours + ph.extra_hours > 0),
  shares as (select h.*, round(h.cost * h.hrs / h.tot, 2) as share from h)
  select x.employee_id, x.center_id, x.code, x.hrs,
         case when x.k = x.n then x.cost - coalesce(sum(x.share) over (partition by x.employee_id order by x.k rows between unbounded preceding and 1 preceding), 0)
              else x.share end
  from shares x
  union all
  select s.employee_id, null, null, 0, s.cost from s where not exists (select 1 from h where h.employee_id = s.employee_id);
$function$
;
