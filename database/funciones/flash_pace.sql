-- =====================================================================
-- erp.flash_pace · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_pace(p_plan numeric, p_done numeric, p_elapsed numeric, p_left numeric)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object(
    'to_date', round(p_plan * p_elapsed / nullif(p_elapsed + p_left, 0), 2),
    'compliance', round(100 * p_done / nullif(p_plan * p_elapsed / nullif(p_elapsed + p_left, 0), 0), 2),
    'pace', round(p_done / nullif(p_elapsed, 0), 2),
    'needed', case when p_left > 0 then round(greatest(p_plan - p_done, 0) / p_left, 2) end,
    'at_pace', round(p_done + p_done / nullif(p_elapsed, 0) * p_left, 2),
    'at_plan', round(p_done + p_plan * p_left / nullif(p_elapsed + p_left, 0), 2),
    'gap', round(p_done + p_done / nullif(p_elapsed, 0) * p_left - p_plan, 2),
    'gap_at_plan', round(p_done + p_plan * p_left / nullif(p_elapsed + p_left, 0) - p_plan, 2));
$function$
;
