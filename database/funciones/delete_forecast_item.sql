-- =====================================================================
-- erp.delete_forecast_item · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0104_treasury_forecast   →   la vigente es la de 0104_treasury_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_forecast_item(p_item uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  delete from erp.cash_forecast_items i where i.id = p_item and erp.can_write(i.company_id);
  if not found then raise exception 'Forecast item not found (or no permission)'; end if;
end $function$
;
