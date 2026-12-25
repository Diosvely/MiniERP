-- =====================================================================
-- erp.delete_operation_forecast · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_operation_forecast(p_company uuid, p_month date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to change the operating plan of this company'; end if;
  delete from erp.operation_forecasts where company_id = p_company and month = date_trunc('month', p_month)::date;
end $function$
;
