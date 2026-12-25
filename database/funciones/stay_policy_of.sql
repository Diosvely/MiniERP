-- =====================================================================
-- erp.stay_policy_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stay_policy_of(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('refund_days', coalesce(max(y.refund_days), 7), 'deposit_pct', coalesce(max(y.deposit_pct), 30)) from erp.stay_policies y where y.company_id = p_company;
$function$
;
