-- =====================================================================
-- erp.activity_days · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.activity_days(p_employee uuid, p_from date, p_to date)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when e.contract_type <> 'fixed_discontinuous' then greatest(least(p_to, coalesce(e.end_date, p_to)) - greatest(p_from, e.hire_date) + 1, 0)
              else coalesce((select sum(greatest(least(p_to, coalesce(a.end_date, p_to), coalesce(e.end_date, p_to)) - greatest(p_from, a.start_date, e.hire_date) + 1, 0))
                             from erp.activity_periods a where a.employee_id = e.id and a.status <> 'cancelled'), 0)::int end
  from erp.employees e where e.id = p_employee;
$function$
;
