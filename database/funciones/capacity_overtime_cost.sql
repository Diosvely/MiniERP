-- =====================================================================
-- erp.capacity_overtime_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_overtime_cost(p_hours numeric, p_wage numeric, p_overtime_pct numeric, p_ss_pct numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select round(p_hours * round(p_wage * p_overtime_pct / 100, 2) * (1 + p_ss_pct / 100), 2);
$function$
;
