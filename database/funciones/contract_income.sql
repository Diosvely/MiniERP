-- =====================================================================
-- erp.contract_income · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contract_income(p_price numeric, p_cost numeric, p_estimated numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when p_estimated > 0 then round(p_price * least(p_cost / p_estimated, 1), 2) end $function$
;
