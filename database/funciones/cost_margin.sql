-- =====================================================================
-- erp.cost_margin · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0114_contribution_margin 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_margin(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  m erp.cost_months; c jsonb; v_from date; v_to date;
  v_products jsonb; v_fixed_centers jsonb; v_lines jsonb;
  v_sales numeric; v_cv_sold numeric; v_boxes numeric; v_sell_var numeric; v_margin numeric;
  v_fixed_factory numeric; v_fixed_admin numeric; v_fixed numeric;
  v_mat_real numeric; v_mat_std numeric; v_conv_var_real numeric; v_conv_var_std numeric; v_var_mat numeric; v_var_conv numeric;
  v_result numeric; v_be numeric; v_be_euros numeric; v_be_products jsonb; v_safety numeric; v_avg numeric; v_ratio numeric;
  v_inv numeric; v_wh_var numeric; v_wip_var numeric; v_cv_produced numeric; v_prior numeric; v_acc numeric;
  v_ledger numeric; v_ledger_full numeric; v_has_std boolean;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  v_from := make_date(m.year, m.month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  c := erp.cost_month_calc(p_month);
  v_has_std := exists (select 1 from erp.cost_standards s where s.company_id = m.company_id and s.year = m.year);

  -- Por producto: precio, coste variable estándar (con su desglose), margen por caja y ratio, cajas vendidas y margen total
  select jsonb_agg(jsonb_build_object('product', z.code, 'name', z.name, 'name_en', z.name_en, 'price', z.price,
           'variable_cost', z.vc, 'margin', z.price - z.vc,
           'ratio', case when z.price > 0 then round((z.price - z.vc) / z.price * 100, 2) end,
           'sold', z.sold, 'produced', z.produced, 'sales', round(z.price * z.sold, 2),
           'variable_sold', round(z.vc * z.sold, 2), 'margin_total', round(z.price * z.sold, 2) - round(z.vc * z.sold, 2),
           'opening_boxes', z.ob, 'closing_boxes', z.cb,
           'lines', (select jsonb_agg(jsonb_build_object('center', cc.code, 'kind', l.kind, 'concept', l.concept, 'unit', l.unit,
                              'norm', l.norm, 'price', l.price, 'amount', l.amount) order by cc.sort, cc.code, l.kind, l.sort)
                     from erp.cost_variable_lines(m.company_id, m.year) l join erp.cost_centers cc on cc.id = l.center_id
                     where l.product_id = z.id and l.amount <> 0))
           order by z.sort, z.code)
  into v_products
  from (
    select p.id, p.code, p.name, p.name_en, p.sort, coalesce(p.sale_price, 0) as price,
           coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(m.company_id, m.year) l where l.product_id = p.id), 0) as vc,
           coalesce((select s.boxes from erp.cost_sales s where s.month_id = m.id and s.product_id = p.id), 0) as sold,
           coalesce((select (x->>'boxes')::numeric from jsonb_array_elements(c->'products') x where x->>'product' = p.code), 0) as produced,
           coalesce((select (w->>'opening_boxes')::numeric from jsonb_array_elements(c->'warehouse') w where w->>'product' = p.code), 0) as ob,
           coalesce((select (w->>'closing_boxes')::numeric from jsonb_array_elements(c->'warehouse') w where w->>'product' = p.code), 0) as cb
    from erp.cost_products p
    where p.company_id = m.company_id
      and (exists (select 1 from erp.cost_standards s where s.product_id = p.id and s.year = m.year)
           or exists (select 1 from erp.cost_sales s where s.month_id = m.id and s.product_id = p.id))) z;

  select coalesce(sum((x->>'sales')::numeric), 0), coalesce(sum((x->>'variable_sold')::numeric), 0), coalesce(sum((x->>'sold')::numeric), 0)
  into v_sales, v_cv_sold, v_boxes from jsonb_array_elements(coalesce(v_products, '[]')) x;

  -- Los costes del mes según su comportamiento: fijos de fábrica (por centro), de administración y venta (fijos y
  -- variables) y los variables reales de fábrica (para las desviaciones)
  select jsonb_agg(jsonb_build_object('center', z.code, 'name', z.name, 'name_en', z.name_en, 'kind', z.kind,
           'fixed', z.fx, 'variable', z.vr) order by z.sort, z.code)
  into v_fixed_centers
  from (select cc.code, cc.name, cc.name_en, cc.kind, cc.sort,
               coalesce(sum(i.amount) filter (where i.concept <> 'material' and coalesce(i.behavior, 'fixed') = 'fixed'), 0) as fx,
               coalesce(sum(i.amount) filter (where i.concept <> 'material' and i.behavior = 'variable'), 0) as vr
        from erp.cost_centers cc join erp.cost_month_inputs(m.id) i on i.center_id = cc.id and i.month_id = m.id
        where cc.kind in ('production', 'finished', 'outside')
        group by cc.code, cc.name, cc.name_en, cc.kind, cc.sort) z;
  select coalesce(sum((x->>'fixed')::numeric) filter (where x->>'kind' <> 'outside'), 0),
         coalesce(sum((x->>'fixed')::numeric) filter (where x->>'kind' = 'outside'), 0),
         coalesce(sum((x->>'variable')::numeric) filter (where x->>'kind' = 'outside'), 0),
         coalesce(sum((x->>'variable')::numeric) filter (where x->>'kind' <> 'outside'), 0)
  into v_fixed_factory, v_fixed_admin, v_sell_var, v_conv_var_real from jsonb_array_elements(coalesce(v_fixed_centers, '[]')) x;
  v_fixed := v_fixed_factory + v_fixed_admin;

  -- Las desviaciones de los costes variables (el estándar, sobre el trabajo hecho en el mes, como en la capa 3):
  --   materiales: real − norma × trabajo del mes × precio estándar (precio + cantidad de la capa 3);
  --   conversión variable: real − coste variable por unidad × actividad real.
  -- Los fijos no tienen desviación aquí: van enteros, con su subactividad dentro.
  select coalesce(sum(i.amount), 0) into v_mat_real from erp.cost_month_inputs(m.id) i where i.month_id = m.id and i.concept = 'material';
  select coalesce(sum((l->>'standard')::numeric), 0) into v_mat_std
  from jsonb_array_elements(coalesce(c#>'{variances,lines}', '[]')) l where l->>'type' = 'price';
  select coalesce(sum(a.eu_conv * coalesce(r.variable_rate, 0)), 0) into v_conv_var_std
  from erp.cost_activity(p_month) a left join erp.cost_standard_rates r on r.company_id = m.company_id and r.year = m.year and r.center_id = a.center_id;
  v_conv_var_std := round(v_conv_var_std, 2);
  v_var_mat := v_mat_real - v_mat_std;
  v_var_conv := v_conv_var_real - v_conv_var_std;

  -- La cuenta de resultados de gestión
  v_margin := v_sales - v_cv_sold - v_sell_var;
  v_result := v_margin - v_var_mat - v_var_conv - v_fixed;

  -- El punto muerto con la mezcla del mes (en cajas, hacia arriba; en euros; por producto) y el margen de seguridad
  if v_margin > 0 and v_boxes > 0 then
    v_avg := v_margin / v_boxes;
    v_ratio := v_margin / nullif(v_sales, 0);
    v_be := v_fixed * v_boxes / v_margin;
    v_be_euros := round(v_fixed * v_sales / v_margin, 2);
    v_safety := round((v_boxes - v_be) / v_boxes * 100, 2);
    select jsonb_agg(jsonb_build_object('product', x->>'product', 'mix', round((x->>'sold')::numeric / v_boxes * 100, 2),
             'boxes', round(v_be * (x->>'sold')::numeric / v_boxes, 2)) order by t.o)
    into v_be_products from jsonb_array_elements(v_products) with ordinality t(x, o) where (x->>'sold')::numeric > 0;
  end if;

  -- La conciliación con la PyG contable. El almacén (cajas y producción en curso) cambia a coste completo; la parte
  -- de coste variable estándar ya está en la cuenta de gestión (por las cajas que salen o entran y por lo que traía
  -- o deja la producción en curso); el resto son fijos y diferencias de otros meses.
  v_inv := coalesce((select sum((w->>'opening_value')::numeric - (w->>'closing_value')::numeric) from jsonb_array_elements(c->'warehouse') w), 0)
         + coalesce((c#>>'{totals,wip_opening}')::numeric, 0) - coalesce((c#>>'{totals,wip_closing}')::numeric, 0);
  select coalesce(sum(round((x->>'variable_cost')::numeric * ((x->>'opening_boxes')::numeric - (x->>'closing_boxes')::numeric), 2)), 0),
         coalesce(sum(round((x->>'variable_cost')::numeric * (x->>'produced')::numeric, 2)), 0)
  into v_wh_var, v_cv_produced from jsonb_array_elements(coalesce(v_products, '[]')) x;
  v_wip_var := v_cv_produced - (v_mat_std + v_conv_var_std);   -- lo producido a estándar − el trabajo del mes a estándar
  v_prior := v_inv - v_wh_var - v_wip_var;
  v_acc := v_result - v_prior;
  -- La PyG del libro: grupos 6 y 7 del mes sin la variación de existencias (71), que se cuenta con el almacén
  select coalesce(sum(l.credit - l.debit) filter (where g.account_no not like '71%'), 0), coalesce(sum(l.credit - l.debit), 0)
  into v_ledger, v_ledger_full
  from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where e.company_id = m.company_id and e.status = 'posted' and e.entry_type = 'normal'
    and e.posting_date between v_from and v_to and (g.account_no like '6%' or g.account_no like '7%');

  return jsonb_build_object(
    'month', c->'month', 'has_standard', v_has_std,
    'products', coalesce(v_products, '[]'),
    'centers', coalesce(v_fixed_centers, '[]'),
    'totals', jsonb_build_object('sales', v_sales, 'variable_sold', v_cv_sold, 'selling_variable', v_sell_var,
               'margin', v_margin, 'boxes', v_boxes, 'ratio', round(v_ratio * 100, 2), 'average_margin', round(v_avg, 4),
               'fixed_factory', v_fixed_factory, 'fixed_admin', v_fixed_admin, 'fixed', v_fixed,
               'subactivity', coalesce((c#>>'{totals,subactivity}')::numeric, 0)),
    'break_even', case when v_be is null then null else jsonb_build_object(
               'exact', round(v_be, 2), 'boxes', ceil(v_be), 'euros', v_be_euros, 'products', coalesce(v_be_products, '[]'),
               'safety_pct', v_safety, 'safety_boxes', round(v_boxes - v_be, 2)) end,
    'management', jsonb_build_object('sales', v_sales, 'variable_sold', v_cv_sold, 'selling_variable', v_sell_var,
               'margin', v_margin, 'variances', v_var_mat + v_var_conv, 'variance_materials', v_var_mat,
               'variance_conversion', v_var_conv, 'fixed', v_fixed, 'result', v_result),
    'reconciliation', jsonb_build_object('management', v_result, 'inventory_change', v_inv,
               'warehouse_variable', v_wh_var, 'wip_variable', v_wip_var, 'fixed_prior', v_prior,
               'difference', -v_prior, 'accounting', v_acc,
               'ledger_before_inventory', v_ledger, 'ledger', v_ledger - v_inv, 'posted', v_ledger_full,
               'closed', m.status = 'closed', 'check', v_acc - (v_ledger - v_inv),
               'standard_work', v_mat_std + v_conv_var_std, 'standard_produced', v_cv_produced),
    'previous_closed', c#>'{month,previous_closed}');
end $function$
;
