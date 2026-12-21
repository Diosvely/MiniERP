-- =====================================================================
-- erp.goods_unknown_shrink · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.goods_unknown_shrink(p_initial numeric, p_purchases numeric, p_theoretical numeric, p_known numeric, p_final numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select p_initial + p_purchases - p_theoretical - p_known - p_final $function$
;
