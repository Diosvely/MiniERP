-- =====================================================================
-- erp.return_goods_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.return_goods_cost(p_returns numeric, p_cost_pct numeric, p_resale_pct numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select round(p_returns * p_cost_pct / 100 * p_resale_pct / 100, 2) $function$
;
