-- =====================================================================
-- erp.fx_difference · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency   →   la vigente es la de 0130_foreign_currency
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_difference(p_type text, p_book_eur numeric, p_cash_eur numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when p_type in ('collection', 'sale') then p_cash_eur - p_book_eur else p_book_eur - p_cash_eur end
$function$
;
