-- =====================================================================
-- erp.budget_model_get · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_model_get(p_company uuid, p_year integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; v_years jsonb; v_rows jsonb; v_months jsonb; v_expected text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'year', year, 'engine', engine) order by year desc), '[]') into v_years from erp.budget_models where company_id = p_company and purpose = 'budget';
  select case when template = 'advisory' then 'services' else template end into v_expected from erp.business_facts where company_id = p_company order by year desc, month desc limit 1;
  select * into b from erp.budget_models where company_id = p_company and purpose = 'budget' and (p_year is null or year = p_year) order by year desc limit 1;
  if b.id is null or b.engine = 'factory' then
    return jsonb_build_object('years', v_years, 'model', case when b.id is not null then to_jsonb(b) end, 'engine', coalesce(b.engine, v_expected), 'expected', v_expected,
      'has_boxes', exists (select 1 from erp.budgets where company_id = p_company) or exists (select 1 from erp.cost_products where company_id = p_company),
      'suggested_year', coalesce(p_year, (select max(year) + 1 from erp.fiscal_years where company_id = p_company), extract(year from current_date)::int + 1));
  end if;
  select jsonb_agg(jsonb_build_object('section', q.section, 'concept', q.concept, 'label', q.label, 'label_en', q.label_en, 'below', q.below, 'months', q.ms, 'total', q.t) order by q.s, q.o, q.concept, q.label) into v_rows
  from (select l.section, l.concept, l.label, max(l.label_en) as label_en, l.below, array_position(array['income', 'variable', 'fixed', 'tax'], l.section) as s, min(l.sort) as o, sum(l.amount) as t,
               (select jsonb_agg(coalesce((select sum(x.amount) from erp.budget_model_lines x where x.model_id = b.id and x.month = g.m and x.section = l.section and x.concept = l.concept and x.label is not distinct from l.label and x.below = l.below), 0) order by g.m)
                from generate_series(1, 12) g(m)) as ms
        from erp.budget_model_lines l where l.model_id = b.id and l.section <> 'balance' group by l.section, l.concept, l.label, l.below) q;
  select jsonb_agg(jsonb_build_object('month', q.m, 'income', q.i, 'variable', q.v, 'margin', q.i - q.v, 'fixed', q.f, 'result', q.i - q.v - q.f, 'tax_charged', q.t) order by q.m) into v_months
  from (select g.m, coalesce(sum(l.amount) filter (where l.section = 'income'), 0) as i, coalesce(sum(l.amount) filter (where l.section = 'variable'), 0) as v,
               coalesce(sum(l.amount) filter (where l.section = 'fixed'), 0) as f, coalesce(sum(case l.flow when 'collection' then l.tax else 0 end), 0) as t
        from generate_series(1, 12) g(m) left join erp.budget_model_lines l on l.model_id = b.id and l.month = g.m group by g.m) q;
  return jsonb_build_object('years', v_years, 'model', to_jsonb(b), 'engine', b.engine, 'expected', v_expected, 'rows', coalesce(v_rows, '[]'), 'months', v_months,
    'result', erp.budget_balance(b.id)->'result', 'kpis', erp.budget_model_kpis(b.id), 'cash', erp.budget_model_cash(b.id), 'balance', erp.budget_balance(b.id),
    -- el nombre de lo que las hipótesis citan por su código (familias, canales y trabajos con iguala)
    'names', (select coalesce(jsonb_object_agg(q.code, jsonb_build_object('name', q.name, 'name_en', q.name_en)), '{}')
              from (select f.code, f.name, f.name_en from erp.goods_families f where f.company_id = b.company_id
                    union all select j.code, j.name, null from erp.service_jobs j where j.company_id = b.company_id) q),
    'not_included', jsonb_build_array('corporate_tax_installments', 'interest_on_need'));
end $function$
;
