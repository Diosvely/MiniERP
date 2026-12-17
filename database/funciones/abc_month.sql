-- =====================================================================
-- erp.abc_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0122_activity_based_costing   →   la vigente es la de 0122_activity_based_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.abc_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  om jsonb; a record; u record; v_acts jsonb := '[]'; v_alloc jsonb := '{}'; v_orders jsonb := '[]'; o jsonb;
  v_actual numeric; v_base numeric; v_rate numeric; v_cum numeric; v_prev numeric; v_share numeric; v_assigned numeric; v_unused numeric;
  v_cost_total numeric := 0; v_assigned_total numeric := 0; v_unused_total numeric := 0; v_real numeric;
  v_abc numeric; v_trad numeric; v_cost_trad numeric; v_cost_abc numeric; v_sold boolean; v_codes text[];
  v_mh_total numeric; v_lesson jsonb; v_rec jsonb; g jsonb;
  t_sold numeric := 0; t_fin numeric := 0; t_wip numeric := 0; a_sold numeric := 0; a_fin numeric := 0; a_wip numeric := 0;
  v_months jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'ABC month not found (or no permission)'; end if;
  om := erp.order_month(p_company, p_year, p_month);
  v_real := coalesce((om#>>'{overhead,real}')::numeric, 0);

  -- Las actividades: coste por inductor, asignado a cada pedido (redondeo acumulado en orden de código) y no usada
  for a in select * from erp.abc_activities where company_id = p_company and year = p_year and month = p_month order by sort, code loop
    select coalesce(sum(qty), 0) into v_actual from erp.abc_driver_usage where activity_id = a.id;
    v_base := greatest(a.normal_qty, v_actual);
    v_rate := erp.abc_rate(a.cost, a.normal_qty, v_actual);
    v_cum := 0; v_prev := 0; v_assigned := 0;
    for u in select w.code, d.qty from erp.abc_driver_usage d join erp.work_orders w on w.id = d.order_id
             where d.activity_id = a.id order by w.code loop
      v_cum := v_cum + u.qty;
      v_share := round(a.cost * v_cum / v_base, 2) - v_prev;
      v_prev := v_prev + v_share;
      v_assigned := v_assigned + v_share;
      v_alloc := jsonb_set(v_alloc, array[u.code], coalesce(v_alloc->u.code, '{}') || jsonb_build_object(a.code, jsonb_build_object('qty', u.qty, 'amount', v_share)));
    end loop;
    v_unused := a.cost - v_assigned;
    v_cost_total := v_cost_total + a.cost; v_assigned_total := v_assigned_total + v_assigned; v_unused_total := v_unused_total + v_unused;
    v_acts := v_acts || jsonb_build_object('code', a.code, 'name', a.name, 'name_en', a.name_en, 'driver', a.driver, 'driver_en', a.driver_en,
      'cost', a.cost, 'normal', a.normal_qty, 'actual', v_actual, 'idle_qty', greatest(a.normal_qty - v_actual, 0),
      'over_normal', v_actual > a.normal_qty, 'rate', v_rate, 'assigned', v_assigned, 'unused', v_unused);
  end loop;

  -- Los pedidos: los del mes de pedidos (tradicional) y los que tienen consumo de inductores
  v_codes := array(select distinct c from (
      select o2->>'code' as c from jsonb_array_elements(coalesce(om->'orders', '[]')) o2
      union select k from jsonb_object_keys(v_alloc) k) z order by c);
  v_mh_total := (select coalesce(sum((o2->>'machine_hours')::numeric), 0) from jsonb_array_elements(coalesce(om->'orders', '[]')) o2);
  for u in select unnest(v_codes) as code loop
    select o2 into o from jsonb_array_elements(coalesce(om->'orders', '[]')) o2 where o2->>'code' = u.code;
    v_abc := coalesce((select sum((e.value->>'amount')::numeric) from jsonb_each(coalesce(v_alloc->u.code, '{}')) e), 0);
    v_trad := coalesce((o->>'applied')::numeric, 0) + coalesce((o->>'adjustment')::numeric, 0);
    v_cost_trad := coalesce((o->>'cost')::numeric, 0);
    v_cost_abc := v_cost_trad - v_trad + v_abc;
    v_sold := coalesce(o->>'state', 'wip') in ('finished', 'delivered');
    if coalesce(o->>'state', 'wip') = 'delivered' then t_sold := t_sold + v_cost_trad; a_sold := a_sold + v_cost_abc;
    elsif o->>'state' = 'finished' then t_fin := t_fin + v_cost_trad; a_fin := a_fin + v_cost_abc;
    else t_wip := t_wip + v_cost_trad; a_wip := a_wip + v_cost_abc; end if;
    v_orders := v_orders || jsonb_build_object(
      'order_id', coalesce(o->>'order_id', (select id::text from erp.work_orders where company_id = p_company and code = u.code)),
      'code', u.code,
      'description', coalesce(o->>'description', (select description from erp.work_orders where company_id = p_company and code = u.code)),
      'description_en', coalesce(o->>'description_en', (select description_en from erp.work_orders where company_id = p_company and code = u.code)),
      'state', coalesce(o->>'state', 'wip'), 'price', (o->>'price')::numeric,
      'material', coalesce((o->>'material')::numeric, 0), 'labour', coalesce((o->>'labour')::numeric, 0),
      'previous', coalesce((o->>'previous')::numeric, 0), 'machine_hours', coalesce((o->>'machine_hours')::numeric, 0),
      'activities', coalesce(v_alloc->u.code, '{}'),
      'overhead_traditional', v_trad, 'overhead_abc', v_abc, 'difference', v_abc - v_trad,
      'verdict', case when v_abc > v_trad then 'under' when v_abc < v_trad then 'over' else 'equal' end,
      'cost_traditional', v_cost_trad, 'cost_abc', v_cost_abc,
      'margin_traditional', case when v_sold and o->>'price' is not null then (o->>'price')::numeric - v_cost_trad end,
      'margin_abc', case when v_sold and o->>'price' is not null then (o->>'price')::numeric - v_cost_abc end,
      'margin_traditional_pct', case when v_sold and (o->>'price')::numeric > 0 then round(((o->>'price')::numeric - v_cost_trad) * 100 / (o->>'price')::numeric, 1) end,
      'margin_abc_pct', case when v_sold and (o->>'price')::numeric > 0 then round(((o->>'price')::numeric - v_cost_abc) * 100 / (o->>'price')::numeric, 1) end);
  end loop;

  -- La lección: el pedido vendido más subcosteado y la actividad que más consume por encima de sus horas de máquina
  select x into o from jsonb_array_elements(v_orders) x
  where x->>'margin_abc' is not null and (x->>'difference')::numeric > 0 order by (x->>'difference')::numeric desc, x->>'code' limit 1;
  if o is not null then
    select jsonb_build_object('code', o->>'code', 'description', o->>'description', 'description_en', o->>'description_en',
             'margin_traditional_pct', o->'margin_traditional_pct', 'margin_abc_pct', o->'margin_abc_pct',
             'margin_traditional', o->'margin_traditional', 'margin_abc', o->'margin_abc', 'difference', o->'difference',
             'activity', ac->>'code', 'activity_name', ac->>'name', 'activity_name_en', ac->>'name_en', 'driver', ac->>'driver',
             'driver_en', ac->>'driver_en', 'qty', (o#>>array['activities', ac->>'code', 'qty'])::numeric)
    into v_lesson
    from jsonb_array_elements(v_acts) ac
    order by coalesce((o#>>array['activities', ac->>'code', 'amount'])::numeric, 0)
             - case when v_mh_total > 0 then (ac->>'assigned')::numeric * (o->>'machine_hours')::numeric / v_mh_total else 0 end desc, ac->>'code'
    limit 1;
  end if;

  -- La conciliación de los dos métodos (§2.7): lo mismo repartido de otra forma
  g := om->'management';
  v_rec := jsonb_build_object(
    'traditional', jsonb_build_object('sold', t_sold, 'finished', t_fin, 'wip', t_wip, 'idle', coalesce((om#>>'{overhead,idle}')::numeric, 0),
      'remainder', coalesce((om#>>'{overhead,remainder_to_cos}')::numeric, 0),
      'total', t_sold + t_fin + t_wip + coalesce((om#>>'{overhead,idle}')::numeric, 0) + coalesce((om#>>'{overhead,remainder_to_cos}')::numeric, 0)),
    'abc', jsonb_build_object('sold', a_sold, 'finished', a_fin, 'wip', a_wip, 'unused', v_unused_total,
      'difference', v_cost_total - v_real,   -- si las actividades no suman los indirectos reales
      'total', a_sold + a_fin + a_wip + v_unused_total));
  v_rec := v_rec || jsonb_build_object('equal', (v_rec#>>'{traditional,total}')::numeric = (v_rec#>>'{abc,total}')::numeric - (v_cost_total - v_real));

  v_months := coalesce((select jsonb_agg(jsonb_build_object('year', year, 'month', month) order by year, month)
                        from (select distinct year, month from erp.abc_activities where company_id = p_company) z), '[]');

  return jsonb_build_object('year', p_year, 'month', p_month, 'months', v_months,
    'order_month_status', om->>'status',
    'activities', v_acts, 'orders', v_orders,
    'totals', jsonb_build_object('cost', v_cost_total, 'assigned', v_assigned_total, 'unused', v_unused_total,
      'balanced', v_assigned_total + v_unused_total = v_cost_total,
      'real_overhead', v_real, 'matches_real', v_cost_total = v_real, 'difference', v_cost_total - v_real,
      'overhead_traditional', (select coalesce(sum((x->>'overhead_traditional')::numeric), 0) from jsonb_array_elements(v_orders) x),
      'idle_traditional', coalesce((om#>>'{overhead,idle}')::numeric, 0),
      'remainder_traditional', coalesce((om#>>'{overhead,remainder_to_cos}')::numeric, 0)),
    'warning', case when not exists (select 1 from erp.abc_activities where company_id = p_company and year = p_year and month = p_month) then 'no_activities'
                    when v_cost_total <> v_real then 'not_real_overhead' end,
    'reconciliation', v_rec,
    'lesson', v_lesson,
    -- solo analítico: la contabilidad sigue con la tasa por hora de máquina (sin asientos)
    'accounting', jsonb_build_object('result', om#>'{accounting,result}', 'management_result', g->'result',
      'wip_booked', om->'wip', 'wip_abc', a_wip, 'abc_result', coalesce((g->>'result')::numeric, 0) + (t_sold - a_sold) + coalesce((g->>'remainder')::numeric, 0)
        + coalesce((g->>'idle')::numeric, 0) - v_unused_total));
end $function$
;
