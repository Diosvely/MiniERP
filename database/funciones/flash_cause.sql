-- =====================================================================
-- erp.flash_cause · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_cause(p_cause text, p_amount numeric, p_calc numeric[] DEFAULT NULL::numeric[], p_label text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_strip_nulls(jsonb_build_object('cause', p_cause, 'amount', round(p_amount, 2), 'calc', to_jsonb(p_calc), 'label', p_label));
$function$
;
