-- =====================================================================
-- erp.flash_construction · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_construction(p_company uuid, p_date date, d date, f date, s numeric)
 RETURNS TABLE(kind text, metric text, item text, label text, label_en text, sort integer, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r record; b erp.budget_models; v_y int := extract(year from f); v_m int := extract(month from f); v_rev record; v_first numeric; x erp.contract_months; y erp.contract_months; v_plan numeric; v_cost numeric; v_inc numeric; v_plan_inc numeric; v_cum numeric; v_prov numeric; v_to date; v_n int := 0;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y;
  for r in select c.* from erp.contracts c where c.company_id = p_company and c.start_date <= d and (c.closed_on is null or c.closed_on >= f) and c.measure = 'cost' order by c.start_date, c.code loop
    v_n := v_n + 1;
    select z.estimated_cost, z.revision_date into v_rev from erp.contract_revisions z where z.contract_id = r.id and z.revision_date <= p_date order by z.revision_date desc limit 1;
    select coalesce((select (q->>'cost')::numeric from jsonb_array_elements(b.daily->'contracts') q where q->>'code' = r.code),
                    (select z.estimated_cost from erp.contract_revisions z where z.contract_id = r.id and z.revision_date <= greatest(make_date(v_y, 1, 1), r.start_date) order by z.revision_date desc limit 1), v_rev.estimated_cost) into v_first;
    return query select 'metric', 'expected_cost', r.code, r.name, r.name_en, 100 + v_n, 'down', 'level', 'eur', v_first, v_rev.estimated_cost, null::numeric, greatest(v_rev.revision_date, r.start_date), null::text,
      jsonb_build_array(erp.flash_cause('revision', v_rev.estimated_cost - v_first, array[v_rev.estimated_cost, v_first]));
    -- lo gastado hasta el último mes calculado, frente al plan acumulado a esa misma fecha
    select * into x from erp.contract_months z where z.contract_id = r.id and (make_date(z.year, z.month, 1) + interval '1 month')::date - 1 <= d order by z.year desc, z.month desc limit 1;
    if x.id is not null then
      v_to := (make_date(x.year, x.month, 1) + interval '1 month')::date - 1;
      select coalesce(sum(l.amount), 0) + coalesce((select z.cost from erp.contract_months z where z.contract_id = r.id and z.year < v_y order by z.year desc, z.month desc limit 1), 0) into v_plan
      from erp.budget_model_lines l where l.model_id = b.id and l.concept = 'contract_cost' and l.label = r.name and l.month <= case when x.year = v_y then x.month else 0 end;
      return query select 'metric', 'incurred', r.code, r.name, r.name_en, 200 + v_n, 'down', 'level', 'eur', v_plan, x.cost, null::numeric, v_to, null::text, jsonb_build_array(erp.flash_cause('rhythm', x.cost - v_plan, array[x.cost, v_plan]));
    end if;
    -- la previsión del margen: con el coste previsto de hoy, el avance baja y la pérdida se anota entera
    select * into y from erp.contract_months z where z.contract_id = r.id and (z.year, z.month) < (v_y, v_m) order by z.year desc, z.month desc limit 1;
    select coalesce(sum(l.amount) filter (where l.concept = 'contract_cost'), 0), coalesce(sum(l.amount) filter (where l.concept = 'work'), 0) into v_cost, v_plan_inc from erp.flash_model_lines(p_company, v_y, v_m) l where l.label = r.name;
    v_cum := least(coalesce(y.cost, 0) + v_cost, v_rev.estimated_cost);
    v_inc := case when v_cost = 0 then v_plan_inc else round(r.price * v_cum / nullif(v_rev.estimated_cost, 0), 2) - coalesce(y.income, 0) end;
    v_prov := round(greatest(v_rev.estimated_cost - r.price, 0) * (1 - v_cum / nullif(v_rev.estimated_cost, 0)), 2) - coalesce(y.provision, 0);
    return query select 'margin', 'work', r.code, r.name, r.name_en, 100 + v_n, 'up', null::text, 'eur', v_plan_inc, null::numeric, v_inc, d, case when v_inc = v_plan_inc then 'plan' else 'real' end, null::jsonb;
    return query select 'margin', 'contract_cost', r.code, r.name, r.name_en, 200 + v_n, 'down', null::text, 'eur', v_cost, null::numeric, v_cost, d, 'plan', null::jsonb;
    if v_prov <> 0 then return query select 'margin', 'provision', r.code, r.name, r.name_en, 300 + v_n, 'down', null::text, 'eur', 0::numeric, null::numeric, v_prov, greatest(v_rev.revision_date, r.start_date), 'real', null::jsonb; end if;
  end loop;
end $function$
;
