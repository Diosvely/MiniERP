-- =====================================================================
-- erp.capacity_temp_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_temp_cost(p_days integer, p_hours_day numeric, p_wage numeric, p_ss_pct numeric, p_calendar_days integer, p_severance_days numeric)
 RETURNS TABLE(pay numeric, severance numeric, total numeric)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select q.pay, q.sev, q.pay + q.sev
  from (select round(p_days * p_hours_day * p_wage * (1 + p_ss_pct / 100), 2) as pay, round(p_severance_days * p_hours_day * p_wage * p_calendar_days / 365, 2) as sev) q;
$function$
;
