-- =====================================================================
-- erp.forecast_scenario_params · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0126_forecast_accuracy   →   la vigente es la de 0126_forecast_accuracy
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_scenario_params(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v_pace numeric := coalesce(nullif(p->>'pace_pct', '')::numeric, 10); v_price numeric := coalesce(nullif(p->>'price_pct', '')::numeric, 0);
begin
  if v_pace < 0 or v_pace > 100 then raise exception 'The pace change must be between 0 %% and 100 %%'; end if;
  if v_price < 0 or v_price > 50 then raise exception 'The price change must be between 0 %% and 50 %%'; end if;
  return jsonb_build_object('pace_pct', v_pace, 'price_pct', v_price);
end $function$
;
