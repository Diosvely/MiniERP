-- =====================================================================
-- erp.forecast_scenarios · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0126_forecast_accuracy   →   la vigente es la de 0126_forecast_accuracy
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_scenarios(p_company uuid, p_cutoff date, p_params jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f jsonb; v_p jsonb; v_pace numeric; v_price numeric; v_state text; v_close jsonb; v_list jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_cutoff is null then raise exception 'The cut-off date is required'; end if;
  v_p := erp.forecast_scenario_params(coalesce(p_params, '{}'::jsonb));
  v_pace := (v_p->>'pace_pct')::numeric / 100; v_price := (v_p->>'price_pct')::numeric / 100;
  f := erp.forecast_month(p_company, p_cutoff);
  select jsonb_agg(jsonb_build_object('key', k, 'pace_factor', pf, 'price_factor', prf,
           'products', (s->'products'), 'rows', (s->'rows'), 'boxes', (s->'boxes'), 'estimated_share', s->'estimated_share') order by o)
  into v_list
  from (select k, o, pf, prf, erp.forecast_scenario_apply(f, pf, prf) as s
        from (values ('pessimistic', 1, 1 - v_pace, 1 - v_price), ('base', 2, 1::numeric, 1::numeric), ('optimistic', 3, 1 + v_pace, 1 + v_price))
             t(k, o, pf, prf)) z;
  v_state := erp.forecast_month_state(p_company, p_cutoff);
  if v_state = 'closed' then
    v_close := erp.management_close(p_company, p_cutoff);
    v_close := jsonb_build_object('result', v_close#>'{rows,result}', 'sales', v_close#>'{rows,sales}', 'boxes', v_close->'boxes');
  end if;
  return jsonb_build_object('company_id', p_company, 'cutoff_date', p_cutoff, 'year', f->'year', 'month', f->'month', 'days', f->'days',
    'params', v_p, 'scenarios', v_list, 'state', v_state, 'close', v_close, 'has_budget', f->'has_budget',
    'budget_result', f#>'{rows,result,budget}');
end $function$
;
