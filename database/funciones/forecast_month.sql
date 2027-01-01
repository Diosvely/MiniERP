-- =====================================================================
-- erp.forecast_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast 0158_operation_date   →   la vigente es la de 0158_operation_date
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_month(p_company uuid, p_cutoff date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_start date; v_end date; v_elapsed int; v_left int; v_days int; v_year int; v_month int;
  v_lines jsonb; v_products jsonb; v_payroll jsonb; b erp.budgets; bp jsonb;
  s_a numeric; s_c numeric; s_e numeric; v_a numeric; v_c numeric; v_e numeric; sv_a numeric; sv_e numeric;
  f_a numeric; f_c numeric; x_a numeric; x_c numeric; v_boxes numeric;
  v_margin numeric; v_fixed numeric; v_extra numeric; v_result numeric;
  v_price numeric; v_volume numeric; v_mix numeric; v_sell numeric; v_bmargin numeric; v_bboxes numeric;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_cutoff is null then raise exception 'The cut-off date is required'; end if;
  v_start := date_trunc('month', p_cutoff)::date;
  v_end := (v_start + interval '1 month - 1 day')::date;
  v_days := extract(day from v_end)::int;
  v_elapsed := extract(day from p_cutoff)::int;
  v_left := v_days - v_elapsed;
  v_year := extract(year from p_cutoff)::int; v_month := extract(month from p_cutoff)::int;

  -- Las ventas por producto: lo facturado hasta el corte, lo confirmado y lo estimado por ritmo (§2.2 a §2.4)
  with prod as (
    select p.id, p.code, p.name, p.name_en, p.sort, p.sale_price,
           coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(p_company, v_year) l where l.product_id = p.id), 0) as vc
    from erp.cost_products p where p.company_id = p_company),
  inv as (
    select il.product_id, sum(il.sign * coalesce(il.quantity, 0) * case when i.document_kind = 'credit_memo' then -1 else 1 end) as boxes,
           sum(il.sign * il.amount * case when i.document_kind = 'credit_memo' then -1 else 1 end) as amount
    from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id
    where il.company_id = p_company and il.product_id is not null and i.invoice_type = 'sale'
      and coalesce(i.operation_date, i.invoice_date) between v_start and p_cutoff
    group by il.product_id),
  ord as (
    select o.product_id, sum(o.boxes) as boxes, sum(round(o.boxes * o.price, 2)) as amount
    from erp.customer_orders o
    where o.company_id = p_company and o.status = 'confirmed' and o.delivery_date > p_cutoff and o.delivery_date <= v_end
    group by o.product_id),
  calc as (
    select prod.*, coalesce(inv.boxes, 0) as r_boxes, coalesce(inv.amount, 0) as r_sales,
           coalesce(ord.boxes, 0) as c_boxes, coalesce(ord.amount, 0) as c_sales,
           case when v_elapsed > 0 then floor(coalesce(inv.boxes, 0) * v_left / v_elapsed) else 0 end as pace,
           greatest(case when v_elapsed > 0 then floor(coalesce(inv.boxes, 0) * v_left / v_elapsed - coalesce(ord.boxes, 0)) else 0 end, 0) as e_boxes,
           case when coalesce(inv.boxes, 0) > 0 then round(inv.amount / inv.boxes, 4) else prod.sale_price end as e_price
    from prod left join inv on inv.product_id = prod.id left join ord on ord.product_id = prod.id)
  select jsonb_agg(jsonb_build_object('product', code, 'name', name, 'name_en', name_en,
           'actual_boxes', r_boxes, 'committed_boxes', c_boxes, 'pace_boxes', pace + 0, 'estimated_boxes', e_boxes,
           'total_boxes', r_boxes + c_boxes + e_boxes, 'variable_cost', vc, 'estimated_price', e_price,
           'actual_sales', r_sales, 'committed_sales', c_sales, 'estimated_sales', round(e_boxes * e_price, 2),
           'actual_variable', round(r_boxes * vc, 2), 'committed_variable', round(c_boxes * vc, 2),
           'estimated_variable', round(e_boxes * vc, 2)) order by sort, code)
  into v_products
  from calc where r_boxes <> 0 or c_boxes <> 0 or e_boxes <> 0;
  v_products := coalesce(v_products, '[]');

  -- Las líneas: cada importe con su sección, su tipo y su origen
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

  -- Costes variables de venta (AF-82): lo contabilizado hasta el corte en cuentas de servicios exteriores variables de
  -- administración y venta (por defecto, la 624); el resto, en proporción a las ventas que faltan
  select coalesce(sum(jl.debit - jl.credit), 0) into sv_a
  from erp.journal_lines jl join erp.journal_entries je on je.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where je.company_id = p_company and je.posting_date between v_start and p_cutoff and g.account_no like '62%'
    and erp.expense_behaviour_of(p_company, 'admin', g.account_no) = 'variable';
  sv_e := case when s_a <> 0 then round(sv_a * (s_c + s_e) / s_a, 2) else 0 end;
  if sv_a <> 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('section', 'selling_variable', 'concept', 'Costes variables de venta',
      'account', '62', 'amount', sv_a, 'kind', 'actual', 'source', 'journal'));
  end if;
  if sv_e <> 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('section', 'selling_variable', 'concept', 'Costes variables de venta',
      'account', '62', 'amount', sv_e, 'kind', 'estimated', 'source', 'pace'));
  end if;

  -- Los fijos del mes (§2.3): nómina en borrador, amortización y contratos; devengado = × días transcurridos / días
  v_payroll := erp.payroll_preview(p_company, v_start);
  with f as (
    select 'Nómina del mes (borrador)' as concept, '64' as account, 'payroll' as source, (v_payroll->>'employer_cost')::numeric as amount, 1 as o
    union all
    select 'Amortización · ' || d.name, d.account, 'assets', d.amount, 2 from erp.forecast_depreciation(p_company, v_start) d
    union all
    select c.concept, c.account, 'contracts', c.amount, 3 from erp.fixed_contracts c
    where c.company_id = p_company and c.start_date <= v_end and (c.end_date is null or c.end_date >= v_start)),
  -- lo devengado es el total de los fijos × días transcurridos / días del mes; cada línea, lo suyo redondeado, y la
  -- primera (la nómina) absorbe el céntimo del redondeo
  f1 as (select f.*, row_number() over (order by f.o, f.account, f.concept) as rn, round(f.amount * v_elapsed / v_days, 2) as acc0
         from f where f.amount <> 0),
  g as (select f1.*, f1.acc0 + case when f1.rn = 1
                       then round(sum(f1.amount) over () * v_elapsed / v_days, 2) - sum(f1.acc0) over () else 0 end as accrued
        from f1)
  select v_lines || coalesce(jsonb_agg(z.l order by z.k, z.rn), '[]')
  into v_lines
  from (select g.rn, 1 as k, jsonb_build_object('section', 'fixed', 'concept', g.concept, 'account', g.account, 'amount', g.accrued,
               'kind', 'actual', 'source', g.source, 'month_amount', g.amount) as l from g where g.accrued <> 0
        union all
        select g.rn, 2, jsonb_build_object('section', 'fixed', 'concept', g.concept, 'account', g.account, 'amount', g.amount - g.accrued,
               'kind', 'committed', 'source', g.source, 'month_amount', g.amount) from g where g.amount - g.accrued <> 0) z;

  -- Finiquitos y otras salidas decididas del mes (§2.3): lo que añade el finiquito a un mes normal (vacaciones no
  -- disfrutadas, su Seguridad Social e indemnización). Real si su fecha ya pasó; si no, comprometido.
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'extraordinary', 'concept', z.concept || ' · ' || z.name,
           'account', z.account, 'amount', z.amount, 'kind', case when z.d <= p_cutoff then 'actual' else 'committed' end,
           'source', 'termination', 'employee', z.name, 'date', z.d) order by z.d, z.name, z.o), '[]')
  into v_lines
  from (select t.termination_date as d, t.detail->>'name' as name, k.o, k.concept, k.account,
               coalesce((select sum((l->>'amount')::numeric) from jsonb_array_elements(t.detail->'lines') l
                         where (k.o = 1 and l->>'concept' = 'holidays')
                            or (k.o = 2 and l->>'section' = 'employer' and l->>'concept' like 'comp\_%')
                            or (k.o = 3 and l->>'section' = 'indemnity')), 0) as amount
        from erp.terminations t
        cross join (values (1, 'Vacaciones no disfrutadas', '640'), (2, 'Seguridad Social de las vacaciones', '642'),
                           (3, 'Indemnización', '641')) k(o, concept, account)
        where t.company_id = p_company and t.status = 'posted' and t.termination_date between v_start and v_end) z
  where z.amount <> 0;

  select coalesce(sum((l->>'amount')::numeric) filter (where l->>'section' = 'fixed' and l->>'kind' = 'actual'), 0),
         coalesce(sum((l->>'amount')::numeric) filter (where l->>'section' = 'fixed' and l->>'kind' = 'committed'), 0),
         coalesce(sum((l->>'amount')::numeric) filter (where l->>'section' = 'extraordinary' and l->>'kind' = 'actual'), 0),
         coalesce(sum((l->>'amount')::numeric) filter (where l->>'section' = 'extraordinary' and l->>'kind' = 'committed'), 0)
  into f_a, f_c, x_a, x_c from jsonb_array_elements(v_lines) l;

  v_margin := (s_a + s_c + s_e) - (v_a + v_c + v_e) - (sv_a + sv_e);
  v_fixed := f_a + f_c; v_extra := x_a + x_c;
  v_result := v_margin - v_fixed - v_extra;

  -- Frente al presupuesto del mes (§2.6): margen (precio, volumen, mezcla y costes de venta), fijos y extraordinarios
  select * into b from erp.budgets where company_id = p_company and year = v_year;
  if found then
    bp := erp.budget_pyg(b.id, v_month);
    v_bmargin := (bp->>'margin')::numeric; v_bboxes := (bp->>'boxes')::numeric;
    select coalesce(sum(round(((x->>'actual_sales')::numeric + (x->>'committed_sales')::numeric + (x->>'estimated_sales')::numeric)
                              - (x->>'total_boxes')::numeric * coalesce(bl.price, 0), 2)) filter (where bl.price is not null), 0)
    into v_price
    from jsonb_array_elements(v_products) x
    left join lateral (select l.price from erp.budget_sales_lines(b.id) l where l.month = v_month and l.code = x->>'product') bl on true;
    v_sell := -(sv_a + sv_e);
    v_volume := case when v_bboxes > 0 then round((v_boxes - v_bboxes) * v_bmargin / v_bboxes, 2) else 0 end;
    v_mix := (v_margin - v_bmargin) - v_price - v_volume - v_sell;
  end if;

  return jsonb_build_object(
    'company_id', p_company, 'year', v_year, 'month', v_month, 'cutoff_date', p_cutoff,
    'days', jsonb_build_object('elapsed', v_elapsed, 'left', v_left, 'total', v_days),
    'products', v_products, 'lines', v_lines,
    'payroll', v_payroll,
    'rows', jsonb_build_object(
      'sales', jsonb_build_object('actual', s_a, 'committed', s_c, 'estimated', s_e, 'total', s_a + s_c + s_e, 'budget', bp->'sales'),
      'variable', jsonb_build_object('actual', v_a, 'committed', v_c, 'estimated', v_e, 'total', v_a + v_c + v_e, 'budget', bp->'variable'),
      'selling_variable', jsonb_build_object('actual', sv_a, 'committed', 0, 'estimated', sv_e, 'total', sv_a + sv_e, 'budget', case when bp is not null then 0 end),
      'margin', jsonb_build_object('actual', s_a - v_a - sv_a, 'committed', s_c - v_c, 'estimated', s_e - v_e - sv_e, 'total', v_margin, 'budget', bp->'margin'),
      'fixed', jsonb_build_object('actual', f_a, 'committed', f_c, 'estimated', 0, 'total', v_fixed, 'budget', bp->'fixed'),
      'extraordinary', jsonb_build_object('actual', x_a, 'committed', x_c, 'estimated', 0, 'total', v_extra, 'budget', case when bp is not null then 0 end),
      'result', jsonb_build_object('actual', s_a - v_a - sv_a - f_a - x_a, 'committed', s_c - v_c - f_c - x_c, 'estimated', s_e - v_e - sv_e,
                                   'total', v_result, 'budget', bp->'result')),
    'boxes', jsonb_build_object('total', v_boxes, 'budget', bp->'boxes'),
    'estimated_share', case when (s_a + s_c + s_e) <> 0 then round(s_e / (s_a + s_c + s_e) * 100, 1) else 0 end,
    'has_budget', bp is not null,
    'budget_info', case when bp is not null then jsonb_build_object('id', b.id, 'year', b.year, 'status', b.status) end,
    'vs_budget', case when bp is not null then jsonb_build_object(
      'margin', v_margin - v_bmargin, 'price', v_price, 'volume', v_volume, 'mix', v_mix, 'selling', v_sell,
      'fixed', (bp->>'fixed')::numeric - v_fixed, 'extraordinary', -v_extra,
      'total', v_result - (bp->>'result')::numeric) end);
end $function$
;
