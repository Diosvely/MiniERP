-- =====================================================================
-- erp.stay_nights_in · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stay_nights_in(p_in date, p_out date, p_from date, p_to date)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
AS $function$ select greatest(0, least(p_out, p_to + 1) - greatest(p_in, p_from)) $function$
;
