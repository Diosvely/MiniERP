-- =====================================================================
-- erp.bill_label · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_label(p_instrument text, p_no text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case p_instrument when 'bill' then 'Letra ' else 'Pagaré ' end || p_no;
$function$
;
