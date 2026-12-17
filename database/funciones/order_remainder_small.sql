-- =====================================================================
-- erp.order_remainder_small · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_remainder_small(p_remainder numeric, p_applied numeric)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select p_applied <= 0 or abs(p_remainder) <= round(p_applied * 0.05, 2);
$function$
;
