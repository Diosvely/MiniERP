-- =====================================================================
-- erp.measure_forecast · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0126_forecast_accuracy   →   la vigente es la de 0126_forecast_accuracy
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.measure_forecast(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_run uuid := (p->>'run_id')::uuid; r erp.forecast_runs; c jsonb; last erp.forecast_accuracy; v_id uuid;
begin
  select * into r from erp.forecast_runs where id = v_run;
  if not found or not erp.can_write(r.company_id) then raise exception 'No permission to write in this company'; end if;
  c := erp.forecast_accuracy_calc(v_run);
  select * into last from erp.forecast_accuracy where run_id = v_run order by measured_at desc, id desc limit 1;
  if found and last.detail = c then
    return jsonb_build_object('id', last.id, 'new', false, 'error', last.error, 'error_pct', last.error_pct);
  end if;
  insert into erp.forecast_accuracy (run_id, company_id, year, month, cutoff_date, forecast_result, actual_result, error, abs_error,
                                     error_pct, detail, measured_by)
  values (v_run, r.company_id, r.year, r.month, r.cutoff_date, (c->>'forecast_result')::numeric, (c->>'actual_result')::numeric,
          (c->>'error')::numeric, (c->>'abs_error')::numeric, nullif(c->>'error_pct', '')::numeric, c, auth.uid())
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'new', true, 'error', (c->>'error')::numeric, 'error_pct', nullif(c->>'error_pct', '')::numeric);
end $function$
;
