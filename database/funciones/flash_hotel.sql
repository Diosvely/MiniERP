-- =====================================================================
-- erp.flash_hotel · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_hotel(p_company uuid, p_date date, d date, f date, s numeric)
 RETURNS TABLE(kind text, metric text, item text, label text, label_en text, sort integer, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; h jsonb; v_y int := extract(year from f); v_m int := extract(month from f); v_last date; v_nights numeric; v_rooms numeric; v_fb numeric; v_bar numeric; p_rooms numeric; p_fb numeric; p_nights numeric; p_food numeric; p_pct numeric;
  v_when date; v_pct numeric; v_seen date; i int; r record; v_has boolean; v_real numeric;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y; h := b.assumptions;
  select coalesce(sum(l.amount) filter (where l.concept = 'rooms'), 0), coalesce(sum(l.amount) filter (where l.concept = 'food_beverage'), 0), coalesce(sum(l.amount) filter (where l.concept = 'food_cost'), 0)
    into p_rooms, p_fb, p_food from erp.flash_model_lines(p_company, v_y, v_m) l;
  p_nights := round(p_rooms / nullif(erp.budget_at(h->'adr', v_m), 0), 0); p_pct := erp.budget_at(h->'fb_cost', v_m);
  select sum(x.n), round(sum(x.rev * x.share), 2), round(sum(x.rev * (1 - x.share)), 2) into v_nights, v_rooms, v_fb
  from (select t.rooms * erp.stay_nights_in(t.check_in, t.check_out, f, d) as n, t.rooms * erp.stay_nights_in(t.check_in, t.check_out, f, d) * t.price as rev,
               coalesce((select sum(y.standalone_price) filter (where q.role = 'rooms') / nullif(sum(y.standalone_price), 0) from erp.bundle_parts y left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = y.account_id
                         left join erp.departments q on q.id = ad.department_id where y.bundle_id = t.bundle_id), 1) as share
        from erp.stays t where t.company_id = p_company and t.status not in ('no_show', 'cancelled') and t.check_in <= d and t.check_out > f) x where x.n > 0;
  select max(z.sale_date), sum(l.base) into v_last, v_bar from erp.daily_sales z join erp.daily_sales_lines l on l.daily_sales_id = z.id where z.company_id = p_company and z.sale_date between f and d;
  v_has := v_nights is not null or v_last is not null;
  if v_has then v_nights := coalesce(v_nights, 0); v_rooms := coalesce(v_rooms, 0); v_fb := coalesce(v_fb, 0) + coalesce(v_bar, 0); v_last := d; end if;
  return query select 'metric', 'nights', 'all', 'Noches ocupadas', 'Occupied nights', 200, 'up', 'flow', 'night', p_nights, v_nights, null::numeric, v_last, null::text,
    case when v_has then jsonb_build_array(erp.flash_cause('volume', (v_nights - p_nights * s) * p_rooms / nullif(p_nights, 0), array[v_nights, round(p_nights * s, 2), round(p_rooms / nullif(p_nights, 0), 2)])) end;
  return query select 'metric', 'adr', 'all', 'Precio medio por noche', 'Average price per night', 300, 'up', 'level', 'eur_unit', round(p_rooms / nullif(p_nights, 0), 2), round(v_rooms / nullif(v_nights, 0), 2), null::numeric, v_last, null::text,
    case when v_nights > 0 then jsonb_build_array(erp.flash_cause('sale_price', v_rooms - v_nights * p_rooms / nullif(p_nights, 0), array[round(v_rooms / v_nights, 2), round(p_rooms / nullif(p_nights, 0), 2), v_nights])) end;
  return query select 'metric', 'food_beverage', 'all', 'Alimentos y bebidas', 'Food and drinks', 400, 'up', 'flow', 'eur', p_fb, v_fb, null::numeric, v_last, null::text,
    case when v_has then jsonb_build_array(erp.flash_cause('volume', (v_nights - p_nights * s) * p_fb / nullif(p_nights, 0)), erp.flash_cause('sale_price', v_fb - v_nights * p_fb / nullif(p_nights, 0))) end;
  -- el coste de la comida: solo se sabe con el recuento de fin de mes. El del mes, si ya está; si no, el del mes anterior
  for i in 0..1 loop
    v_when := (f - make_interval(months => i))::date;
    select g.count_date into v_seen from erp.goods_counts g where g.company_id = p_company and g.status = 'posted' and g.year = extract(year from v_when) and g.month = extract(month from v_when) limit 1;
    if v_seen is not null then
      select (y->>'value')::numeric into v_pct from jsonb_array_elements(erp.hotel_kpis(p_company, extract(year from v_when)::int, extract(month from v_when)::int)->'kpis') y where y->>'code' = 'fb_cost';
      exit;
    end if;
  end loop;
  return query select 'metric', 'food_cost', 'all', 'Coste de la comida sobre su venta', 'Food cost over its sales', 100, 'down', 'level', 'pct', p_pct, v_pct, null::numeric, v_seen, null::text,
    case when v_pct is not null and v_has then jsonb_build_array(erp.flash_cause('volume', (v_fb - p_fb * s) * p_pct / 100, array[v_fb, round(p_fb * s, 2), round(p_pct / 100, 4)]),
      erp.flash_cause('spending', v_fb * (v_pct - p_pct) / 100, array[round(v_pct / 100, 4), round(p_pct / 100, 4), v_fb])) end;
  -- la previsión del margen
  for r in select l.* from erp.flash_model_lines(p_company, v_y, v_m) l where l.section in ('income', 'variable') order by l.section, l.sort loop
    v_real := case r.concept when 'rooms' then v_rooms when 'food_beverage' then v_fb when 'food_cost' then round(v_fb * coalesce(v_pct, p_pct) / 100, 2)
                             when 'commission' then round(v_rooms * r.amount / nullif(p_rooms, 0), 2) when 'amenities' then round(v_nights * r.amount / nullif(p_nights, 0), 2) end;
    return query select 'margin', r.concept, 'all', null::text, null::text, case r.section when 'income' then 100 else 200 end + r.sort, case r.section when 'income' then 'up' else 'down' end, null::text, 'eur', r.amount, v_real,
      round(case when v_real is null then r.amount else v_real + r.amount * (1 - s) end, 2), v_last, case when v_real is null or r.concept in ('commission', 'amenities') then 'plan' else 'real' end, null::jsonb;
  end loop;
end $function$
;
