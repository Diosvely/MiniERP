-- =====================================================================
-- erp.budget_cash · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash(p_budget uuid, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budgets; v_from date; v_to date; v_open numeric; v_months jsonb; v_rules jsonb; v_materials jsonb; v_dep jsonb;
  v_c numeric; v_p numeric;
begin
  select * into b from erp.budgets where id = p_budget;
  if not found or not erp.can_read(b.company_id) then raise exception 'Budget not found (or no permission)'; end if;
  v_from := coalesce(p_from, b.cash_opening_date, make_date(b.year, 1, 1));
  v_to := coalesce(p_to, (date_trunc('month', v_from) + interval '3 month' - interval '1 day')::date);
  if v_to < v_from then raise exception 'The end date is before the start date'; end if;
  if v_to > v_from + interval '24 month' then raise exception 'Choose at most 24 months'; end if;
  if b.cash_opening_date is not null and v_from < b.cash_opening_date then
    raise exception 'The cash budget starts on % (the starting cash): choose a later date', to_char(b.cash_opening_date, 'DD-MM-YYYY');
  end if;
  v_open := case when b.cash_opening_date is null then 0
                 else erp.budget_cash_at(b.id, v_from - 1) end;

  with mm as (select g::date as m0, least((g + interval '1 month' - interval '1 day')::date, v_to) as m1,
                     greatest(g::date, v_from) as d0
              from generate_series(date_trunc('month', v_from), date_trunc('month', v_to), interval '1 month') g),
  flows as (select mm.m0, erp.budget_cash_row(l.concept) as row, l.kind, sum(l.amount) as amount
            from mm join erp.budget_cash_lines l on l.budget_id = b.id and l.cash_date between mm.d0 and mm.m1
            group by mm.m0, 2, l.kind),
  taxes as (select mm.m0, jsonb_agg(jsonb_build_object('kind', t.concept, 'quarter', t.q, 'year', b.year, 'amount', t.amount)
                                    order by t.concept) as list
            from mm join lateral (select l.concept, (l.accrual_month - 1) / 3 + 1 as q, sum(l.amount) as amount
                                  from erp.budget_cash_lines l
                                  where l.budget_id = b.id and l.concept in ('igic', 'irpf') and l.cash_date between mm.d0 and mm.m1
                                  group by 1, 2) t on true
            group by mm.m0),
  tot as (select mm.m0, mm.m1,
                 coalesce((select sum(amount) from flows f where f.m0 = mm.m0 and f.kind = 'collection'), 0) as cin,
                 coalesce((select sum(amount) from flows f where f.m0 = mm.m0 and f.kind = 'payment'), 0) as cout
          from mm),
  run as (select tot.*, v_open + sum(tot.cin - tot.cout) over (order by tot.m0) as final from tot)
  select jsonb_agg(jsonb_build_object(
           'year', extract(year from r.m0)::int, 'month', extract(month from r.m0)::int, 'to', r.m1,
           'opening', r.final - (r.cin - r.cout),
           'collections', r.cin, 'payments', r.cout, 'balance', r.cin - r.cout, 'final', r.final,
           'cash', greatest(r.final, 0), 'financing_need', greatest(-r.final, 0),
           'rows', coalesce((select jsonb_object_agg(f.row, f.amount) from flows f where f.m0 = r.m0), '{}'),
           'taxes', coalesce((select x.list from taxes x where x.m0 = r.m0), '[]')) order by r.m0),
         sum(r.cin), sum(r.cout)
  into v_months, v_c, v_p
  from run r;

  select jsonb_agg(jsonb_build_object('concept', r.concept, 'pay_rule', r.pay_rule, 'days', r.days, 'pay_day', r.pay_day,
           'rate', r.rate, 'account', r.account, 'materials', to_jsonb(r.materials), 'saved', r.saved) order by r.sort)
  into v_rules from erp.budget_cash_rules_of(b.company_id) r;
  select coalesce(jsonb_agg(distinct v.concept), '[]') into v_materials
  from erp.cost_variable_lines(b.company_id, b.year) v where v.kind = 'material';
  select coalesce(jsonb_agg(jsonb_build_object('month', z.month, 'amount', z.amount) order by z.month), '[]') into v_dep
  from (select f.month, sum(f.amount) as amount from erp.budget_fixed f
        where f.budget_id = b.id and f.account like '68%'
          and make_date(b.year, f.month, 1) between date_trunc('month', v_from) and v_to
        group by f.month) z;

  return jsonb_build_object('budget_id', b.id, 'company_id', b.company_id, 'year', b.year, 'status', b.status,
    'opening', jsonb_build_object('date', b.cash_opening_date, 'amount', b.cash_opening, 'missing', b.cash_opening_date is null),
    'from', v_from, 'to', v_to, 'opening_balance', v_open,
    'months', coalesce(v_months, '[]'),
    'totals', jsonb_build_object('collections', coalesce(v_c, 0), 'payments', coalesce(v_p, 0), 'balance', coalesce(v_c, 0) - coalesce(v_p, 0),
              'final', v_open + coalesce(v_c, 0) - coalesce(v_p, 0)),
    'lines', (select count(*) from erp.budget_cash_lines l where l.budget_id = b.id),
    'non_cash', jsonb_build_object('depreciation', v_dep),
    'not_included', jsonb_build_array('corporate_tax_installments', 'loans'),
    'rules', coalesce(v_rules, '[]'), 'materials', v_materials);
end $function$
;
