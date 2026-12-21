-- =====================================================================
-- erp.hotel_case_data · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_case_data()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select jsonb_build_object(
    'occupancy', jsonb_build_array(85, 88, 86, 80, 70, 72, 82, 85, 75, 80, 84, 88),
    'fb_cost_pct', jsonb_build_array(30, 30, 30, 30, 30, 30, 36, 30, 30, 30, 30, 30),   -- julio: el buffet se descontrola
    'dept',     jsonb_build_array('HAB', 'AYB', 'ADM', 'COM', 'MAN'),
    'staff',    jsonb_build_array(22, 26, 5, 3, 4),
    'personal', jsonb_build_array(55000, 70000, 14000, 8000, 10000),   -- con la Seguridad Social de la empresa (24 % del total)
    'rooms', 100, 'to_nights', 1240, 'ota_nights', 465, 'base_nights', 2635, 'bar', 18000,
    'price_to', 180, 'price_direct', 140, 'price_ota', 130, 'ota_fee_pct', 18, 'meal', 4, 'invitations', 500,
    'deposits_next', 25000);
$function$
;
