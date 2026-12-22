-- =====================================================================
-- erp.budget_engine_services · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_engine_services(p_model uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; h jsonb; m int; v_out numeric; v_inc numeric;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, cash_date, cash_concept)
  select b.id, b.company_id, q.m, 'income', 'fees', q.name, q.name_en, q.sort, q.v, q.t, 'collection', 'customers', erp.budget_due(b.year, q.m, 1, coalesce((h->>'fee_days')::int, 30)), 'sales'
  from (
    select g.m, coalesce(f.v->>'name', j.name, 'Cuotas') as name, f.v->>'name_en' as name_en, coalesce(min(f.n), 50)::int as sort,
           sum(round(r.amount * (1 + erp.budget_at(f.v->'growth', g.m) / 100), 2)) as v,
           sum(round(round(r.amount * (1 + erp.budget_at(f.v->'growth', g.m) / 100), 2) * coalesce(tc.rate_pct, 0) / 100, 2)) as t
    from generate_series(1, 12) g(m)
    join erp.recurring_invoices r on r.company_id = b.company_id and r.start_date < (make_date(b.year, g.m, 1) + interval '1 month')::date and (r.end_date is null or r.end_date >= make_date(b.year, g.m, 1))
    left join erp.service_jobs j on j.id = r.job_id
    left join erp.tax_codes tc on tc.code = r.tax_code
    left join lateral (select x.v, x.n from jsonb_array_elements(coalesce(h->'fees', '[]')) with ordinality x(v, n) where x.v->>'code' = j.code and x.v->'count' is null limit 1) f on true
    group by g.m, 2, 3
    union all
    select g.m, coalesce(x.v->>'name', x.v->>'code'), x.v->>'name_en', x.n::int, round(erp.budget_at(x.v->'count', g.m) * erp.budget_at(x.v->'fee', g.m), 2),
           round(erp.budget_at(x.v->'count', g.m) * erp.budget_at(x.v->'fee', g.m) * erp.budget_at(h->'tax', g.m) / 100, 2)
    from generate_series(1, 12) g(m), jsonb_array_elements(coalesce(h->'fees', '[]')) with ordinality x(v, n) where x.v->'count' is not null) q where q.v <> 0;
  for m in 1..12 loop
    v_inc := round(erp.budget_at(h->'hours', m) * erp.budget_at(h->'rate', m) * erp.budget_at(h->'realization', m, 100) / 100, 2);
    if v_inc <> 0 then
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, sort, amount, tax, flow, party, cash_date, cash_concept)
      values (b.id, b.company_id, m, 'income', 'hours', 90, v_inc, round(v_inc * erp.budget_at(h->'tax', m) / 100, 2), 'collection', 'customers', erp.budget_due(b.year, m, 31, coalesce((h->>'hour_days')::int, 30)), 'sales');
    end if;
    v_out := erp.budget_at(h->'outlays', m);
    if v_out <> 0 then
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, amount, flow, party, item, cash_date, cash_concept)
      values (b.id, b.company_id, m, 'balance', 'outlays', v_out, 'payment', 'creditors', 'outlays', erp.budget_due(b.year, m, 15, 0), 'outlays'),
             (b.id, b.company_id, m, 'balance', 'outlays', v_out, 'collection', 'customers', 'outlays', erp.budget_due(b.year, m, 15, coalesce((h->>'outlay_days')::int, 30)), 'outlays');
    end if;
  end loop;
end $function$
;
