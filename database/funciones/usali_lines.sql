-- =====================================================================
-- erp.usali_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.usali_lines()
 RETURNS TABLE(code text, block text, sort integer)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  values ('rooms', 'operating', 10), ('food_beverage', 'operating', 20), ('other_operated', 'operating', 30), ('misc_income', 'operating', 40),
         ('admin_general', 'undistributed', 50), ('info_telecom', 'undistributed', 60), ('sales_marketing', 'undistributed', 70), ('property_maintenance', 'undistributed', 80), ('utilities', 'undistributed', 90),
         ('management_fees', 'fees', 100), ('non_operating', 'fixed', 110), ('unassigned', 'fixed', 120),
         ('depreciation', 'outside', 130), ('interest', 'outside', 140), ('income_tax', 'outside', 150);
$function$
;
