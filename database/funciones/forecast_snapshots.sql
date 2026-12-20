-- =====================================================================
-- erp.forecast_snapshots · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast 0126_forecast_accuracy   →   la vigente es la de 0126_forecast_accuracy
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_snapshots(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when not erp.can_read(p_company) then jsonb_build_object('default_cutoff', null, 'snapshots', '[]'::jsonb) else
    jsonb_build_object('default_cutoff', coalesce((select s.cutoff_date from erp.forecast_settings s where s.company_id = p_company), current_date),
    'snapshots', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'year', r.year, 'month', r.month, 'cutoff_date', r.cutoff_date,
                'result', r.result, 'budget_result', r.budget_result, 'created_at', r.created_at,
                'scenario', r.scenario, 'scenario_params', r.scenario_params,
                'lines', (select count(*) from erp.forecast_lines l where l.run_id = r.id),
                'month_state', erp.forecast_month_state(p_company, r.cutoff_date),
                'measured', (select jsonb_build_object('error', a.error, 'error_pct', a.error_pct, 'actual_result', a.actual_result,
                               'measured_at', a.measured_at, 'count', (select count(*) from erp.forecast_accuracy b where b.run_id = r.id))
                             from erp.forecast_accuracy a where a.run_id = r.id order by a.measured_at desc, a.id desc limit 1))
                order by r.created_at desc, r.cutoff_date desc)
              from erp.forecast_runs r where r.company_id = p_company), '[]'::jsonb)) end;
$function$
;
