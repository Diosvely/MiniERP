-- =====================================================================
-- erp.order_idle_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_idle_cost(p_fixed numeric, p_actual numeric, p_normal numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when p_normal > 0 and p_actual < p_normal then round(p_fixed * (1 - p_actual / p_normal), 2) else 0 end;
$function$
;
