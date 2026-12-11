-- =====================================================================
-- erp.cost_prev_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0112_process_costing_wip   →   la vigente es la de 0112_process_costing_wip
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_prev_month(p_month uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select x.id from erp.cost_months m join erp.cost_months x on x.company_id = m.company_id
  where m.id = p_month and x.status = 'closed' and (x.year, x.month) < (m.year, m.month)
  order by x.year desc, x.month desc limit 1;
$function$
;
