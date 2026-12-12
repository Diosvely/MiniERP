-- =====================================================================
-- erp.cost_activity · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0113_standard_costing   →   la vigente es la de 0113_standard_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_activity(p_month uuid)
 RETURNS TABLE(center_id uuid, product_id uuid, eu_mat numeric, eu_conv numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select f.center_id, f.product_id,
         case c.base when 'in' then f.qty_in else f.qty_out + f.wip_qty - coalesce(w.qty, 0) end,
         round(case c.base when 'in' then f.qty_in else f.qty_out + f.wip_qty * f.wip_pct / 100 - coalesce(w.qty * w.pct / 100, 0) end, 3)
  from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id
  left join erp.cost_wip w on w.month_id = erp.cost_prev_month(p_month) and w.center_id = f.center_id and w.product_id = f.product_id
  where f.month_id = p_month;
$function$
;
