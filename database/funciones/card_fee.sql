-- =====================================================================
-- erp.card_fee · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.card_fee(p_card numeric, p_pct numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select round(p_card * p_pct / 100, 2) $function$
;
