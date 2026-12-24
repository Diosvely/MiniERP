-- =====================================================================
-- erp.flash_light · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_light(p_direction text, p_ratio numeric, p_green numeric DEFAULT 98, p_amber numeric DEFAULT 90, p_cost_green numeric DEFAULT 102, p_cost_red numeric DEFAULT 110)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_ratio is null then 'none'
              when p_direction = 'down' then case when p_ratio > p_cost_red then 'red' when p_ratio > p_cost_green then 'amber' else 'green' end
              else case when p_ratio < p_amber then 'red' when p_ratio < p_green then 'amber' else 'green' end end;
$function$
;
