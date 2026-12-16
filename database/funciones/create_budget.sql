-- =====================================================================
-- erp.create_budget · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.create_budget(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_id uuid; v_last uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null then raise exception 'Choose the year'; end if;
  if exists (select 1 from erp.budgets where company_id = v_company and year = v_year) then
    raise exception 'The % budget already exists', v_year;
  end if;
  insert into erp.budgets (company_id, year) values (v_company, v_year) returning id into v_id;
  insert into erp.budget_sales (budget_id, company_id, month, product_id, boxes, price)
  select v_id, v_company, g.m, p.id, 0, coalesce(p.sale_price, 0)
  from erp.cost_products p, generate_series(1, 12) g(m)
  where p.company_id = v_company;
  select m.id into v_last from erp.cost_months m where m.company_id = v_company order by m.year desc, m.month desc limit 1;
  insert into erp.budget_fixed (budget_id, company_id, month, scope, account, amount)
  select v_id, v_company, g.m, x.scope, x.account, x.amount
  from (select erp.expense_scope(c.kind) as scope, btrim(i.account) as account, sum(i.amount) as amount
        from erp.cost_month_inputs(v_last) i join erp.cost_centers c on c.id = i.center_id
        where i.month_id = v_last and i.concept <> 'material' and coalesce(i.behavior, 'fixed') = 'fixed'
          and c.kind in ('production', 'finished', 'outside')
        group by 1, 2) x, generate_series(1, 12) g(m);
  return v_id;
end $function$
;
