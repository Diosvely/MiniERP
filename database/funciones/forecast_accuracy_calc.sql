-- =====================================================================
-- erp.forecast_accuracy_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0126_forecast_accuracy 0158_operation_date   →   la vigente es la de 0158_operation_date
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_accuracy_calc(p_run uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  r erp.forecast_runs; mc jsonb; v_cut date; v_start date; v_end date; v_days int; v_elapsed int;
  v_products jsonb; v_real jsonb; v_fc jsonb; v_matrix jsonb; v_rows jsonb; v_kinds jsonb;
  sv_a numeric; sv_e numeric; fx numeric; fx_a numeric; ex_a numeric; ex numeric; v_res numeric; v_fres numeric;
  v_err numeric; v_state text;
begin
  select * into r from erp.forecast_runs where id = p_run;
  if not found or not erp.can_report(r.company_id) then raise exception 'Forecast snapshot not found (or no permission)'; end if;
  v_cut := r.cutoff_date;
  v_start := date_trunc('month', v_cut)::date;
  v_end := (v_start + interval '1 month - 1 day')::date;
  v_days := extract(day from v_end)::int; v_elapsed := extract(day from v_cut)::int;
  v_state := erp.forecast_month_state(r.company_id, v_start);
  if v_state = 'open' then
    raise exception 'The month of this snapshot is not over yet: it can only be measured once the month is closed';
  elsif v_state = 'payroll' then
    raise exception 'The month of this snapshot is not closed: post its monthly payroll first, then measure it';
  end if;
  mc := erp.management_close(r.company_id, v_start);

  -- Lo real de cada producto, repartido en los tres tipos de la foto
  with prod as (
    select p.id, p.code, p.name, p.name_en, p.sort,
           coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(r.company_id, r.year) l where l.product_id = p.id), 0) as vc
    from erp.cost_products p where p.company_id = r.company_id),
  inv as (
    select il.product_id, coalesce(i.operation_date, i.invoice_date) <= v_cut as before,
           sum(il.sign * coalesce(il.quantity, 0) * case when i.document_kind = 'credit_memo' then -1 else 1 end) as boxes,
           sum(il.sign * il.amount * case when i.document_kind = 'credit_memo' then -1 else 1 end) as amount
    from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id
    where il.company_id = r.company_id and il.product_id is not null and i.invoice_type = 'sale'
      and coalesce(i.operation_date, i.invoice_date) between v_start and v_end
    group by il.product_id, coalesce(i.operation_date, i.invoice_date) <= v_cut),
  ord as (
    select o.product_id, sum(o.boxes) as boxes, sum(round(o.boxes * o.price, 2)) as amount
    from erp.customer_orders o
    where o.company_id = r.company_id and o.status = 'confirmed' and o.delivery_date > v_cut and o.delivery_date <= v_end
      and o.created_at <= r.created_at
    group by o.product_id),
  fl as (
    select l.product, l.kind, sum(l.quantity) filter (where l.section = 'sales') as boxes,
           sum(l.amount) filter (where l.section = 'sales') as sales, sum(l.amount) filter (where l.section = 'variable') as variable
    from erp.forecast_lines l where l.run_id = r.id and l.section in ('sales', 'variable') and l.product is not null
    group by l.product, l.kind),
  base as (
    select prod.*,
           coalesce((select boxes from inv where inv.product_id = prod.id and inv.before), 0) as a_boxes,
           coalesce((select amount from inv where inv.product_id = prod.id and inv.before), 0) as a_sales,
           coalesce((select boxes from inv where inv.product_id = prod.id and not inv.before), 0) as l_boxes,
           coalesce((select amount from inv where inv.product_id = prod.id and not inv.before), 0) as l_sales,
           coalesce(ord.boxes, 0) as o_boxes, coalesce(ord.amount, 0) as o_sales
    from prod left join ord on ord.product_id = prod.id),
  calc as (
    select base.*, greatest(least(o_boxes, l_boxes), 0) as c_boxes,
           case when o_boxes > 0 then round(o_sales * greatest(least(o_boxes, l_boxes), 0) / o_boxes, 2) else 0 end as c_sales
    from base),
  real as (
    select calc.*, l_boxes - c_boxes as e_boxes, l_sales - c_sales as e_sales from calc),
  both_ as (
    select real.*,
           jsonb_build_object(
             'actual', jsonb_build_object('boxes', coalesce(fa.boxes, 0), 'sales', coalesce(fa.sales, 0), 'variable', coalesce(fa.variable, 0)),
             'committed', jsonb_build_object('boxes', coalesce(fc.boxes, 0), 'sales', coalesce(fc.sales, 0), 'variable', coalesce(fc.variable, 0)),
             'estimated', jsonb_build_object('boxes', coalesce(fe.boxes, 0), 'sales', coalesce(fe.sales, 0), 'variable', coalesce(fe.variable, 0))) as f,
           coalesce(fe.boxes, 0) as fe_boxes
    from real
    left join fl fa on fa.product = real.code and fa.kind = 'actual'
    left join fl fc on fc.product = real.code and fc.kind = 'committed'
    left join fl fe on fe.product = real.code and fe.kind = 'estimated')
  select jsonb_agg(jsonb_build_object('product', code, 'name', name, 'name_en', name_en, 'variable_cost', vc,
           'forecast', f,
           'real', jsonb_build_object(
             'actual', jsonb_build_object('boxes', a_boxes, 'sales', a_sales, 'variable', round(a_boxes * vc, 2)),
             'committed', jsonb_build_object('boxes', c_boxes, 'sales', c_sales, 'variable', round(c_boxes * vc, 2)),
             'estimated', jsonb_build_object('boxes', e_boxes, 'sales', e_sales, 'variable', round(e_boxes * vc, 2))),
           'estimated_boxes_error', fe_boxes - e_boxes,
           'boxes_error', (f#>>'{actual,boxes}')::numeric + (f#>>'{committed,boxes}')::numeric + fe_boxes - (a_boxes + c_boxes + e_boxes))
         order by sort, code)
  into v_products
  from both_
  where a_boxes <> 0 or l_boxes <> 0 or (f#>>'{actual,boxes}')::numeric <> 0 or (f#>>'{committed,boxes}')::numeric <> 0 or fe_boxes <> 0;
  v_products := coalesce(v_products, '[]');

  -- Costes variables de venta reales: lo contabilizado hasta el corte es real; después, estimado
  select coalesce(sum(jl.debit - jl.credit) filter (where je.posting_date <= v_cut), 0),
         coalesce(sum(jl.debit - jl.credit) filter (where je.posting_date > v_cut), 0)
  into sv_a, sv_e
  from erp.journal_lines jl join erp.journal_entries je on je.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where je.company_id = r.company_id and je.posting_date between v_start and v_end and g.account_no like '62%'
    and erp.expense_behaviour_of(r.company_id, 'admin', g.account_no) = 'variable';

  -- Fijos y extraordinarios reales, repartidos como en la foto
  fx := (mc#>>'{rows,fixed}')::numeric;
  fx_a := round(fx * v_elapsed / v_days, 2);
  ex := (mc#>>'{rows,extraordinary}')::numeric;
  select coalesce(sum((l->>'amount')::numeric) filter (where (l->>'date')::date <= v_cut), 0) into ex_a
  from jsonb_array_elements(mc->'lines') l where l->>'section' = 'extraordinary';

  -- Lo real por partida y tipo
  select jsonb_build_object(
    'sales', jsonb_build_object('actual', sum((x#>>'{real,actual,sales}')::numeric), 'committed', sum((x#>>'{real,committed,sales}')::numeric),
                                'estimated', sum((x#>>'{real,estimated,sales}')::numeric)),
    'variable', jsonb_build_object('actual', sum((x#>>'{real,actual,variable}')::numeric), 'committed', sum((x#>>'{real,committed,variable}')::numeric),
                                   'estimated', sum((x#>>'{real,estimated,variable}')::numeric)))
  into v_real from jsonb_array_elements(v_products) x;
  v_real := jsonb_build_object(
    'sales', coalesce(v_real->'sales', '{"actual": 0, "committed": 0, "estimated": 0}'),
    'variable', coalesce(v_real->'variable', '{"actual": 0, "committed": 0, "estimated": 0}'),
    'selling_variable', jsonb_build_object('actual', sv_a, 'committed', 0, 'estimated', sv_e),
    'fixed', jsonb_build_object('actual', fx_a, 'committed', fx - fx_a, 'estimated', 0),
    'extraordinary', jsonb_build_object('actual', ex_a, 'committed', ex - ex_a, 'estimated', 0));
  -- los nulos (sin productos) a cero
  select jsonb_object_agg(s.key, (select jsonb_object_agg(k.key, coalesce(nullif(k.value, 'null'::jsonb), '0'::jsonb)) from jsonb_each(s.value) k))
  into v_real from jsonb_each(v_real) s;

  -- Lo previsto por partida y tipo: las líneas de la foto, tal como se guardaron
  select jsonb_object_agg(sec, jsonb_build_object(
           'actual', coalesce((select sum(l.amount) from erp.forecast_lines l where l.run_id = r.id and l.section = sec and l.kind = 'actual'), 0),
           'committed', coalesce((select sum(l.amount) from erp.forecast_lines l where l.run_id = r.id and l.section = sec and l.kind = 'committed'), 0),
           'estimated', coalesce((select sum(l.amount) from erp.forecast_lines l where l.run_id = r.id and l.section = sec and l.kind = 'estimated'), 0)))
  into v_fc
  from unnest(array['sales', 'variable', 'selling_variable', 'fixed', 'extraordinary']) sec;

  -- La matriz partida × tipo, con margen y resultado (signo: las de coste restan)
  with secs(sec, sign, o) as (values ('sales', 1, 1), ('variable', -1, 2), ('selling_variable', -1, 3), ('fixed', -1, 5), ('extraordinary', -1, 6)),
  kinds(kind) as (values ('actual'), ('committed'), ('estimated')),
  cell as (
    select s.sec, s.sign, s.o, k.kind, (v_fc#>>array[s.sec, k.kind])::numeric as f, (v_real#>>array[s.sec, k.kind])::numeric as a
    from secs s cross join kinds k),
  agg as (
    select sec, o, kind, f, a from cell
    union all select 'margin', 4, kind, sum(sign * f) filter (where o <= 3), sum(sign * a) filter (where o <= 3) from cell group by kind
    union all select 'result', 7, kind, sum(sign * f), sum(sign * a) from cell group by kind)
  select jsonb_object_agg(sec, m) into v_matrix
  from (select sec, jsonb_object_agg(kind, jsonb_build_object('forecast', f, 'real', a, 'error', f - a))
          || jsonb_build_object('total', jsonb_build_object('forecast', sum(f), 'real', sum(a), 'error', sum(f) - sum(a))) as m
        from agg group by sec) z;

  v_fres := (v_matrix#>>'{result,total,forecast}')::numeric;
  v_res := (v_matrix#>>'{result,total,real}')::numeric;
  v_err := v_fres - v_res;

  -- Por partida (§3.1): previsión, real, error, error absoluto y error % sobre el resultado real
  select jsonb_object_agg(sec, jsonb_build_object('forecast', f, 'real', a, 'error', f - a, 'abs_error', abs(f - a),
           'error_pct', case when v_res <> 0 then round((f - a) / abs(v_res) * 100, 2) end))
  into v_rows
  from (select sec, (v_matrix#>>array[sec, 'total', 'forecast'])::numeric as f, (v_matrix#>>array[sec, 'total', 'real'])::numeric as a
        from unnest(array['sales', 'variable', 'selling_variable', 'margin', 'fixed', 'extraordinary', 'result']) sec) z;

  -- Por tipo (§3.2), en el resultado: el margen de lo real, de lo comprometido y de lo estimado, y los fijos y
  -- extraordinarios (que en la foto son real devengado y comprometido). Suman el error del resultado.
  select jsonb_agg(jsonb_build_object('kind', k, 'forecast', f, 'real', a, 'error', f - a, 'abs_error', abs(f - a),
           'error_pct', case when v_res <> 0 then round((f - a) / abs(v_res) * 100, 2) end,
           'share', case when v_err <> 0 then round((f - a) / v_err * 100, 1) end) order by o)
  into v_kinds
  from (select 'actual' as k, 1 as o, (v_matrix#>>'{margin,actual,forecast}')::numeric as f, (v_matrix#>>'{margin,actual,real}')::numeric as a
        union all select 'committed', 2, (v_matrix#>>'{margin,committed,forecast}')::numeric, (v_matrix#>>'{margin,committed,real}')::numeric
        union all select 'estimated', 3, (v_matrix#>>'{margin,estimated,forecast}')::numeric, (v_matrix#>>'{margin,estimated,real}')::numeric
        union all select 'fixed', 4,
          -((v_matrix#>>'{fixed,total,forecast}')::numeric + (v_matrix#>>'{extraordinary,total,forecast}')::numeric),
          -((v_matrix#>>'{fixed,total,real}')::numeric + (v_matrix#>>'{extraordinary,total,real}')::numeric)) z;

  return jsonb_build_object(
    'run', jsonb_build_object('id', r.id, 'year', r.year, 'month', r.month, 'cutoff_date', r.cutoff_date, 'created_at', r.created_at,
                              'result', r.result, 'scenario', r.scenario, 'scenario_params', r.scenario_params),
    'company_id', r.company_id,
    'days', jsonb_build_object('elapsed', v_elapsed, 'left', v_days - v_elapsed, 'total', v_days),
    'forecast_result', v_fres, 'actual_result', v_res, 'error', v_err, 'abs_error', abs(v_err),
    'error_pct', case when v_res <> 0 then round(v_err / abs(v_res) * 100, 2) end,
    'direction', case when v_err > 0 then 'optimistic' when v_err < 0 then 'pessimistic' else 'exact' end,
    'rows', v_rows, 'kinds', v_kinds, 'matrix', v_matrix, 'products', v_products,
    'main_kind', (select x->>'kind' from jsonb_array_elements(v_kinds) x order by abs((x->>'error')::numeric) desc, (x->>'kind') = 'estimated' desc limit 1),
    'close', mc - 'lines' - 'products', 'costing', mc->'costing');
end $function$
;
