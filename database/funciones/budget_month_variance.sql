-- =====================================================================
-- erp.budget_month_variance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_month_variance(p_budget uuid, p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  m erp.cost_months; b erp.budgets; g jsonb; bp jsonb; v_products jsonb; v_fixed_lines jsonb;
  v_rb numeric; v_bb numeric; v_mb numeric; v_avg numeric;
  v_rr numeric; v_margin_real numeric; v_price numeric; v_volume numeric; v_mix_target numeric; v_mix0 numeric; v_adj numeric;
  v_costs numeric; v_fixed numeric; v_total numeric; v_last text;
begin
  select * into m from erp.cost_months where id = p_month;
  select * into b from erp.budgets where id = p_budget;
  g := erp.cost_margin(p_month);
  bp := erp.budget_pyg(p_budget, m.month);

  -- Por producto: lo presupuestado (cajas, precio, margen por caja) y lo real (cajas, precio); si un producto se vende
  -- sin estar en el presupuesto, su precio presupuestado es el real (sin desviación de precio) y 0 cajas previstas.
  with bud as (select l.code, l.boxes, l.price, l.variable_cost as vc from erp.budget_sales_lines(p_budget) l where l.month = m.month),
  act as (select x->>'product' as code, (x->>'sold')::numeric as sold, (x->>'price')::numeric as price,
                 (x->>'variable_cost')::numeric as vc, x->>'name' as name, x->>'name_en' as name_en
          from jsonb_array_elements(g->'products') x),
  prods as (select p.code, p.name, p.name_en, p.sort,
                   coalesce(bud.boxes, 0) as b_boxes, coalesce(bud.price, act.price, 0) as b_price,
                   coalesce(bud.vc, act.vc, 0) as vc, coalesce(act.sold, 0) as r_boxes, coalesce(act.price, bud.price, 0) as r_price
            from erp.cost_products p left join bud on bud.code = p.code left join act on act.code = p.code
            where p.company_id = m.company_id and (bud.code is not null or coalesce(act.sold, 0) <> 0)),
  tot as (select sum(b_boxes) as tb, sum(r_boxes) as tr from prods)
  select jsonb_agg(jsonb_build_object('product', x.code, 'name', x.name, 'name_en', x.name_en,
           'budget_boxes', x.b_boxes, 'budget_price', x.b_price, 'variable_cost', x.vc, 'budget_margin_box', x.b_price - x.vc,
           'actual_boxes', x.r_boxes, 'actual_price', x.r_price,
           'weight', case when x.tb > 0 then round(x.b_boxes / x.tb * 100, 4) end,
           'expected_boxes', case when x.tb > 0 then round(x.tr * x.b_boxes / x.tb, 2) end,
           'price_effect', round((x.r_price - x.b_price) * x.r_boxes, 2),
           'mix', case when x.tb > 0 then round((x.r_boxes - x.tr * x.b_boxes / x.tb) * (x.b_price - x.vc), 2) else 0 end)
           order by x.sort, x.code)
  into v_products from (select prods.*, tot.tb, tot.tr from prods, tot) x;
  v_products := coalesce(v_products, '[]');

  v_bb := (bp->>'boxes')::numeric;
  v_mb := (bp->>'margin')::numeric;
  v_rb := (bp->>'result')::numeric;
  v_rr := (g#>>'{management,result}')::numeric;
  -- el margen real a coste variable estándar, antes de los costes variables de venta (que van con los costes)
  v_margin_real := (g#>>'{management,margin}')::numeric + (g#>>'{management,selling_variable}')::numeric;

  select coalesce(sum((x->>'price_effect')::numeric), 0), coalesce(sum((x->>'mix')::numeric), 0)
  into v_price, v_mix0 from jsonb_array_elements(v_products) x;
  -- volumen: con el margen medio presupuestado por caja; sin cajas presupuestadas, todo el margen es volumen
  if v_bb > 0 then
    v_avg := v_mb / v_bb;
    v_volume := round(((g#>>'{totals,boxes}')::numeric - v_bb) * v_avg, 2);
  else
    v_volume := v_margin_real - v_price - v_mb;
  end if;
  -- la mezcla cuadra la parte del margen: el último producto absorbe el céntimo del redondeo, si hace falta
  v_mix_target := v_margin_real - v_price - v_mb - v_volume;
  v_adj := v_mix_target - v_mix0;
  if v_adj <> 0 and jsonb_array_length(v_products) > 0 then
    v_last := v_products->-1->>'product';
    v_products := (select jsonb_agg(case when t.x->>'product' = v_last
                                         then t.x || jsonb_build_object('mix', (t.x->>'mix')::numeric + v_adj, 'mix_rounding', v_adj)
                                         else t.x end order by t.o)
                   from jsonb_array_elements(v_products) with ordinality t(x, o));
  end if;
  v_costs := -((g#>>'{management,variances}')::numeric + (g#>>'{management,selling_variable}')::numeric);
  v_fixed := (bp->>'fixed')::numeric - (g#>>'{management,fixed}')::numeric;
  v_total := v_price + v_volume + v_mix_target + v_costs + v_fixed;

  -- los fijos, cuenta a cuenta: presupuesto frente a real
  select jsonb_agg(jsonb_build_object('scope', z.scope, 'account', z.account,
           'label', erp.expense_label(m.company_id, z.scope, z.account), 'label_en', erp.expense_label(m.company_id, z.scope, z.account, true),
           'budget', z.bud, 'actual', z.act, 'effect', z.bud - z.act) order by z.scope desc, z.account)
  into v_fixed_lines
  from (select k.scope, k.account, coalesce(sum(k.bud), 0) as bud, coalesce(sum(k.act), 0) as act
        from (select f.scope, f.account, f.amount as bud, null::numeric as act from erp.budget_fixed f where f.budget_id = p_budget and f.month = m.month
              union all
              select erp.expense_scope(c.kind), btrim(i.account), null, i.amount
              from erp.cost_month_inputs(p_month) i join erp.cost_centers c on c.id = i.center_id
              where i.month_id = p_month and i.concept <> 'material' and coalesce(i.behavior, 'fixed') = 'fixed'
                and c.kind in ('production', 'finished', 'outside')) k
        group by k.scope, k.account) z;

  return jsonb_build_object(
    'month', m.month, 'year', m.year, 'status', m.status,
    'budget', jsonb_build_object('boxes', v_bb, 'sales', (bp->>'sales')::numeric, 'variable', (bp->>'variable')::numeric,
              'margin', v_mb, 'variances', 0, 'fixed', (bp->>'fixed')::numeric, 'result', v_rb,
              'average_margin', round(v_avg, 4)),
    'actual', jsonb_build_object('boxes', (g#>>'{totals,boxes}')::numeric, 'sales', (g#>>'{management,sales}')::numeric,
              'variable', (g#>>'{management,variable_sold}')::numeric, 'margin', v_margin_real,
              'variances', (g#>>'{management,variances}')::numeric + (g#>>'{management,selling_variable}')::numeric,
              'variance_materials', (g#>>'{management,variance_materials}')::numeric,
              'variance_conversion', (g#>>'{management,variance_conversion}')::numeric,
              'selling_variable', (g#>>'{management,selling_variable}')::numeric,
              'fixed', (g#>>'{management,fixed}')::numeric, 'result', v_rr),
    'partition', jsonb_build_object('price', v_price, 'volume', v_volume, 'mix', v_mix_target, 'costs', v_costs,
              'fixed', v_fixed, 'total', v_total, 'difference', v_rr - v_rb, 'check', v_total - (v_rr - v_rb),
              'mix_rounding', v_adj),
    'products', v_products,
    'fixed_lines', coalesce(v_fixed_lines, '[]'));
end $function$
;
