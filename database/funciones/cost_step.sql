-- =====================================================================
-- erp.cost_step · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0112_process_costing_wip   →   la vigente es la de 0112_process_costing_wip
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_step(p_received numeric, p_open_m numeric, p_open_c numeric, p_materials numeric, p_conversion numeric, p_out numeric, p_wip numeric, p_pct numeric, p_abnormal numeric)
 RETURNS TABLE(eq_mat numeric, eq_conv numeric, mat_unit numeric, conv_unit numeric, wip_mat numeric, wip_conv numeric, abnormal_cost numeric, gross numeric, transferred numeric)
 LANGUAGE sql
 IMMUTABLE
AS $function$
  with b as (
    select p_open_m + p_received + p_materials as pm, p_open_c + p_conversion as pc,
           p_out + p_wip + p_abnormal as em, p_out + p_wip * p_pct / 100 + p_abnormal as ec),
  u as (select b.*, case when b.em > 0 then b.pm / b.em end as mu, case when b.ec > 0 then b.pc / b.ec end as cu from b),
  v as (select u.*, coalesce(round(p_wip * u.mu, 2), 0) as wm, coalesce(round(p_wip * p_pct / 100 * u.cu, 2), 0) as wc,
               coalesce(round(p_abnormal * coalesce(u.mu, 0) + p_abnormal * coalesce(u.cu, 0), 2), 0) as ab from u)
  select v.em, v.ec, round(v.mu, 6), round(v.cu, 6), v.wm, v.wc, v.ab, v.pm + v.pc, v.pm + v.pc - v.wm - v.wc - v.ab from v;
$function$
;
