-- =====================================================================
-- erp.decide_line · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_line(p_column text, p_key text, p_amount numeric, p_reason text DEFAULT NULL::text, p_info jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('column', p_column, 'key', p_key, 'amount', round(p_amount, 2), 'reason', p_reason) || coalesce(p_info, '{}');
$function$
;
