-- =====================================================================
-- erp.booking_forecast · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.booking_forecast(p_firm numeric, p_pct numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$ select round(p_firm * 100 / coalesce(nullif(p_pct, 0), 100), 0) $function$
;
