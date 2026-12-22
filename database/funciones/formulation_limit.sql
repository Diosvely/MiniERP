-- =====================================================================
-- erp.formulation_limit · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.formulation_limit(p_company uuid, p_year integer)
 RETURNS date
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((select f.formulated_on from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
                  (select (y.ending_date + 1 + interval '3 months' - interval '1 day')::date from erp.fiscal_years y where y.company_id = p_company and y.year = p_year));
$function$
;
