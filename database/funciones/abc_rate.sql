-- =====================================================================
-- erp.abc_rate · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0122_activity_based_costing   →   la vigente es la de 0122_activity_based_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.abc_rate(p_cost numeric, p_normal numeric, p_actual numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when greatest(coalesce(p_normal, 0), coalesce(p_actual, 0)) > 0
              then round(p_cost / greatest(coalesce(p_normal, 0), coalesce(p_actual, 0)), 6) else 0 end;
$function$
;
