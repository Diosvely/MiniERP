-- =====================================================================
-- erp.valid_eu_vat · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.valid_eu_vat(p_vat text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce(upper(regexp_replace(p_vat, '[^A-Za-z0-9+*]', '', 'g')) ~ ('^(' || array_to_string(array[
    'ATU\d{8}', 'BE[01]\d{9}', 'BG\d{9,10}', 'CY\d{8}[A-Z]', 'CZ\d{8,10}', 'DE\d{9}', 'DK\d{8}', 'EE\d{9}', 'EL\d{9}',
    'FI\d{8}', 'FR[A-Z0-9]{2}\d{9}', 'HR\d{11}', 'HU\d{8}', 'IE\d[A-Z0-9+*]\d{5}[A-Z]{1,2}', 'IT\d{11}', 'LT(\d{9}|\d{12})',
    'LU\d{8}', 'LV\d{11}', 'MT\d{8}', 'NL\d{9}B\d{2}', 'PL\d{10}', 'PT\d{9}', 'RO\d{2,10}', 'SE\d{12}', 'SI\d{8}', 'SK\d{10}',
    'XI(\d{9}|\d{12}|GD\d{3}|HA\d{3})'], '|') || ')$'), false);
$function$
;
