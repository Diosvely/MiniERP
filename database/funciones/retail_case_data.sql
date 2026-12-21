-- =====================================================================
-- erp.retail_case_data · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.retail_case_data()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select jsonb_build_object(
    'code',   jsonb_build_array('FRE', 'PAN', 'ALI', 'BEB', 'DRO'),
    'name',   jsonb_build_array('Frescos', 'Panadería', 'Alimentación', 'Bebidas', 'Droguería'),
    'name_en', jsonb_build_array('Fresh food', 'Bakery', 'Grocery', 'Drinks', 'Household'),
    'margin', jsonb_build_array(28, 45, 22, 25, 30),
    'tax',    jsonb_build_array('IGIC0', 'IGIC0', 'IGIC3', 'IGIC7', 'IGIC7'),   -- parámetros (pendientes de validar)
    'pdays',  jsonb_build_array(30, 30, 60, 60, 60),
    'sales',  jsonb_build_array(105000, 21000, 96000, 54000, 24000),   -- enero
    'known',  jsonb_build_array(1900, 900, 300, 100, 50),
    'unknown', jsonb_build_array(500, 0, 400, 100, 150),
    'open',   jsonb_build_array(18000, 1500, 52000, 30000, 20000),     -- existencias a 01-01
    'stock',  jsonb_build_array(18500, 1500, 53000, 30500, 20000),     -- existencias a 31-01 (y siguientes)
    'reason', jsonb_build_array('expired', 'expired', 'breakage', 'breakage', 'breakage'),
    'index',  jsonb_build_array(1.00, 1.00, 1.05, 1.05, 1.00, 1.00, 1.10, 1.15, 1.00, 1.00, 1.05, 1.20),
    'vendor_vat', jsonb_build_array('B38211009', 'B38211017', 'B38211025', 'B38211033', 'B38211041'),
    'vendor', jsonb_build_array('Hortofrutícola Ficticia del Valle SL', 'Panificadora Ficticia La Cumbre SL',
                                'Distribuciones Ficticias Atlántico SL', 'Bebidas Ficticias del Norte SL', 'Droguería Ficticia Insular SL'),
    'power_tax', 'IGIC3');   -- la luz: parámetro del caso (pendiente de validar)
$function$
;
