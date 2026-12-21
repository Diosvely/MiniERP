-- =====================================================================
-- erp.hotel_month_nights · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_month_nights(p_rooms integer, p_days integer, p_occupancy_pct numeric, p_share_to numeric, p_share_ota numeric)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  with n as (select round(p_rooms * p_days * p_occupancy_pct / 100)::int as total)
  select jsonb_build_object('available', p_rooms * p_days, 'total', n.total,
    'tour_operator', round(n.total * p_share_to)::int, 'online_agency', round(n.total * p_share_ota)::int,
    'direct', n.total - round(n.total * p_share_to)::int - round(n.total * p_share_ota)::int)
  from n;
$function$
;
