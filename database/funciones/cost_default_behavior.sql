-- =====================================================================
-- erp.cost_default_behavior · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0113_standard_costing   →   la vigente es la de 0113_standard_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_default_behavior(p_concept text, p_account text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when p_concept = 'material' then null
              when p_concept = 'labour' or p_account like '68%' or p_account like '625%' then 'fixed'
              else 'variable' end;
$function$
;
