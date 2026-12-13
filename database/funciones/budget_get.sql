-- =====================================================================
-- erp.budget_get · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget   →   la vigente es la de 0115_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_get(p_company uuid, p_year integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare b erp.budgets; v_years jsonb; v_products jsonb; v_sales jsonb; v_fixed jsonb; v_pyg jsonb; v_cost_year int;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select jsonb_agg(jsonb_build_object('id', x.id, 'year', x.year, 'status', x.status) order by x.year) into v_years
  from erp.budgets x where x.company_id = p_company;
  select * into b from erp.budgets x where x.company_id = p_company and (p_year is null or x.year = p_year)
  order by x.year desc limit 1;
  select max(m.year) into v_cost_year from erp.cost_months m where m.company_id = p_company;
  if b.id is null then
    return jsonb_build_object('company_id', p_company, 'years', coalesce(v_years, '[]'), 'budget', null,
      'suggested_year', coalesce(p_year, v_cost_year, extract(year from current_date)::int));
  end if;
  select jsonb_agg(jsonb_build_object('product', p.code, 'name', p.name, 'name_en', p.name_en, 'sale_price', p.sale_price,
           'variable_cost', coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(p_company, b.year) l where l.product_id = p.id), 0))
           order by p.sort, p.code)
  into v_products from erp.cost_products p where p.company_id = p_company;
  select jsonb_agg(jsonb_build_object('month', s.month, 'product', p.code, 'boxes', s.boxes, 'price', s.price) order by s.month, p.sort, p.code)
  into v_sales from erp.budget_sales s join erp.cost_products p on p.id = s.product_id where s.budget_id = b.id;
  select jsonb_agg(jsonb_build_object('month', f.month, 'scope', f.scope, 'account', f.account, 'amount', f.amount,
           'label', erp.expense_label(p_company, f.scope, f.account), 'label_en', erp.expense_label(p_company, f.scope, f.account, true))
           order by f.month, f.scope desc, f.account)
  into v_fixed from erp.budget_fixed f where f.budget_id = b.id;
  select jsonb_agg(erp.budget_pyg(b.id, g.m) order by g.m) into v_pyg from generate_series(1, 12) g(m);
  return jsonb_build_object('company_id', p_company, 'years', coalesce(v_years, '[]'),
    'budget', jsonb_build_object('id', b.id, 'year', b.year, 'status', b.status, 'approved_at', b.approved_at),
    'products', coalesce(v_products, '[]'), 'sales', coalesce(v_sales, '[]'), 'fixed', coalesce(v_fixed, '[]'),
    'months', coalesce(v_pyg, '[]'), 'year_total', erp.budget_pyg(b.id, null));
end $function$
;
