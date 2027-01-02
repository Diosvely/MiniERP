-- =====================================================================
-- erp.stock_line_nondeductible · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing 0162_pro_rata_cost   →   la vigente es la de 0162_pro_rata_cost
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_line_nondeductible(p_invoice uuid, p_line integer)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((select c.nondeductible from erp.v_invoice_line_costs c where c.invoice_id = p_invoice and c.line_no = p_line), 0);
$function$
;
