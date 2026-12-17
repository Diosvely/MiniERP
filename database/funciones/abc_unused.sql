-- =====================================================================
-- erp.abc_unused · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0122_activity_based_costing   →   la vigente es la de 0122_activity_based_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.abc_unused(p_cost numeric, p_normal numeric, p_actual numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_normal > 0 and coalesce(p_actual, 0) < p_normal then round(p_cost * (p_normal - coalesce(p_actual, 0)) / p_normal, 2) else 0 end;
$function$
;
