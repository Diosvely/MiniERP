-- =====================================================================
-- erp.budget_engine_construction · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_engine_construction(p_model uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; h jsonb; r record; m int; k int; v_inc numeric; v_cost numeric; v_cert numeric; v_prov numeric; v_mat numeric; v_sub numeric; v_sort int := 0; v_sched jsonb;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  for r in
    select q.*, greatest((q.y1 - q.y0) * 12 + q.m1 - q.m0 + 1, 1) as n from (
      select c.code, c.name, c.name_en, c.price - coalesce(x.income, 0) as income, greatest(coalesce(x.estimated_cost, (select v.estimated_cost from erp.contract_revisions v where v.contract_id = c.id order by v.revision_date desc limit 1)) - coalesce(x.cost, 0), 0) as cost,
             c.price - coalesce(x.certified, 0) as cert, coalesce(x.provision, 0) as provision, c.retention_pct as ret, coalesce(tc.rate_pct, 0) as tax,
             coalesce(round(100 * mix.mat / nullif(mix.total, 0), 6), 0) as mat, coalesce(round(100 * mix.sub / nullif(mix.total, 0), 6), 0) as sub,
             b.year as y0, case when extract(year from c.start_date) = b.year then extract(month from c.start_date)::int else 1 end as m0,
             greatest(extract(year from c.end_date)::int, b.year) as y1, case when c.end_date < make_date(b.year, 1, 1) then 1 else extract(month from c.end_date)::int end as m1, 0 as src, c.start_date as ord
      from erp.contracts c left join erp.tax_codes tc on tc.code = c.tax_code
      left join lateral (select y.* from erp.contract_months y where y.contract_id = c.id and y.year < b.year order by y.year desc, y.month desc limit 1) x on true
      left join lateral (select sum(l.debit - l.credit) as total, sum(l.debit - l.credit) filter (where g.account_no ~ '^60[0-6]') as mat, sum(l.debit - l.credit) filter (where g.account_no ~ '^607') as sub
                         from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id join erp.journal_lines l on l.gl_account_id = g.id join erp.journal_entries j on j.id = l.entry_id
                         where ad.department_id = c.department_id and g.account_no ~ '^6[0-4]' and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date < make_date(b.year, 1, 1)) mix on true
      where c.company_id = b.company_id and c.status = 'open' and c.start_date <= make_date(b.year, 12, 31)
      union all
      select x->>'code', coalesce(x->>'name', x->>'code'), x->>'name_en', (x->>'price')::numeric, (x->>'cost')::numeric, (x->>'price')::numeric, 0, coalesce((h->>'retention')::numeric, 0), coalesce((x->>'tax')::numeric, 0),
             coalesce((x->>'materials')::numeric, 0), coalesce((x->>'subcontract')::numeric, 0), b.year, (x->>'from')::int, b.year, (x->>'to')::int, 1, make_date(b.year, (x->>'from')::int, 1)
      from jsonb_array_elements(coalesce(h->'new_contracts', '[]')) x
      where not exists (select 1 from erp.contracts c where c.company_id = b.company_id and c.code = x->>'code')) q
    order by q.src, q.ord, q.code
  loop
    v_sort := v_sort + 1;
    -- v0.99.0 · con un calendario de obra (el plan de 2026 de los casos), el ingreso va por avance: lo gastado ÷ lo previsto
    select q into v_sched from jsonb_array_elements(coalesce(b.daily->'contracts', '[]')) q where q->>'code' = r.code;
    if v_sched is not null then
      v_cert := 0; v_inc := 0;
      for m in 1..12 loop
        v_cost := erp.budget_at(v_sched->'months', m); v_cert := v_cert + v_cost;
        v_prov := round(r.income * v_cert / nullif((v_sched->>'cost')::numeric, 0), 2) - v_inc; v_inc := v_inc + v_prov;
        insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, flow, item)
        select b.id, b.company_id, m, q.sec, q.con, r.name, r.name_en, v_sort, q.v, 'none', 'contracts'
        from (values ('income', 'work', v_prov), ('variable', 'contract_cost', v_cost)) q(sec, con, v) where q.v <> 0;
      end loop;
      continue;
    end if;
    for m in r.m0..least(r.m0 + r.n - 1, 12) loop
      k := m - r.m0 + 1;
      v_inc := erp.budget_part(r.income, k, r.n); v_cost := erp.budget_part(r.cost, k, r.n); v_cert := erp.budget_part(r.cert, k, r.n); v_prov := erp.budget_part(r.provision, k, r.n);
      v_mat := round(v_cost * r.mat / 100, 2); v_sub := round(v_cost * r.sub / 100, 2);
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, item, cash_date, cash_concept)
      select b.id, b.company_id, m, q.sec, q.con, r.name, r.name_en, v_sort, q.v, round(q.v * q.t / 100, 2), q.fl, q.pa, q.it, case when q.fl in ('collection', 'payment') then erp.budget_due(b.year, m, q.d, q.n) end, q.cc
      from (values
        ('income',   'work',               v_inc,  0::numeric, 'none', null, 'contracts', 1, 0, null),
        ('income',   'provision_reversal', v_prov, 0, 'none', null, 'provision', 1, 0, null),
        ('variable', 'contract_cost',      v_mat,  erp.budget_at(h->'tax', m), 'payment', 'suppliers', null, coalesce((h->>'materials_day')::int, 15), coalesce((h->>'materials_days')::int, 30), 'purchases_other'),
        ('variable', 'contract_cost',      v_sub,  0, 'payment', 'suppliers', null, coalesce((h->>'sub_day')::int, 31), coalesce((h->>'sub_days')::int, 30), 'purchases_other'),
        ('variable', 'contract_cost',      v_cost - v_mat - v_sub, 0, 'payroll', null, null, 1, 0, null),
        ('balance',  'certification',      v_cert, r.tax, 'collection', 'customers', 'contracts', 31, coalesce((h->>'collect_days')::int, 60), 'sales'),
        ('balance',  'retention',          -round(v_cert * r.ret / 100, 2), 0, 'collection', 'customers', 'retentions_in', 31, coalesce((h->>'collect_days')::int, 60), 'sales'),
        ('balance',  'retention',          -round(v_sub * coalesce((h->>'sub_retention')::numeric, 0) / 100, 2), 0, 'payment', 'suppliers', 'retentions_out', coalesce((h->>'sub_day')::int, 31), coalesce((h->>'sub_days')::int, 30), 'purchases_other')
      ) q(sec, con, v, t, fl, pa, it, d, n, cc) where q.v <> 0;
    end loop;
  end loop;
  if v_sort = 0 then raise exception 'The construction engine needs an open contract or a new one'; end if;
end $function$
;
