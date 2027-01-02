-- =====================================================================
-- erp.stock_shares · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_shares(p_a jsonb, p_b jsonb, p_f numeric)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce(p_a, '{}') || coalesce((select jsonb_object_agg(b.key, round(greatest(0, coalesce((p_a->>b.key)::numeric, 0) + b.value::numeric * p_f), 9))
                                          from jsonb_each_text(p_b) b), '{}');
$function$
;
