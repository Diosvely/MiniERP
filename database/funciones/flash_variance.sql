-- =====================================================================
-- erp.flash_variance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_variance(p_plan_units numeric, p_units numeric, p_norm numeric, p_price numeric, p_qty numeric, p_paid numeric)
 RETURNS TABLE(volume numeric, quantity numeric, price numeric)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select round((p_units - p_plan_units) * p_norm * p_price, 2), round((p_qty - p_units * p_norm) * p_price, 2), round((p_paid - p_price) * p_qty, 2);
$function$
;
