-- =====================================================================
-- erp.decide_totals · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_totals(p_lines jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object(
    'differential', coalesce(sum((l->>'amount')::numeric) filter (where l->>'column' = 'differential'), 0),
    'opportunity',  coalesce(sum((l->>'amount')::numeric) filter (where l->>'column' = 'opportunity'), 0),
    'excluded',     coalesce(sum((l->>'amount')::numeric) filter (where l->>'column' = 'excluded'), 0),
    'result',       coalesce(sum((l->>'amount')::numeric) filter (where l->>'column' in ('differential', 'opportunity')), 0))
  from jsonb_array_elements(p_lines) l;
$function$
;
