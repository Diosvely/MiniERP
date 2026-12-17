-- =====================================================================
-- erp.order_activity_months · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_activity_months(p_company uuid)
 RETURNS TABLE(year integer, month integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select distinct extract(year from d)::int, extract(month from d)::int from (
    select h.work_date as d from erp.order_hours h where h.company_id = p_company
    union all select m.move_date from erp.stock_moves m where m.company_id = p_company and m.order_id is not null) x
  order by 1, 2;
$function$
;
