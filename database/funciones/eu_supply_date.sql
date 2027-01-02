-- =====================================================================
-- erp.eu_supply_date · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.eu_supply_date(p_operation date, p_invoice date, p_posting date)
 RETURNS date
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_operation is null then p_posting else least(p_invoice, (date_trunc('month', p_operation) + interval '1 month 14 days')::date) end;
$function$
;
