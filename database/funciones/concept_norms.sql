-- =====================================================================
-- erp.concept_norms · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0155_ontology   →   la vigente es la de 0155_ontology
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.concept_norms(p_concept text, p_company uuid DEFAULT NULL::uuid)
 RETURNS TABLE(source text, issuer text, title text, ref text, title_en text, ref_en text, url text, tax text, checked date, official_update date)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select s.key, s.issuer, s.title, coalesce(l.ref, s.ref), s.title_en, coalesce(l.ref_en, s.ref_en), s.url, s.tax, s.checked, s.official_update
  from erp.concept_sources l join erp.sources s on s.key = l.source
  where l.concept = p_concept
    and (p_company is null or s.tax is null or s.tax = erp.company_tax_type(p_company))
  order by l.sort;
$function$
;
