-- =====================================================================
-- erp.flash_online · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_online(p_company uuid, p_date date, d date, f date, s numeric)
 RETURNS TABLE(kind text, metric text, item text, label text, label_en text, sort integer, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r record; b erp.budget_models; h jsonb; c jsonb; v_y int := extract(year from f); v_m int := extract(month from f); v_last date; v_n numeric; v_o numeric := 0; v_op numeric := 0; pol erp.return_policies; v_ads numeric;
  v_ship_unit numeric; x jsonb; p numeric[] := array_fill(0::numeric, array[7]); a numeric[] := array_fill(0::numeric, array[7]); q numeric[]; z numeric[]; k text[] := array['product', 'shipping_charged', 'returns', 'goods', 'channel_fees', 'shipping_cost', 'advertising'];
  i int; v_kpi jsonb; v_when date; v_plan_when numeric; v_sort int := 0; v_fee numeric; v_all numeric;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y; h := b.assumptions; v_ship_unit := erp.budget_at(h->'ship_cost', v_m);
  select max(sale_date), sum(card_fee) into v_last, v_fee from erp.daily_sales where company_id = p_company and sale_date between f and d;
  select coalesce(sum(l.amount), 0) into v_ads from erp.flash_model_lines(p_company, v_y, v_m) l where l.section = 'fixed' and l.label ~* 'publicidad';
  for c in select * from jsonb_array_elements(h->'channels') loop
    v_sort := v_sort + 1;
    select g.id, g.code, g.name, g.name_en into r from erp.goods_families g where g.company_id = p_company and g.code = c->>'code';
    -- el plan del canal, de las líneas del presupuesto
    select array[coalesce(sum(l.amount) filter (where l.concept = 'orders'), 0), coalesce(sum(l.amount) filter (where l.concept = 'shipping'), 0), coalesce(sum(l.amount) filter (where l.concept = 'returns'), 0),
                 -coalesce(sum(l.amount) filter (where l.concept = 'cost_of_sales'), 0), -coalesce(sum(l.amount) filter (where l.concept in ('gateway_fee', 'marketplace_fee')), 0), -coalesce(sum(l.amount) filter (where l.concept = 'shipping_cost'), 0), 0]
      into q from erp.flash_model_lines(p_company, v_y, v_m) l where l.label = r.name;
    v_n := round(q[1] / nullif(erp.budget_at(h->'price', v_m), 0), 0); v_op := v_op + v_n;
    select jsonb_build_object('orders', coalesce(sum(l.orders), 0), 'base', coalesce(sum(l.base), 0), 'shipping', coalesce(sum(l.shipping), 0)) into x
    from erp.daily_sales_lines l join erp.daily_sales t on t.id = l.daily_sales_id where l.family_id = r.id and t.sale_date between f and d;
    select * into pol from erp.return_policies y where y.family_id = r.id and y.valid_from <= d order by y.valid_from desc limit 1;
    z := array[(x->>'base')::numeric, (x->>'shipping')::numeric, -round((x->>'base')::numeric * coalesce(pol.return_rate, (c->>'returns')::numeric, 0) / 100, 2), 0, 0, 0, 0];
    -- la mercancía: la de lo vendido menos la que volverá y se puede vender
    z[4] := -round((x->>'orders')::numeric * erp.budget_at(h->'cost', v_m), 2) + case when pol.id is null then 0 else erp.return_goods_cost(-z[3], pol.cost_pct, pol.resale_pct) end;
    z[5] := -case when c->>'kind' = 'marketplace' then round(z[1] * erp.budget_at(c->'fee_pct', v_m) / 100, 2) else coalesce(v_fee, 0) end;
    z[6] := -round((x->>'orders')::numeric * v_ship_unit, 2);
    v_o := v_o + (x->>'orders')::numeric;
    for i in 1..7 loop p[i] := p[i] + q[i]; a[i] := a[i] + z[i]; end loop;
    return query select 'metric', 'orders', r.code, r.name, r.name_en, 200 + v_sort, 'up', 'flow', 'order', v_n, case when v_last is not null then (x->>'orders')::numeric end, null::numeric, v_last, null::text,
      case when v_last is not null then jsonb_build_array(erp.flash_cause('volume', ((x->>'orders')::numeric - v_n * s) * (q[1] + q[2]) / nullif(v_n, 0), array[(x->>'orders')::numeric, round(v_n * s, 2), round((q[1] + q[2]) / nullif(v_n, 0), 2)]),
        erp.flash_cause('sale_price', z[1] + z[2] - (x->>'orders')::numeric * (q[1] + q[2]) / nullif(v_n, 0))) end;
    return query select 'metric', 'return_rate', r.code, r.name, r.name_en, 300 + v_sort, 'down', 'level', 'pct', erp.budget_at(c->'returns', v_m), pol.return_rate, null::numeric, case when pol.id is not null then greatest(pol.valid_from, f) end, null::text, null::jsonb;
    for i in 1..6 loop
      if q[i] <> 0 or z[i] <> 0 then
        return query select 'margin', k[i], r.code, r.name, r.name_en, i * 100 + v_sort, case when i <= 3 then 'up' else 'down' end, null::text, 'eur', case when i <= 3 then q[i] else -q[i] end,
          case when v_last is not null then case when i <= 3 then z[i] else -z[i] end end, round(case when i <= 3 then 1 else -1 end * case when v_last is null then q[i] else z[i] + q[i] * (1 - s) end, 2), v_last, case when v_last is null or i = 6 then 'plan' else 'real' end, null::jsonb;
      end if;
    end loop;
  end loop;
  p[7] := -v_ads; a[7] := -round(v_ads * s, 2);
  -- la publicidad: la factura llega a fin de mes, así que hasta entonces se cuenta su parte del plan
  return query select 'margin', 'advertising', 'all', null::text, null::text, 750, 'down', null::text, 'eur', v_ads, null::numeric, v_ads, null::date, 'plan', null::jsonb where v_ads <> 0;
  select sum(y) into v_all from unnest(p) y;
  if v_op > 0 then
    return query select 'metric', 'contribution', 'all', 'Lo que deja cada pedido', 'What each order leaves', 100, 'up', 'level', 'eur_unit', round(v_all / v_op, 2), case when v_o > 0 then round((select sum(y) from unnest(a) y) / v_o, 2) end, null::numeric, v_last, null::text,
      case when v_o > 0 then (select jsonb_agg(erp.flash_cause(k[n], a[n] / v_o - p[n] / v_op) order by n) from generate_series(1, 7) n) end;
  end if;
  -- el envío de verdad, por pedido: solo se sabe con la factura del transporte, a fin de mes
  for i in 0..1 loop
    v_when := (f - make_interval(months => i))::date;
    if exists (select 1 from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id where e.company_id = p_company and e.status = 'posted' and g.account_no ~ '^624' and l.debit > 0
               and e.posting_date between v_when and (v_when + interval '1 month')::date - 1) then
      v_kpi := erp.online_kpis(p_company, extract(year from v_when)::int, extract(month from v_when)::int);
      return query select 'metric', 'ship_unit', 'all', 'Envío por pedido', 'Shipping per order', 400, 'down', 'level', 'eur_unit', round(erp.budget_at(h->'ship_cost', extract(month from v_when)::int), 2),
        (select (y->>'value')::numeric from jsonb_array_elements(v_kpi->'kpis') y where y->>'code' = 'shipping_per_order'), null::numeric, (v_when + interval '1 month')::date - 1, null::text, null::jsonb where extract(year from v_when) = v_y;
      exit;
    end if;
  end loop;
end $function$
;
