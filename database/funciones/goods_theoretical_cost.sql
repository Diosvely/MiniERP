-- =====================================================================
-- erp.goods_theoretical_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.goods_theoretical_cost(p_sales numeric, p_margin_pct numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select round(p_sales * (1 - p_margin_pct / 100), 2) $function$
;
