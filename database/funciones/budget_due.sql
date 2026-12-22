-- =====================================================================
-- erp.budget_due · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_due(p_year integer, p_month integer, p_day integer, p_days integer)
 RETURNS date
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select least(make_date(p_year, p_month, 1) + greatest(p_day, 1) - 1, (make_date(p_year, p_month, 1) + interval '1 month')::date - 1) + coalesce(p_days, 0);
$function$
;
