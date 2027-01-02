-- =====================================================================
-- erp.stock_overview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0121_job_order_costing 0137_errors_estimates_related 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_overview(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select case when p_company is null or not erp.can_read(p_company) then null else jsonb_build_object(
    'settings', (select jsonb_build_object('start_date', s.start_date) from erp.stock_settings s where s.company_id = p_company),
    'previous_balance', erp.stock_previous_balance(p_company),   -- 0166
    'methods', coalesce((select jsonb_agg(jsonb_build_object('year', m.year, 'method', m.method) order by m.year)
                         from erp.stock_methods m where m.company_id = p_company), '[]'),
    'materials', coalesce((select jsonb_agg(jsonb_build_object('code', ma.code, 'name', ma.name, 'name_en', ma.name_en, 'unit', ma.unit,
                     'stock_account', ma.stock_account, 'purchase_account', ma.purchase_account,
                     'balance_qty', coalesce(l.balance_qty, 0), 'balance_value', coalesce(l.balance_value, 0), 'avg_cost', l.avg_cost,
                     'last_date', l.move_date, 'moves', (select count(*) from erp.stock_moves x where x.material_id = ma.id))
                     order by ma.sort, ma.code)
                   from erp.materials ma
                   left join lateral (select v.balance_qty, v.balance_value, v.avg_cost, v.move_date from erp.stock_valuate(ma.id) with ordinality v
                                      order by v.ordinality desc limit 1) l on true   -- 0137: también tras un cambio de criterio
                   where ma.company_id = p_company), '[]'),
    'centers', coalesce((select jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code)
                         from erp.cost_centers c where c.company_id = p_company and c.kind = 'production'), '[]'),
    'months', coalesce((select jsonb_agg(jsonb_build_object('year', s.year, 'month', s.month, 'status', s.status) order by s.year, s.month)
                        from erp.stock_months s where s.company_id = p_company), '[]'),
    'last_move', (select max(m.move_date) from erp.stock_moves m where m.company_id = p_company),
    -- 0121: los pedidos abiertos (un vale puede ir a uno de ellos)
    'orders', coalesce((select jsonb_agg(jsonb_build_object('code', w.code, 'description', w.description, 'description_en', w.description_en,
                         'center', (select c.code from erp.cost_centers c where c.id = w.center_id)) order by w.code)
                       from erp.work_orders w where w.company_id = p_company and w.status = 'open'), '[]')) end;
$function$
;
