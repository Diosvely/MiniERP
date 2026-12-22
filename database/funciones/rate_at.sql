-- =====================================================================
-- erp.rate_at · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.rate_at(p_company uuid, p_grade text, p_date date)
 RETURNS erp.rate_cards
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select r.* from erp.rate_cards r where r.company_id = p_company and r.code = p_grade and r.valid_from <= p_date order by r.valid_from desc limit 1;
$function$
;
