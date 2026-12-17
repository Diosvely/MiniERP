-- =====================================================================
-- erp.order_sheet · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_sheet(p_order uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare o erp.work_orders; ym record; l record; v_months jsonb := '[]'; v_last record; t jsonb; v_cost numeric; v_partner text;
begin
  select * into o from erp.work_orders where id = p_order;
  if not found or not erp.can_read(o.company_id) then raise exception 'Order not found (or no permission)'; end if;
  for ym in select * from erp.order_activity_months(o.company_id) loop
    for l in select * from erp.order_month_lines(o.company_id, ym.year, ym.month) x where x.order_id = p_order loop
      v_months := v_months || jsonb_build_object('year', ym.year, 'month', ym.month, 'issues', l.issues, 'returns', l.returns,
        'material', l.material, 'labour_hours', l.labour_hours, 'hour_cost', l.hour_cost, 'labour', l.labour,
        'machine_hours', l.machine_hours, 'rate', l.rate, 'rate_fixed', l.rate_fixed, 'rate_variable', l.rate_variable,
        'applied', l.applied, 'applied_fixed', l.applied_fixed, 'applied_variable', l.applied_variable,
        'adjustment', (select coalesce(sum(a.amount), 0) from erp.order_adjustments a join erp.order_months m on m.id = a.order_month_id
                       where a.order_id = p_order and m.status = 'closed' and m.year = ym.year and m.month = ym.month),
        'closed', exists (select 1 from erp.order_months m where m.company_id = o.company_id and m.year = ym.year and m.month = ym.month and m.status = 'closed'));
      v_last := ym;
    end loop;
  end loop;
  t := case when v_last is null then jsonb_build_object('material', 0, 'labour', 0, 'applied', 0, 'adjustments', 0, 'total', 0, 'labour_pending', false)
            else erp.order_cost_to(p_order, v_last.year, v_last.month) end;
  v_cost := (t->>'total')::numeric;
  select name into v_partner from erp.business_partners where id = o.partner_id;
  return jsonb_build_object(
    'order', jsonb_build_object('id', o.id, 'code', o.code, 'description', o.description, 'description_en', o.description_en,
      'customer', v_partner, 'status', o.status, 'start_date', o.start_date, 'finish_date', o.finish_date,
      'delivery_date', o.delivery_date, 'price', o.price, 'progress_billing', o.progress_billing,
      'center', (select code from erp.cost_centers where id = o.center_id),
      'invoice', (select jsonb_build_object('id', i.id, 'invoice_no', i.invoice_no, 'date', i.invoice_date) from erp.invoices i where i.id = o.invoice_id)),
    'months', v_months,
    'totals', t || jsonb_build_object(
      'labour_hours', (select coalesce(sum(labour_hours), 0) from erp.order_hours where order_id = p_order),
      'machine_hours', (select coalesce(sum(machine_hours), 0) from erp.order_hours where order_id = p_order),
      'issues', (select coalesce(sum(amount), 0) from erp.stock_moves where order_id = p_order and kind = 'issue'),
      'returns', (select coalesce(sum(amount), 0) from erp.stock_moves where order_id = p_order and kind = 'return')),
    'price', o.price,
    -- el margen es analítico: sin costes comerciales ni de administración (norma 4.ª)
    'margin', case when o.price is not null and o.status <> 'open' then o.price - v_cost end,
    'margin_pct', case when o.price > 0 and o.status <> 'open' then round((o.price - v_cost) * 100 / o.price, 1) end,
    'moves', coalesce((select jsonb_agg(jsonb_build_object('date', m.move_date, 'kind', m.kind, 'material', ma.code, 'material_name', ma.name,
               'material_name_en', ma.name_en, 'unit', ma.unit, 'qty', m.qty_input, 'unit_cost', m.unit_cost, 'amount', m.amount, 'note', m.note)
               order by m.move_date, m.seq)
             from erp.stock_moves m join erp.materials ma on ma.id = m.material_id where m.order_id = p_order), '[]'),
    'hours', coalesce((select jsonb_agg(jsonb_build_object('date', h.work_date, 'labour_hours', h.labour_hours,
               'machine_hours', h.machine_hours, 'note', h.note) order by h.work_date, h.created_at)
             from erp.order_hours h where h.order_id = p_order), '[]'));
end $function$
;
