-- =====================================================================
-- erp.hotel_case_nights · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_case_nights(p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select erp.hotel_month_nights((k->>'rooms')::int, extract(day from (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day'))::int,
           (k->'occupancy'->>(p_month - 1))::numeric, (k->>'to_nights')::numeric / (k->>'base_nights')::numeric,
           (k->>'ota_nights')::numeric / (k->>'base_nights')::numeric)
         || jsonb_build_object('days', extract(day from (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day'))::int)
  from (select erp.hotel_case_data() as k) x;
$function$
;
