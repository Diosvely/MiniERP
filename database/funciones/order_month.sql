-- =====================================================================
-- erp.order_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; r erp.overhead_rates; om erp.order_months; v_prev erp.order_months;
  v_lines jsonb; v_orders jsonb := '[]'; x record; c jsonb; v_state text; v_prev_cost numeric; v_wip_real numeric;
  v_lab numeric; v_fixed numeric; v_var numeric; v_admin numeric; v_real numeric; v_applied numeric; v_hours numeric; v_normal numeric;
  v_idle numeric; v_rem numeric; v_small boolean; v_rule text; v_cos_rem numeric := 0;
  v_alloc jsonb := '{}'; v_cum numeric := 0; v_prevround numeric := 0; v_share numeric;
  v_wip numeric := 0; v_fin numeric := 0; v_wip0 numeric := 0; v_fin0 numeric := 0; v_cogs numeric := 0;
  v_sales numeric; v_g6 numeric; v_cons numeric; v_diff numeric; v_noorder numeric; v_base_pyg numeric; v_result numeric;
  v_stock boolean;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Order month not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  select * into r from erp.overhead_rates where company_id = p_company and year = p_year;
  select * into om from erp.order_months where company_id = p_company and year = p_year and month = p_month;
  select * into v_prev from erp.order_months where company_id = p_company and status = 'closed' and (year, month) < (p_year, p_month)
  order by year desc, month desc limit 1;
  v_wip0 := coalesce((v_prev.summary->>'wip')::numeric, 0);
  v_fin0 := coalesce((v_prev.summary->>'finished')::numeric, 0);
  v_stock := erp.stock_active(p_company, p_year, p_month);

  -- Costes reales del mes
  select coalesce(sum(amount) filter (where concept = 'labour'), 0), coalesce(sum(amount) filter (where concept = 'overhead_fixed'), 0),
         coalesce(sum(amount) filter (where concept = 'overhead_variable'), 0), coalesce(sum(amount) filter (where concept = 'admin'), 0)
  into v_lab, v_fixed, v_var, v_admin
  from erp.order_month_costs where company_id = p_company and year = p_year and month = p_month;
  v_real := v_fixed + v_var;

  -- Las líneas del mes y la actividad
  select coalesce(sum(applied), 0), coalesce(sum(machine_hours), 0) into v_applied, v_hours from erp.order_month_lines(p_company, p_year, p_month);
  v_normal := case when r.normal_hours is not null then round(r.normal_hours / 12, 2) end;
  v_idle := erp.order_idle_cost(v_fixed, v_hours, coalesce(v_normal, 0));
  v_rem := v_real - v_idle - v_applied;
  v_small := erp.order_remainder_small(v_rem, v_applied);
  v_rule := case when v_rem = 0 then 'none' when v_small then 'cost_of_sales' else 'allocate' end;

  -- El estado de cada pedido a fin de mes y su reparto del resto (redondeo acumulado en orden de código)
  for x in select l.*, w.status as cur_status, w.finish_date, w.delivery_date, w.price, w.description, w.description_en
           from erp.order_month_lines(p_company, p_year, p_month) l join erp.work_orders w on w.id = l.order_id order by l.code loop
    v_cum := v_cum + coalesce(x.applied, 0);
    v_share := case when v_applied > 0 then round(v_rem * v_cum / v_applied, 2) - v_prevround else 0 end;
    v_prevround := v_prevround + v_share;
    v_state := case when x.delivery_date is not null and x.delivery_date <= v_to then 'delivered'
                    when x.finish_date is not null and x.finish_date <= v_to then 'finished' else 'wip' end;
    if v_rule = 'allocate' or (v_rule = 'cost_of_sales' and v_rem < 0 and v_state = 'wip') then
      v_alloc := v_alloc || jsonb_build_object(x.code, v_share);
    end if;
    v_orders := v_orders || jsonb_build_object('order_id', x.order_id, 'code', x.code, 'description', x.description,
      'description_en', x.description_en, 'state', v_state, 'price', x.price, 'material', x.material, 'labour_hours', x.labour_hours,
      'labour', x.labour, 'hour_cost', x.hour_cost, 'machine_hours', x.machine_hours, 'applied', x.applied,
      'adjustment', coalesce((v_alloc->>x.code)::numeric, 0));
  end loop;
  v_cos_rem := v_rem - coalesce((select sum(value::numeric) from jsonb_each_text(v_alloc)), 0);

  -- El coste acumulado de cada pedido a fin de mes (lo anterior + lo de este mes + su reparto)
  select coalesce(jsonb_agg(o), '[]') into v_lines from (
    select o || jsonb_build_object('previous', p.prev, 'cost',
             p.prev + (o->>'material')::numeric + coalesce((o->>'labour')::numeric, 0) + coalesce((o->>'applied')::numeric, 0) + (o->>'adjustment')::numeric) as o
    from jsonb_array_elements(v_orders) o
    cross join lateral (select (erp.order_cost_to((o->>'order_id')::uuid, extract(year from v_from - 1)::int,
                                                  extract(month from v_from - 1)::int)->>'total')::numeric as prev) p) z;
  -- Los pedidos sin actividad este mes que siguen en curso o terminados (vienen de antes)
  for x in select w.* from erp.work_orders w where w.company_id = p_company
           and not exists (select 1 from jsonb_array_elements(v_lines) o where (o->>'order_id')::uuid = w.id)
           and (w.delivery_date is null or w.delivery_date >= v_from)
           and exists (select 1 from erp.order_activity_months(p_company) a where (a.year, a.month) < (p_year, p_month)) loop
    c := erp.order_cost_to(x.id, p_year, p_month);
    continue when (c->>'total')::numeric = 0;
    v_state := case when x.delivery_date is not null and x.delivery_date <= v_to then 'delivered'
                    when x.finish_date is not null and x.finish_date <= v_to then 'finished' else 'wip' end;
    v_lines := v_lines || jsonb_build_object('order_id', x.id, 'code', x.code, 'description', x.description, 'description_en', x.description_en,
      'state', v_state, 'price', x.price, 'material', 0, 'labour_hours', 0, 'labour', 0, 'machine_hours', 0, 'applied', 0, 'adjustment', 0,
      'previous', (c->>'total')::numeric, 'cost', (c->>'total')::numeric);
  end loop;

  select coalesce(sum((o->>'cost')::numeric) filter (where o->>'state' = 'wip'), 0),
         coalesce(sum((o->>'cost')::numeric) filter (where o->>'state' = 'finished'), 0),
         coalesce(sum((o->>'cost')::numeric) filter (where o->>'state' = 'delivered'), 0)
  into v_wip, v_fin, v_cogs from jsonb_array_elements(v_lines) o;

  -- La producción en curso nunca por encima del coste real (norma 2.ª.4): su coste real lleva su parte de los
  -- indirectos reales sin la subactividad
  select coalesce(sum((o->>'previous')::numeric + (o->>'material')::numeric + coalesce((o->>'labour')::numeric, 0)
           + case when v_applied > 0 then round((v_real - v_idle) * (o->>'applied')::numeric / v_applied, 2) else 0 end), 0)
  into v_wip_real from jsonb_array_elements(v_lines) o where o->>'state' = 'wip';

  -- Contabilidad del mes: ventas (grupo 70), grupo 6, y el cuadre con el kárdex y los costes del mes
  select coalesce(sum(l.credit - l.debit) filter (where g.account_no like '70%'), 0),
         coalesce(sum(l.debit - l.credit) filter (where g.account_no like '6%'), 0),
         coalesce(sum(l.credit - l.debit) filter (where g.account_no ~ '^[67]'), 0)
  into v_sales, v_g6, v_base_pyg
  from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal' and e.posting_date between v_from and v_to
    and not exists (select 1 from erp.order_months m where m.company_id = p_company
                    and (e.id in (m.entry_id, m.reverse_entry_id) or e.reversal_of = m.entry_id));
  select coalesce(sum(case m.kind when 'issue' then m.amount when 'return' then -m.amount end) filter (where m.kind in ('issue', 'return')), 0),
         coalesce(sum(case when m.qty < 0 then m.amount else -m.amount end) filter (where m.kind = 'count'), 0)
         - coalesce(sum(m.spent_amount) filter (where m.kind in ('vendor_return', 'price')), 0),   -- 0166: los abonos de lo ya gastado
         coalesce(sum(case m.kind when 'issue' then m.amount when 'return' then -m.amount end) filter (where m.kind in ('issue', 'return') and m.order_id is null), 0)
  into v_cons, v_diff, v_noorder
  from erp.stock_moves m where m.company_id = p_company and m.move_date between v_from and v_to;

  v_result := v_sales - v_cogs - v_cos_rem - v_idle - v_admin - v_diff - v_noorder;

  return jsonb_build_object('year', p_year, 'month', p_month, 'from', v_from, 'to', v_to,
    'status', case when om.status = 'closed' then 'closed' else 'open' end,
    'entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date) from erp.journal_entries e where e.id = om.entry_id),
    'stock_active', v_stock,
    'rate', case when r.year is not null then jsonb_build_object('year', r.year, 'budget_fixed', r.budget_fixed, 'budget_variable', r.budget_variable,
              'normal_hours', r.normal_hours, 'rate', r.rate, 'rate_fixed', r.rate_fixed, 'rate_variable', r.rate_variable) end,
    'orders', v_lines,
    'costs', coalesce((select jsonb_agg(jsonb_build_object('concept', concept, 'account', account, 'description', description, 'amount', amount) order by sort)
                       from erp.order_month_costs where company_id = p_company and year = p_year and month = p_month), '[]'),
    'labour', v_lab, 'labour_hours', (select coalesce(sum(labour_hours), 0) from erp.order_month_lines(p_company, p_year, p_month)),
    'hour_cost', (select max(hour_cost) from erp.order_month_lines(p_company, p_year, p_month)),
    'overhead', jsonb_build_object('real', v_real, 'fixed', v_fixed, 'variable', v_var, 'applied', v_applied, 'difference', v_real - v_applied,
      'actual_hours', v_hours, 'normal_hours', v_normal, 'idle', v_idle, 'remainder', v_rem,
      'remainder_pct', case when v_applied > 0 then round(abs(v_rem) * 100 / v_applied, 1) end,
      'rule', v_rule, 'remainder_to_cos', v_cos_rem, 'allocated', v_rem - v_cos_rem, 'allocation', v_alloc),
    'wip', v_wip, 'finished', v_fin, 'wip_opening', v_wip0, 'finished_opening', v_fin0, 'wip_real', v_wip_real,
    'management', jsonb_build_object('sales', v_sales, 'cost_of_orders', v_cogs, 'margin', v_sales - v_cogs, 'remainder', v_cos_rem,
      'idle', v_idle, 'admin', v_admin, 'stock_differences', v_diff, 'material_without_order', v_noorder, 'result', v_result),
    'accounting', jsonb_build_object('before_close', v_base_pyg, 'wip_variation', v_wip - v_wip0, 'finished_variation', v_fin - v_fin0,
      'result', v_base_pyg + v_wip - v_wip0 + v_fin - v_fin0),
    'check', jsonb_build_object('group6', v_g6, 'materials', v_cons + v_diff, 'costs', v_lab + v_real + v_admin,
      'difference', v_g6 - v_cons - v_diff - v_lab - v_real - v_admin, 'balanced', v_g6 = v_cons + v_diff + v_lab + v_real + v_admin),
    'previous_closed', not exists (select 1 from erp.order_activity_months(p_company) a where (a.year, a.month) < (p_year, p_month)
                        and not exists (select 1 from erp.order_months m where m.company_id = p_company and m.status = 'closed'
                                        and m.year = a.year and m.month = a.month)),
    'later_closed', exists (select 1 from erp.order_months m where m.company_id = p_company and m.status = 'closed' and (m.year, m.month) > (p_year, p_month)));
end $function$
;
