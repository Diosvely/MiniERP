-- =====================================================================
-- erp.hour_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hour_cost(p_cost numeric, p_hours numeric, p_overhead numeric, p_team_hours numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when p_hours > 0 then p_cost / p_hours + case when p_team_hours > 0 then coalesce(p_overhead, 0) / p_team_hours else 0 end end
$function$
;
