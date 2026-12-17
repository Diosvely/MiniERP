-- =====================================================================
-- erp.order_sheet_by_code · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_sheet_by_code(p_company uuid, p_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select erp.order_sheet(w.id) from erp.work_orders w where w.company_id = p_company and w.code = upper(btrim(p_code)) and erp.can_read(p_company);
$function$
;
