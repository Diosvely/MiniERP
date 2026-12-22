-- =====================================================================
-- erp.contract_provision · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contract_provision(p_price numeric, p_estimated numeric, p_cost numeric, p_income numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when p_estimated > p_price then greatest(p_estimated - p_price - (p_cost - p_income), 0) else 0 end $function$
;
