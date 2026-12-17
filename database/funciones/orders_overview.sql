-- =====================================================================
-- erp.orders_overview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.orders_overview(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_last record; v_orders jsonb := '[]'; w record; c jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then return null; end if;
  select * into v_last from erp.order_activity_months(p_company) a order by a.year desc, a.month desc limit 1;
  for w in select o.*, p.name as customer from erp.work_orders o left join erp.business_partners p on p.id = o.partner_id
           where o.company_id = p_company order by o.code loop
    c := case when v_last is null then null else erp.order_cost_to(w.id, v_last.year, v_last.month) end;
    v_orders := v_orders || jsonb_build_object('code', w.code, 'description', w.description, 'description_en', w.description_en,
      'customer', w.customer, 'status', w.status, 'start_date', w.start_date, 'finish_date', w.finish_date, 'delivery_date', w.delivery_date,
      'price', w.price, 'cost', coalesce((c->>'total')::numeric, 0), 'labour_pending', coalesce((c->>'labour_pending')::boolean, false),
      'margin', case when w.status <> 'open' and w.price is not null then w.price - coalesce((c->>'total')::numeric, 0) end,
      'margin_pct', case when w.status <> 'open' and w.price > 0 then round((w.price - coalesce((c->>'total')::numeric, 0)) * 100 / w.price, 1) end);
  end loop;
  return jsonb_build_object(
    'orders', v_orders,
    'rates', coalesce((select jsonb_agg(jsonb_build_object('year', r.year, 'budget_fixed', r.budget_fixed, 'budget_variable', r.budget_variable,
               'normal_hours', r.normal_hours, 'rate', r.rate, 'rate_fixed', r.rate_fixed, 'rate_variable', r.rate_variable,
               'locked', exists (select 1 from erp.order_hours h where h.company_id = p_company and extract(year from h.work_date) = r.year)) order by r.year)
             from erp.overhead_rates r where r.company_id = p_company), '[]'),
    'months', coalesce((select jsonb_agg(jsonb_build_object('year', a.year, 'month', a.month,
               'status', coalesce((select m.status from erp.order_months m where m.company_id = p_company and m.year = a.year and m.month = a.month), 'open'))
               order by a.year, a.month) from erp.order_activity_months(p_company) a), '[]'),
    'customers', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name) order by p.name)
                 from erp.business_partners p where p.company_id = p_company and p.partner_type = 'customer'), '[]'),
    'centers', coalesce((select jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code)
               from erp.cost_centers c where c.company_id = p_company and c.kind = 'production'), '[]'),
    'stock_active', exists (select 1 from erp.stock_settings s where s.company_id = p_company));
end $function$
;
