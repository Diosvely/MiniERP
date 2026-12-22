-- =====================================================================
-- erp.realization · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.realization(p_income numeric, p_standard numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when p_standard > 0 then round(p_income / p_standard * 100, 2) end $function$
;
