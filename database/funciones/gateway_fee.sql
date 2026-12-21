-- =====================================================================
-- erp.gateway_fee · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.gateway_fee(p_card numeric, p_pct numeric, p_fixed numeric, p_operations integer)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select round(p_card * p_pct / 100, 2) + round(p_fixed * p_operations, 2) $function$
;
