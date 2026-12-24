-- =====================================================================
-- erp.flash_retail · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_retail(p_company uuid, p_date date, d date, f date, s numeric)
 RETURNS TABLE(kind text, metric text, item text, label text, label_en text, sort integer, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r record; b erp.budget_models; v_y int := extract(year from f); v_m int := extract(month from f); v_last date; v_tix numeric; v_tix_plan numeric; v_ratio numeric; v_fee numeric; v_det jsonb;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y;
  select max(sale_date), sum(tickets), sum(card_fee) into v_last, v_tix, v_fee from erp.daily_sales where company_id = p_company and sale_date between f and d;
  v_tix_plan := (b.daily->'tickets'->>(v_m - 1))::numeric;
  if v_tix_plan > 0 then
    v_ratio := v_tix / nullif(v_tix_plan * s, 0);
    return query select 'metric', 'tickets', 'all', 'Tiques', 'Receipts', 300, 'up', 'flow', 'ticket', v_tix_plan, v_tix, null::numeric, v_last, null::text, null::jsonb;
  end if;
  for r in select x.label, x.label_en, min(x.sort) as sort, g.id, g.code, sum(x.amount) filter (where x.concept = 'sales') as sales, coalesce(sum(x.amount) filter (where x.concept = 'cost_of_sales'), 0) as cost,
                  coalesce(sum(x.amount) filter (where x.concept = 'shrinkage'), 0) as shrink, q.done, w.lost
           from erp.flash_model_lines(p_company, v_y, v_m) x join erp.goods_families g on g.company_id = p_company and g.name = x.label
           left join lateral (select sum(l.base) as done from erp.daily_sales_lines l join erp.daily_sales z on z.id = l.daily_sales_id where l.family_id = g.id and z.sale_date between f and d) q on true
           left join lateral (select coalesce(sum(k.amount), 0) as lost from erp.goods_shrinkage k where k.family_id = g.id and k.shrink_date between f and d) w on true
           where x.concept in ('sales', 'cost_of_sales', 'shrinkage') group by x.label, x.label_en, g.id, g.code, q.done, w.lost having sum(x.amount) filter (where x.concept = 'sales') > 0 order by 3 loop
    r.done := case when v_last is not null then coalesce(r.done, 0) end;
    return query select 'metric', 'sales', r.code, r.label, r.label_en, 100 + r.sort, 'up', 'flow', 'eur', r.sales, r.done, null::numeric, v_last, null::text,
      case when r.done is null then null when v_ratio is null then jsonb_build_array(erp.flash_cause('volume', r.done - r.sales * s, array[r.done, round(r.sales * s, 2)]))
        else jsonb_build_array(erp.flash_cause('tickets', r.sales * s * (v_ratio - 1)), erp.flash_cause('ticket_value', r.done - r.sales * s * v_ratio)) end;
    if r.shrink > 0 then
      select jsonb_agg(erp.flash_cause('reason', q.v, null, q.reason) order by q.v desc) into v_det from (select k.reason, sum(k.amount) as v from erp.goods_shrinkage k where k.family_id = r.id and k.shrink_date between f and d group by k.reason) q;
      return query select 'metric', 'shrinkage', r.code, r.label, r.label_en, 200 + r.sort, 'down', 'flow', 'eur', r.shrink, case when v_last is not null then r.lost end, null::numeric, v_last, null::text,
        case when v_last is not null then jsonb_build_array(erp.flash_cause('volume', (r.done - r.sales * s) * r.shrink / r.sales), erp.flash_cause('spending', r.lost - r.done * r.shrink / r.sales)) || coalesce(v_det, '[]') end;
      return query select 'margin', 'shrinkage', r.code, r.label, r.label_en, 300 + r.sort, 'down', null::text, 'eur', r.shrink, case when v_last is not null then r.lost end, round(case when v_last is null then r.shrink else r.lost + r.shrink * (1 - s) end, 2), v_last,
        case when v_last is null then 'plan' else 'real' end, null::jsonb;
    end if;
    return query select 'margin', 'sales', r.code, r.label, r.label_en, 100 + r.sort, 'up', null::text, 'eur', r.sales, r.done, round(case when r.done is null then r.sales else r.done + r.sales * (1 - s) end, 2), v_last, case when r.done is null then 'plan' else 'real' end, null::jsonb;
    -- el coste de lo vendido, al margen del plan: el real solo se sabe con el recuento
    return query select 'margin', 'cost_of_sales', r.code, r.label, r.label_en, 200 + r.sort, 'down', null::text, 'eur', r.cost, round(r.done * r.cost / r.sales, 2), round(case when r.done is null then r.cost else r.done * r.cost / r.sales + r.cost * (1 - s) end, 2), v_last,
      case when r.done is null then 'plan' else 'real' end, null::jsonb;
  end loop;
  return query select 'margin', 'card_fee', 'all', null::text, null::text, 400, 'down', null::text, 'eur', x.amount, v_fee, round(case when v_fee is null then x.amount else v_fee + x.amount * (1 - s) end, 2), v_last, case when v_fee is null then 'plan' else 'real' end, null::jsonb
    from erp.flash_model_lines(p_company, v_y, v_m) x where x.concept = 'card_fee';
end $function$
;
