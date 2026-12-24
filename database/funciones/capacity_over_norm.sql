-- =====================================================================
-- erp.capacity_over_norm · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_over_norm(p_units numeric, p_std numeric, p_hours numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select greatest(p_units - p_units * p_hours / nullif(p_std, 0), 0);
$function$
;
