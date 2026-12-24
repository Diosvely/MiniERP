-- =====================================================================
-- erp.calendar_holidays · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.calendar_holidays(p_year integer)
 RETURNS TABLE(day date, name text)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select make_date(p_year, h.m, h.d), h.name
  from (values
    (null, 1, 1, 'Año Nuevo'), (null, 1, 6, 'Epifanía del Señor'), (null, 5, 1, 'Fiesta del Trabajo'), (null, 10, 12, 'Fiesta Nacional de España'),
    (null, 12, 8, 'Inmaculada Concepción'), (null, 12, 25, 'Natividad del Señor'),
    (2026, 4, 2, 'Jueves Santo'), (2026, 4, 3, 'Viernes Santo'), (2026, 5, 30, 'Día de Canarias'), (2026, 8, 15, 'Asunción de la Virgen'), (2026, 11, 2, 'Todos los Santos (traslado)'),
    (2027, 3, 25, 'Jueves Santo'), (2027, 3, 26, 'Viernes Santo'), (2027, 8, 16, 'Asunción de la Virgen (traslado)'), (2027, 11, 1, 'Todos los Santos'), (2027, 12, 6, 'Día de la Constitución')
  ) h(y, m, d, name) where h.y is null or h.y = p_year;
$function$
;
