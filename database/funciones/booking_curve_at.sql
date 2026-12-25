-- =====================================================================
-- erp.booking_curve_at · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.booking_curve_at(p_company uuid, p_segment text, p_days integer)
 RETURNS TABLE(pct numeric, days_before integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select c.pct, c.days_before from erp.booking_curves c where c.company_id = p_company and c.segment = p_segment
  order by abs(c.days_before - p_days), c.days_before desc limit 1;
$function$
;
