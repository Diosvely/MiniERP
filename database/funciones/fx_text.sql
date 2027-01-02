-- =====================================================================
-- erp.fx_text · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_text(p_amount numeric, p_currency text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$ select trim(to_char(p_amount, 'FM999999999990.00')) || p_currency $function$
;
