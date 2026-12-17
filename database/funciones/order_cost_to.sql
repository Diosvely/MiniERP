-- =====================================================================
-- erp.order_cost_to · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_cost_to(p_order uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare o erp.work_orders; ym record; l record; v_mat numeric := 0; v_lab numeric := 0; v_app numeric := 0; v_adj numeric := 0;
  v_pending boolean := false;
begin
  select * into o from erp.work_orders where id = p_order;
  for ym in select * from erp.order_activity_months(o.company_id) a where (a.year, a.month) <= (p_year, p_month) loop
    for l in select * from erp.order_month_lines(o.company_id, ym.year, ym.month) x where x.order_id = p_order loop
      v_mat := v_mat + l.material; v_app := v_app + coalesce(l.applied, 0);
      if l.labour is null and l.labour_hours > 0 then v_pending := true; end if;
      v_lab := v_lab + coalesce(l.labour, 0);
    end loop;
  end loop;
  select coalesce(sum(a.amount), 0) into v_adj from erp.order_adjustments a join erp.order_months m on m.id = a.order_month_id
  where a.order_id = p_order and m.status = 'closed' and (m.year, m.month) <= (p_year, p_month);
  return jsonb_build_object('material', v_mat, 'labour', v_lab, 'applied', v_app, 'adjustments', v_adj,
    'total', v_mat + v_lab + v_app + v_adj, 'labour_pending', v_pending);
end $function$
;
