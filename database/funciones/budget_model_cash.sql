-- =====================================================================
-- erp.budget_model_cash · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_model_cash(p_model uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with b as (select * from erp.budget_models where id = p_model),
  o as (select coalesce(sum(x.amount), 0) as cash from b, erp.budget_opening(b.company_id, b.year) x where x.item = 'cash'),
  f as (select extract(month from c.cash_date)::int as m, case when erp.budget_cash_row(c.concept) in ('corporate_tax', 'retentions', 'refunds', 'outlays') then c.concept
                 else erp.budget_cash_row(c.concept) end as row, c.kind, c.concept, c.accrual_month, c.amount
        from erp.budget_cash_lines c, b where c.model_id = b.id and c.cash_date between make_date(b.year, 1, 1) and make_date(b.year, 12, 31)),
  t as (select g.m, coalesce(sum(f.amount) filter (where f.kind = 'collection'), 0) as cin, coalesce(sum(f.amount) filter (where f.kind = 'payment'), 0) as cout
        from generate_series(1, 12) g(m) left join f on f.m = g.m group by g.m),
  r as (select t.*, (select cash from o) + sum(t.cin - t.cout) over (order by t.m) as final from t),
  low as (select m, final from r order by final, m limit 1)
  select jsonb_build_object('opening', (select cash from o),
    'months', jsonb_agg(jsonb_build_object('year', (select year from b), 'month', r.m, 'opening', r.final - r.cin + r.cout, 'collections', r.cin, 'payments', r.cout,
      'balance', r.cin - r.cout, 'final', r.final, 'cash', greatest(r.final, 0), 'financing_need', greatest(-r.final, 0), 'lowest', r.m = (select m from low),
      'in', coalesce((select jsonb_object_agg(x.row, x.v) from (select f.row, sum(f.amount) as v from f where f.m = r.m and f.kind = 'collection' group by f.row) x), '{}'),
      'out', coalesce((select jsonb_object_agg(x.row, x.v) from (select f.row, sum(f.amount) as v from f where f.m = r.m and f.kind = 'payment' group by f.row) x), '{}'),
      'taxes', coalesce((select jsonb_agg(jsonb_build_object('kind', x.concept, 'quarter', x.q, 'amount', x.v) order by x.concept)
                         from (select f.concept, case when min(f.accrual_month) = 0 then 4 else (min(f.accrual_month) - 1) / 3 + 1 end as q, sum(f.amount) as v from f
                               where f.m = r.m and f.concept in ('igic', 'irpf') group by f.concept) x), '[]')) order by r.m),
    'lowest', (select jsonb_build_object('month', m, 'amount', final) from low),
    'first_need', (select min(m) from r where final < 0), 'max_need', greatest(-(select final from low), 0),
    'final', (select final from r where m = 12)) from r;
$function$
;
