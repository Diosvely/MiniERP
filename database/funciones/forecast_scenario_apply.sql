-- =====================================================================
-- erp.forecast_scenario_apply · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0126_forecast_accuracy   →   la vigente es la de 0126_forecast_accuracy
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_scenario_apply(f jsonb, p_pace numeric, p_price numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_el int := (f#>>'{days,elapsed}')::int; v_left int := (f#>>'{days,left}')::int;
  v_products jsonb; v_lines jsonb; v_rows jsonb;
  s_a numeric; s_c numeric; s_e numeric; v_a numeric; v_c numeric; v_e numeric; sv_a numeric; sv_e numeric; v_boxes numeric;
  fx numeric; ex numeric; fx_a numeric; ex_a numeric; fx_c numeric; ex_c numeric;
begin
  select jsonb_agg(x || jsonb_build_object('pace_boxes', pc, 'estimated_boxes', eb, 'total_boxes', a + c + eb, 'estimated_price', pr,
           'estimated_sales', round(eb * pr, 2), 'estimated_variable', round(eb * vc, 2)) order by n)
  into v_products
  from (select x, n, a, c, vc, pr,
               case when v_el > 0 then floor(a * v_left * p_pace / v_el) else 0 end + 0 as pc,
               greatest(case when v_el > 0 then floor(a * v_left * p_pace / v_el - c) else 0 end, 0) as eb
        from (select x, n, (x->>'actual_boxes')::numeric as a, (x->>'committed_boxes')::numeric as c, (x->>'variable_cost')::numeric as vc,
                     round((x->>'estimated_price')::numeric * p_price, 4) as pr
              from jsonb_array_elements(f->'products') with ordinality t(x, n)) y) z;
  v_products := coalesce(v_products, '[]');

  -- Las líneas de ventas y coste variable, como en erp.forecast_month
  with p as (select x, n from jsonb_array_elements(v_products) with ordinality t(x, n)),
  sales as (
    select 'sales' as section, 'Ventas · ' || (x->>'name') as concept, '70' as account, x->>'product' as product,
           (x->>'actual_boxes')::numeric as qty, (x->>'actual_sales')::numeric as amount, 'actual' as kind, 'invoices' as source, 1 as o, n from p
    union all select 'sales', 'Ventas · ' || (x->>'name'), '70', x->>'product', (x->>'committed_boxes')::numeric, (x->>'committed_sales')::numeric, 'committed', 'orders', 2, n from p
    union all select 'sales', 'Ventas · ' || (x->>'name'), '70', x->>'product', (x->>'estimated_boxes')::numeric, (x->>'estimated_sales')::numeric, 'estimated', 'pace', 3, n from p
    union all select 'variable', 'Coste variable estándar · ' || (x->>'name'), null, x->>'product', (x->>'actual_boxes')::numeric, (x->>'actual_variable')::numeric, 'actual', 'standard', 4, n from p
    union all select 'variable', 'Coste variable estándar · ' || (x->>'name'), null, x->>'product', (x->>'committed_boxes')::numeric, (x->>'committed_variable')::numeric, 'committed', 'standard', 5, n from p
    union all select 'variable', 'Coste variable estándar · ' || (x->>'name'), null, x->>'product', (x->>'estimated_boxes')::numeric, (x->>'estimated_variable')::numeric, 'estimated', 'standard', 6, n from p)
  select jsonb_agg(jsonb_build_object('section', section, 'concept', concept, 'account', account, 'product', product, 'quantity', qty,
           'amount', amount, 'kind', kind, 'source', source) order by o, n)
  into v_lines from sales where amount <> 0 or qty <> 0;
  v_lines := coalesce(v_lines, '[]');

  select coalesce(sum((x->>'actual_sales')::numeric), 0), coalesce(sum((x->>'committed_sales')::numeric), 0),
         coalesce(sum((x->>'estimated_sales')::numeric), 0), coalesce(sum((x->>'actual_variable')::numeric), 0),
         coalesce(sum((x->>'committed_variable')::numeric), 0), coalesce(sum((x->>'estimated_variable')::numeric), 0),
         coalesce(sum((x->>'total_boxes')::numeric), 0)
  into s_a, s_c, s_e, v_a, v_c, v_e, v_boxes from jsonb_array_elements(v_products) x;

  -- Los costes variables de venta: lo real igual; lo que falta, en proporción a las ventas que faltan
  sv_a := coalesce((f#>>'{rows,selling_variable,actual}')::numeric, 0);
  sv_e := case when s_a <> 0 then round(sv_a * (s_c + s_e) / s_a, 2) else 0 end;
  if sv_a <> 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('section', 'selling_variable', 'concept', 'Costes variables de venta',
      'account', '62', 'amount', sv_a, 'kind', 'actual', 'source', 'journal'));
  end if;
  if sv_e <> 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('section', 'selling_variable', 'concept', 'Costes variables de venta',
      'account', '62', 'amount', sv_e, 'kind', 'estimated', 'source', 'pace'));
  end if;
  -- Los fijos y los extraordinarios, tal cual
  select v_lines || coalesce(jsonb_agg(l order by n), '[]') into v_lines
  from jsonb_array_elements(f->'lines') with ordinality t(l, n) where l->>'section' in ('fixed', 'extraordinary');

  fx_a := (f#>>'{rows,fixed,actual}')::numeric; fx_c := (f#>>'{rows,fixed,committed}')::numeric; fx := fx_a + fx_c;
  ex_a := (f#>>'{rows,extraordinary,actual}')::numeric; ex_c := (f#>>'{rows,extraordinary,committed}')::numeric; ex := ex_a + ex_c;
  v_rows := jsonb_build_object(
    'sales', jsonb_build_object('actual', s_a, 'committed', s_c, 'estimated', s_e, 'total', s_a + s_c + s_e, 'budget', f#>'{rows,sales,budget}'),
    'variable', jsonb_build_object('actual', v_a, 'committed', v_c, 'estimated', v_e, 'total', v_a + v_c + v_e, 'budget', f#>'{rows,variable,budget}'),
    'selling_variable', jsonb_build_object('actual', sv_a, 'committed', 0, 'estimated', sv_e, 'total', sv_a + sv_e, 'budget', f#>'{rows,selling_variable,budget}'),
    'margin', jsonb_build_object('actual', s_a - v_a - sv_a, 'committed', s_c - v_c, 'estimated', s_e - v_e - sv_e,
                                 'total', (s_a + s_c + s_e) - (v_a + v_c + v_e) - (sv_a + sv_e), 'budget', f#>'{rows,margin,budget}'),
    'fixed', f#>'{rows,fixed}',
    'extraordinary', f#>'{rows,extraordinary}',
    'result', jsonb_build_object('actual', s_a - v_a - sv_a - fx_a - ex_a, 'committed', s_c - v_c - fx_c - ex_c, 'estimated', s_e - v_e - sv_e,
                                 'total', (s_a + s_c + s_e) - (v_a + v_c + v_e) - (sv_a + sv_e) - fx - ex, 'budget', f#>'{rows,result,budget}'));

  return f || jsonb_build_object(
    'products', v_products, 'lines', v_lines, 'rows', v_rows,
    'boxes', jsonb_build_object('total', v_boxes, 'budget', f#>'{boxes,budget}'),
    'estimated_share', case when (s_a + s_c + s_e) <> 0 then round(s_e / (s_a + s_c + s_e) * 100, 1) else 0 end,
    'vs_budget', case when f->'vs_budget' is not null and f->'vs_budget' <> 'null'::jsonb and f#>>'{rows,result,budget}' is not null
                   then jsonb_build_object('total', (s_a + s_c + s_e) - (v_a + v_c + v_e) - (sv_a + sv_e) - fx - ex - (f#>>'{rows,result,budget}')::numeric) end,
    'scenario_factors', jsonb_build_object('pace', p_pace, 'price', p_price));
end $function$
;
