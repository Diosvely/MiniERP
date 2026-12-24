-- =====================================================================
-- erp.flash_factory · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_factory(p_company uuid, p_date date, d date, f date, s numeric)
 RETURNS TABLE(kind text, metric text, item text, label text, label_en text, sort integer, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r record; v record; v_last date; v_end date := (f + interval '1 month')::date - 1; v_plan numeric; v_h numeric; v_paid numeric; v_std numeric; v_std_eur numeric; v_vol numeric; v_calc boolean;
  v_boxes numeric; v_boxes_td numeric; v_real numeric; v_com numeric; v_y int := extract(year from f); v_m int := extract(month from f);
begin
  select max(report_date) into v_last from erp.production_reports where company_id = p_company and report_date between f and d;
  -- las cajas de cada producto. Las ventas son las cajas hechas, al precio del parte o al del plan
  for r in select x.*, q.boxes, q.sales from erp.flash_factory_plan(p_company, v_y, v_m) x
           left join lateral (select sum(z.boxes) as boxes, sum(z.boxes * coalesce(z.sale_price, x.price)) as sales from erp.production_reports z
             where z.company_id = p_company and z.product_id = x.product_id and z.report_date between f and d) q on true
           where x.kind = 'product' order by x.sort, x.concept loop
    v_real := case when v_last is not null then coalesce(r.boxes, 0) end;
    return query select 'metric', 'boxes', r.product_id::text, r.concept, r.concept_en, 100 + r.sort, 'up', 'flow', 'box', r.qty, v_real, null::numeric, v_last, null::text,
      case when v_real is not null then jsonb_build_array(erp.flash_cause('volume', (v_real - r.qty * s) * r.price, array[v_real, round(r.qty * s, 2), r.price]),
        erp.flash_cause('sale_price', coalesce(r.sales, 0) - v_real * r.price)) end;
    return query select 'margin', 'sales', r.product_id::text, r.concept, r.concept_en, 100 + r.sort, 'up', null::text, 'eur', round(r.qty * r.price, 2), case when v_real is not null then round(coalesce(r.sales, 0), 2) end,
      round(case when v_real is null then r.qty * r.price else coalesce(r.sales, 0) + r.qty * r.price * (1 - s) end, 2), v_last, case when v_real is null then 'plan' else 'real' end, null::jsonb;
  end loop;

  -- la mano de obra: volumen, productividad (a tarifa del plan) y tarifa (con las horas reales)
  with p as (select * from erp.flash_factory_plan(p_company, v_y, v_m)),
  x as (select b.product_id, b.qty as boxes, l.qty as norm, l.price as rate, coalesce((select sum(z.boxes) from erp.production_reports z where z.company_id = p_company and z.product_id = b.product_id and z.report_date between f and d), 0) as done
        from p b join p l on l.kind = 'labour' and (l.product_id is null or l.product_id = b.product_id) where b.kind = 'product')
  select sum(x.boxes * x.norm) as hours, sum(x.boxes * x.norm * x.rate) as eur, sum(x.done * x.norm) as std, sum(x.done * x.norm * x.rate) as std_eur, sum((x.done - x.boxes * s) * x.norm * x.rate) as vol,
         min(x.norm) = max(x.norm) and min(x.rate) = max(x.rate) as same, sum(x.done) as done, sum(x.boxes) * s as td, min(x.norm) as norm, min(x.rate) as rate into r from x;
  if r.hours > 0 then
    select sum(z.hours), sum(z.hours * z.hour_cost) into v_h, v_paid from erp.production_reports z where z.company_id = p_company and z.report_date between f and d;
    v_plan := r.eur / r.hours;   -- la tarifa media del plan
    return query select 'metric', 'hours', 'all', 'Horas de fábrica', 'Factory hours', 200, 'down', 'flow', 'h', round(r.hours, 2), v_h, null::numeric, v_last, null::text,
      case when v_h is not null then jsonb_build_array(erp.flash_cause('volume', r.vol, case when r.same then array[r.done, round(r.td, 2), r.norm, r.rate] end),
        erp.flash_cause('productivity', v_h * v_plan - r.std_eur, case when r.same then array[v_h, round(r.std, 2), r.rate] end),
        erp.flash_cause('rate', v_paid - v_h * v_plan, array[round(v_paid / nullif(v_h, 0), 4), round(v_plan, 4), v_h])) end;
    return query select 'margin', 'labour', 'all', 'Mano de obra', 'Labour', 200, 'down', null::text, 'eur', round(r.eur, 2), round(v_paid, 2), round(case when v_h is null then r.eur else v_paid + r.eur * (1 - s) end, 2),
      v_last, case when v_h is null then 'plan' else 'real' end, null::jsonb;
  end if;

  -- los materiales, uno a uno: volumen, cantidad (a precio del plan) y precio (con los kilos reales)
  for r in with p as (select * from erp.flash_factory_plan(p_company, v_y, v_m))
           select m.concept, max(m.concept_en) as concept_en, max(m.unit) as unit, min(m.sort) as sort, sum(b.qty * m.qty) as kg, sum(b.qty * m.qty * m.price) as eur, sum(o.done * m.qty) as std, sum(o.done * m.qty * m.price) as std_eur,
                  sum((o.done - b.qty * s) * m.qty * m.price) as vol, count(*) = 1 as same, sum(o.done) as done, sum(b.qty) * s as td, min(m.qty) as norm, min(m.price) as price
           from p m join p b on b.kind = 'product' and (m.product_id is null or m.product_id = b.product_id)
           cross join lateral (select coalesce(sum(z.boxes), 0) as done from erp.production_reports z where z.company_id = p_company and z.product_id = b.product_id and z.report_date between f and d) o
           where m.kind = 'material' group by m.concept order by min(m.sort), m.concept loop
    select sum((y->>'kg')::numeric), sum((y->>'kg')::numeric * (y->>'price')::numeric) into v_h, v_paid
    from erp.production_reports z, jsonb_array_elements(z.materials) y where z.company_id = p_company and z.report_date between f and d and y->>'concept' = r.concept;
    v_plan := r.eur / nullif(r.kg, 0);
    if v_last is not null then v_h := coalesce(v_h, 0); v_paid := coalesce(v_paid, 0); end if;
    return query select 'metric', 'material', r.concept, r.concept, r.concept_en, 300 + r.sort, 'down', 'flow', r.unit, round(r.kg, 2), v_h, null::numeric, v_last, null::text,
      case when v_h is not null then jsonb_build_array(erp.flash_cause('volume', r.vol, case when r.same then array[r.done, round(r.td, 2), r.norm, r.price] end),
        erp.flash_cause('quantity', v_h * v_plan - r.std_eur, case when r.same then array[v_h, round(r.std, 2), r.price] end),
        erp.flash_cause('price', v_paid - v_h * v_plan, case when v_h > 0 then array[round(v_paid / v_h, 4), round(v_plan, 4), v_h] end)) end;
    return query select 'margin', 'materials', r.concept, r.concept, r.concept_en, 300 + r.sort, 'down', null::text, 'eur', round(r.eur, 2), round(v_paid, 2), round(case when v_h is null then r.eur else v_paid + r.eur * (1 - s) end, 2),
      v_last, case when v_h is null then 'plan' else 'real' end, null::jsonb;
  end loop;

  -- los demás costes variables: volumen y gasto
  for r in with p as (select * from erp.flash_factory_plan(p_company, v_y, v_m))
           select m.concept, max(m.concept_en) as concept_en, min(m.sort) as sort, sum(b.qty * m.qty * m.price) as eur, sum(o.done * m.qty * m.price) as std, sum((o.done - b.qty * s) * m.qty * m.price) as vol,
                  min(m.qty * m.price) = max(m.qty * m.price) as same, sum(o.done) as done, sum(b.qty) * s as td, min(m.qty * m.price) as price
           from p m join p b on b.kind = 'product' and (m.product_id is null or m.product_id = b.product_id)
           cross join lateral (select coalesce(sum(z.boxes), 0) as done from erp.production_reports z where z.company_id = p_company and z.product_id = b.product_id and z.report_date between f and d) o
           where m.kind = 'variable' group by m.concept order by min(m.sort), m.concept loop
    select sum(c.amount) into v_real from erp.daily_costs c where c.company_id = p_company and c.concept = r.concept and c.cost_date between f and d;
    return query select 'metric', 'variable', r.concept, r.concept, r.concept_en, 400 + r.sort, 'down', 'flow', 'eur', round(r.eur, 2), v_real, null::numeric, v_last, null::text,
      case when v_real is not null then jsonb_build_array(erp.flash_cause('volume', r.vol, case when r.same then array[r.done, round(r.td, 2), r.price] end), erp.flash_cause('spending', v_real - r.std, array[v_real, round(r.std, 2)])) end;
    return query select 'margin', 'variable', r.concept, r.concept, r.concept_en, 400 + r.sort, 'down', null::text, 'eur', round(r.eur, 2), v_real, round(case when v_real is null then r.eur else v_real + r.eur * (1 - s) end, 2),
      v_last, case when v_real is null then 'plan' else 'real' end, null::jsonb;
  end loop;

  -- los fijos: lo gastado y lo ya comprometido, frente al plan de todo el mes. Si no llega al plan, se supone que se gastará
  for r in select x.* from erp.flash_factory_plan(p_company, v_y, v_m) x where x.kind = 'fixed' order by x.sort, x.concept loop
    v_plan := round(r.qty * r.price, 2);
    select sum(c.amount) filter (where c.cost_date <= d), sum(c.amount) filter (where c.cost_date > d) into v_real, v_com
    from erp.daily_costs c where c.company_id = p_company and c.concept = r.concept and c.cost_date between f and v_end;
    return query select 'metric', 'fixed', r.concept, r.concept, r.concept_en, 500 + r.sort, 'down', 'month', 'eur', v_plan, case when v_real is not null or v_com is not null then coalesce(v_real, 0) + coalesce(v_com, 0) end,
      null::numeric, case when v_real is not null or v_com is not null then d end, null::text,
      case when v_real is not null or v_com is not null then jsonb_build_array(erp.flash_cause('spent', coalesce(v_real, 0)), erp.flash_cause('committed', coalesce(v_com, 0)), erp.flash_cause('month_plan', -v_plan)) end;
    return query select 'margin', 'fixed', r.concept, r.concept, r.concept_en, 500 + r.sort, 'down', null::text, 'eur', v_plan, v_real, greatest(v_plan, coalesce(v_real, 0) + coalesce(v_com, 0)),
      d, case when v_real is null and v_com is null then 'plan' else 'real' end, null::jsonb;
  end loop;
end $function$
;
