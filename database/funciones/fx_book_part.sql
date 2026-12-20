-- =====================================================================
-- erp.fx_book_part · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency   →   la vigente es la de 0130_foreign_currency
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_book_part(p_pending_eur numeric, p_pending_fc numeric, p_amount_fc numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when p_amount_fc = p_pending_fc then p_pending_eur else round(p_pending_eur * p_amount_fc / p_pending_fc, 2) end
$function$
;
