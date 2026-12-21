-- =====================================================================
-- erp.fx_to_eur · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency   →   la vigente es la de 0130_foreign_currency
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_to_eur(p_amount numeric, p_rate numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select round(p_amount / p_rate, 2) $function$
;
