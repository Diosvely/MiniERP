-- =====================================================================
-- erp.form_349_period · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0052_forms_347_349 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.form_349_period(p_company uuid, p_year integer, p_quarter integer)
 RETURNS text
 LANGUAGE sql
 STABLE
AS $function$
  select case when bool_or(p.kind <> 'quarter') then 'monthly' else 'quarterly' end from erp.form_349_periods(p_company, p_year) p where p.quarter = p_quarter;
$function$
;
