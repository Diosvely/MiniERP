-- =====================================================================
-- erp.budget_at · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_at(p_value jsonb, p_month integer, p_default numeric DEFAULT 0)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce(case jsonb_typeof(p_value) when 'array' then (p_value->>(p_month - 1))::numeric
                                             when 'number' then (p_value #>> '{}')::numeric
                                             when 'string' then nullif(btrim(p_value #>> '{}'), '')::numeric end, p_default);
$function$
;
