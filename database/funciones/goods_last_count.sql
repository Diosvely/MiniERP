-- =====================================================================
-- erp.goods_last_count · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.goods_last_count(p_company uuid)
 RETURNS erp.goods_counts
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select c.* from erp.goods_counts c where c.company_id = p_company and c.status = 'posted' order by c.year desc, c.month desc limit 1;
$function$
;
