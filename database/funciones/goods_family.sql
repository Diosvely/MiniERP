-- =====================================================================
-- erp.goods_family · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.goods_family(p_company uuid, p_ref text)
 RETURNS erp.goods_families
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select f.* from erp.goods_families f where f.company_id = p_company
    and (f.code = upper(btrim(p_ref)) or f.id::text = btrim(p_ref)) limit 1;
$function$
;
