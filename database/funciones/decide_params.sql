-- =====================================================================
-- erp.decide_params · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_params(p_kind text, p jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select erp.decide_case(p_kind) || coalesce(case when jsonb_typeof(p) = 'object' then p end, '{}'::jsonb) - 'case';
$function$
;
