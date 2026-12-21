-- =====================================================================
-- erp.return_adjustment · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.return_adjustment(p_target numeric, p_opening numeric, p_used numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select p_target - (p_opening - p_used) $function$
;
