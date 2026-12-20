-- =====================================================================
-- erp.budget_cash_build · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget 0125_management_forecast   →   la vigente es la de 0125_management_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash_build(p_budget uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budgets; n int;
begin
  select * into b from erp.budgets where id = p_budget;
  if not found then return 0; end if;
  delete from erp.budget_cash_lines where budget_id = b.id;
  if b.status <> 'approved' then return 0; end if;

  -- Ventas, compras, suministros, gestoría y seguro: el importe sin impuestos y su IGIC, en la misma fecha
  insert into erp.budget_cash_lines (budget_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  with r as (select * from erp.budget_cash_rules_of(b.company_id)),
  base as (
    select l.month, 'sales'::text as concept, null::text as account, sum(l.sales) as amount
    from erp.budget_sales_lines(b.id) l group by l.month
    union all
    select s.month, x.concept, null, round(sum(s.boxes * v.amount), 2)
    from erp.budget_sales s
    join erp.cost_variable_lines(b.company_id, b.year) v on v.product_id = s.product_id
    cross join lateral (select case when v.kind = 'material' then coalesce(
        (select r.concept from r where r.concept in ('purchases_fresh', 'purchases_food', 'purchases_packaging') and v.concept = any (r.materials)
         order by r.sort limit 1), 'purchases_other') else 'utilities' end as concept) x
    where s.budget_id = b.id
    group by s.month, x.concept
    union all
    select f.month, case when f.account like '625%' then 'insurance' else 'services' end, f.account, sum(f.amount)
    from erp.budget_fixed f
    where f.budget_id = b.id and f.account not like '64%' and f.account not like '68%'
    group by 1, 2, 3),
  dated as (
    select base.month, base.concept, coalesce(base.account, r.account) as account, base.amount, r.rate, r.kind, r.party,
           erp.budget_cash_date(b.year, base.month, r.pay_rule, r.days, r.pay_day) as cash_date
    from base join r on r.concept = base.concept)
  select b.id, b.company_id, d.month, d.concept, d.account, d.amount, d.cash_date, d.kind, d.party
  from dated d where d.amount <> 0
  union all
  select b.id, b.company_id, d.month, d.concept, case when d.concept = 'sales' then '477' else '472' end,
         round(d.amount * d.rate / 100, 2), d.cash_date, d.kind, d.party
  from dated d where d.amount <> 0 and d.rate > 0 and round(d.amount * d.rate / 100, 2) <> 0;

  -- La nómina: la 64 presupuestada = 640 (bruto) + 642 (Seguridad Social de la empresa); del bruto salen la Seguridad
  -- Social del trabajador y el IRPF; el resto es el neto. Cada parte con su fecha.
  insert into erp.budget_cash_lines (budget_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  with r as (select * from erp.budget_cash_rules_of(b.company_id)),
  pay as (select f.month, sum(f.amount) as total from erp.budget_fixed f where f.budget_id = b.id and f.account like '64%' group by f.month),
  g as (select p.month, p.total, round(p.total / (1 + (select rate from r where concept = 'ss_employer') / 100), 2) as gross from pay p),
  parts as (select g.month, g.total - g.gross as employer, g.gross,
                   round(g.gross * (select rate from r where concept = 'ss_worker') / 100, 2) as worker,
                   round(g.gross * (select rate from r where concept = 'irpf') / 100, 2) as irpf
            from g),
  x as (select p.month, v.concept, v.amount from parts p
        cross join lateral (values ('payroll_net', p.gross - p.worker - p.irpf), ('ss_employer', p.employer),
                                   ('ss_worker', p.worker), ('irpf', p.irpf)) v(concept, amount))
  select b.id, b.company_id, x.month, x.concept, r.account, x.amount,
         erp.budget_cash_date(b.year, x.month, r.pay_rule, r.days, r.pay_day), r.kind, r.party
  from x join r on r.concept = x.concept where x.amount <> 0;

  -- El IGIC del mes (repercutido − soportado), que se paga con la liquidación del trimestre
  insert into erp.budget_cash_lines (budget_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, l.accrual_month, 'igic', r.account,
         sum(case when l.account = '477' then l.amount else -l.amount end),
         erp.budget_cash_date(b.year, l.accrual_month, r.pay_rule, r.days, r.pay_day), r.kind, r.party
  from erp.budget_cash_lines l
  join erp.budget_cash_rules_of(b.company_id) r on r.concept = 'igic'
  where l.budget_id = b.id and l.account in ('477', '472')
  group by l.accrual_month, r.account, r.pay_rule, r.days, r.pay_day, r.kind, r.party
  having sum(case when l.account = '477' then l.amount else -l.amount end) <> 0;

  select count(*) into n from erp.budget_cash_lines where budget_id = b.id;
  return n;
end $function$
;
