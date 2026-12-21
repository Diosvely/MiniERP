-- =====================================================================
-- erp.contribution_per_order · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contribution_per_order(p_contribution numeric, p_orders numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when p_orders > 0 then round(p_contribution / p_orders, 2) end $function$
;
