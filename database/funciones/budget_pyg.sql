-- =====================================================================
-- erp.budget_pyg · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget   →   la vigente es la de 0115_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_pyg(p_budget uuid, p_month integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare b erp.budgets; v_products jsonb; v_fixed jsonb; v_sales numeric; v_var numeric; v_margin numeric; v_boxes numeric; v_fx numeric;
begin
  select * into b from erp.budgets where id = p_budget;
  if not found or not erp.can_read(b.company_id) then raise exception 'Budget not found (or no permission)'; end if;
  if p_month is not null and p_month not between 1 and 12 then raise exception 'A budget month goes from 1 to 12 (not %)', p_month; end if;
  select jsonb_agg(jsonb_build_object('product', z.code, 'name', z.name, 'name_en', z.name_en, 'boxes', z.boxes,
           'price', case when p_month is not null then z.price end, 'variable_cost', z.vc,
           'margin_box', case when p_month is not null then z.price - z.vc end,
           'sales', z.sales, 'variable', z.variable, 'margin', z.margin) order by z.sort, z.code),
         coalesce(sum(z.sales), 0), coalesce(sum(z.variable), 0), coalesce(sum(z.margin), 0), coalesce(sum(z.boxes), 0)
  into v_products, v_sales, v_var, v_margin, v_boxes
  from (select l.code, p.name, p.name_en, l.sort, sum(l.boxes) as boxes, max(l.price) as price, max(l.variable_cost) as vc,
               sum(l.sales) as sales, sum(l.variable) as variable, sum(l.margin) as margin
        from erp.budget_sales_lines(p_budget) l join erp.cost_products p on p.id = l.product_id
        where p_month is null or l.month = p_month
        group by l.code, p.name, p.name_en, l.sort) z;
  select jsonb_agg(jsonb_build_object('scope', z.scope, 'account', z.account, 'amount', z.amount) order by z.scope desc, z.account),
         coalesce(sum(z.amount), 0)
  into v_fixed, v_fx
  from (select f.scope, f.account, sum(f.amount) as amount from erp.budget_fixed f
        where f.budget_id = p_budget and (p_month is null or f.month = p_month) group by f.scope, f.account) z;
  return jsonb_build_object('budget_id', b.id, 'year', b.year, 'month', p_month, 'status', b.status,
    'products', coalesce(v_products, '[]'), 'fixed_lines', coalesce(v_fixed, '[]'),
    'boxes', v_boxes, 'sales', v_sales, 'variable', v_var, 'margin', v_margin,
    'fixed', v_fx, 'result', v_margin - v_fx);
end $function$
;
