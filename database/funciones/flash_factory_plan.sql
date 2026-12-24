-- =====================================================================
-- erp.flash_factory_plan · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_factory_plan(p_company uuid, p_year integer, p_month integer)
 RETURNS TABLE(kind text, product_id uuid, concept text, concept_en text, unit text, qty numeric, price numeric, sort integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  if exists (select 1 from erp.operating_plan_lines o where o.company_id = p_company and o.year = p_year and o.month = p_month) then
    return query select o.kind, o.product_id, o.concept, o.concept_en, o.unit, o.qty, o.price, o.sort from erp.operating_plan_lines o
      where o.company_id = p_company and o.year = p_year and o.month = p_month;
    return;
  end if;
  return query
  select 'product', s.product_id, p.name, p.name_en, 'box', s.boxes, s.price, p.sort
  from erp.budgets b join erp.budget_sales s on s.budget_id = b.id join erp.cost_products p on p.id = s.product_id
  where b.company_id = p_company and b.year = p_year and s.month = p_month and s.boxes > 0
  union all
  select 'material', c.product_id, c.concept, null, min(c.unit), sum(c.norm), round(sum(c.norm * c.std_price) / nullif(sum(c.norm), 0), 4), 100 + min(c.sort)
  from erp.cost_standards c where c.company_id = p_company and c.year = p_year and c.kind = 'material' and c.norm > 0
    and exists (select 1 from erp.budgets b where b.company_id = p_company and b.year = p_year) group by c.product_id, c.concept
  union all
  select 'variable', c.product_id, 'Costes variables de fábrica', 'Variable factory costs', 'eur', 1, round(sum(c.norm * r.variable_rate), 4), 200
  from erp.cost_standards c join erp.cost_standard_rates r on r.company_id = c.company_id and r.year = c.year and r.center_id = c.center_id
  where c.company_id = p_company and c.year = p_year and c.kind = 'conversion' and exists (select 1 from erp.budgets b where b.company_id = p_company and b.year = p_year) group by c.product_id
  union all
  select 'fixed', null, coalesce((select a.name from erp.gl_accounts a where a.company_id = p_company and a.account_no = f.account limit 1), f.account), null, 'eur', 1, sum(f.amount), 300
  from erp.budgets b join erp.budget_fixed f on f.budget_id = b.id where b.company_id = p_company and b.year = p_year and f.month = p_month and f.amount > 0 group by f.account;
end $function$
;
