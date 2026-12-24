-- =====================================================================
-- erp.flash_settings_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_settings_of(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((select to_jsonb(s) - 'company_id' from erp.flash_settings s where s.company_id = p_company),
                  '{"green_min": 98, "amber_min": 90, "cost_green": 102, "cost_red": 110}'::jsonb);
$function$
;
