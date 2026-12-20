-- =====================================================================
-- erp.fa_months · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_months(p_from date, p_to date)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select (extract(year from age(p_to + 1, p_from)) * 12 + extract(month from age(p_to + 1, p_from)))::int;
$function$
;
