-- =====================================================================
-- erp.return_figures · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.return_figures(p_company uuid, p_year integer, p_month integer)
 RETURNS TABLE(family_id uuid, code text, name text, name_en text, sort integer, policy_id uuid, return_rate numeric, cost_pct numeric, resale_pct numeric, sales numeric, expected numeric, opening numeric, actual numeric, adjustment numeric, posted numeric, right_target numeric, right_opening numeric, right_used numeric, right_adjustment numeric, right_posted numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with d as (select make_date(p_year, p_month, 1) as d1, (make_date(p_year, p_month, 1) + interval '1 month')::date - 1 as d2),
  fy as (select f.id from erp.fiscal_years f, d where f.company_id = p_company and d.d2 between f.starting_date and f.ending_date),
  b as (
    select f.id, f.code, f.name, f.name_en, f.sort, r.id as pid, r.return_rate, r.cost_pct, r.resale_pct,
      (select coalesce(sum(l.base), 0) from erp.daily_sales_lines l join erp.daily_sales s on s.id = l.daily_sales_id
       where l.family_id = f.id and s.sale_date between d.d1 and d.d2) as sales,
      (select coalesce(sum(s.base), 0) from erp.sales_returns s where s.family_id = f.id and s.return_date between d.d1 and d.d2) as actual,
      (select coalesce(sum(s.goods_cost), 0) from erp.sales_returns s where s.family_id = f.id and s.return_date between d.d1 and d.d2) as used,
      -erp.account_balance_in_year(r.liability_account_id, fy.id, d.d2) as bal,
      erp.account_balance_in_year(r.right_account_id, fy.id, d.d2) as rbal,
      coalesce(m.adjustment, 0) as posted, coalesce(m.right_adjustment, 0) as rposted
    from erp.goods_families f cross join d cross join fy
    cross join lateral erp.return_policy_at(f.id, d.d2) r
    left join erp.return_months m on m.family_id = f.id and m.year = p_year and m.month = p_month
    where f.company_id = p_company and r.id is not null),
  e as (select b.*, round(b.sales * b.return_rate / 100, 2) as expected, b.bal + b.actual - b.posted as opening, b.rbal + b.used - b.rposted as ropening from b),
  g as (select e.*, erp.return_goods_cost(e.expected, e.cost_pct, e.resale_pct) as rtarget from e)
  select g.id, g.code, g.name, g.name_en, g.sort, g.pid, g.return_rate, g.cost_pct, g.resale_pct, g.sales, g.expected, g.opening, g.actual,
         erp.return_adjustment(g.expected, g.opening, g.actual), g.posted, g.rtarget, g.ropening, g.used,
         erp.return_adjustment(g.rtarget, g.ropening, g.used), g.rposted
  from g;
$function$
;
