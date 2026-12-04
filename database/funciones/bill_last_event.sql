-- =====================================================================
-- erp.bill_last_event · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_last_event(p_bill uuid)
 RETURNS erp.bill_events
 LANGUAGE sql
 STABLE
AS $function$
  select * from erp.bill_events where bill_id = p_bill and undone_on is null order by seq desc limit 1;
$function$
;
