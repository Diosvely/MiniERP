-- =====================================================================
-- erp.cost_case_salsas_standards · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0113_standard_costing   →   la vigente es la de 0113_standard_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_case_salsas_standards(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  -- desde la web, solo quien administra la empresa (la migración lo llama sin sesión para las empresas que ya existen)
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform erp.cost_put_standards(e, 2026, '{
    "rates": [
      {"center": "01", "fixed_cost": 2000, "variable_rate": 0.20},
      {"center": "02", "fixed_cost": 3300, "variable_rate": 0.20},
      {"center": "03", "fixed_cost": 2900, "variable_rate": 0.01},
      {"center": "04", "fixed_cost": 1700, "variable_rate": 0.20},
      {"center": "05", "fixed_cost": 2125, "variable_rate": 0}],
    "lines": [
      {"product": "R", "center": "01", "kind": "material", "concept": "Pimiento rojo", "unit": "kg", "norm": 1.25, "std_price": 3.00},
      {"product": "R", "center": "01", "kind": "conversion", "unit": "kg", "norm": 1.25},
      {"product": "R", "center": "02", "kind": "material", "concept": "Aceite", "unit": "kg", "norm": 1.35, "std_price": 5.00},
      {"product": "R", "center": "02", "kind": "material", "concept": "Vinagre", "unit": "kg", "norm": 0.375, "std_price": 1.00},
      {"product": "R", "center": "02", "kind": "material", "concept": "Sal y especias", "unit": "kg", "norm": 0.15, "std_price": 8.00},
      {"product": "R", "center": "02", "kind": "conversion", "unit": "kg", "norm": 3},
      {"product": "R", "center": "03", "kind": "material", "concept": "Frasco y tapa", "unit": "unit", "norm": 12, "std_price": 0.30},
      {"product": "R", "center": "03", "kind": "conversion", "unit": "jar", "norm": 12},
      {"product": "R", "center": "04", "kind": "material", "concept": "Etiqueta", "unit": "unit", "norm": 12, "std_price": 0.05},
      {"product": "R", "center": "04", "kind": "material", "concept": "Caja de cartón", "unit": "unit", "norm": 1, "std_price": 0.60},
      {"product": "R", "center": "04", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "R", "center": "05", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "V", "center": "01", "kind": "material", "concept": "Pimiento verde y cilantro", "unit": "kg", "norm": 1.333333, "std_price": 4.00},
      {"product": "V", "center": "01", "kind": "conversion", "unit": "kg", "norm": 1.333333},
      {"product": "V", "center": "02", "kind": "material", "concept": "Aceite", "unit": "kg", "norm": 1.35, "std_price": 5.00},
      {"product": "V", "center": "02", "kind": "material", "concept": "Vinagre", "unit": "kg", "norm": 0.30, "std_price": 1.00},
      {"product": "V", "center": "02", "kind": "material", "concept": "Sal y especias", "unit": "kg", "norm": 0.15, "std_price": 8.00},
      {"product": "V", "center": "02", "kind": "conversion", "unit": "kg", "norm": 3},
      {"product": "V", "center": "03", "kind": "material", "concept": "Frasco y tapa", "unit": "unit", "norm": 12, "std_price": 0.30},
      {"product": "V", "center": "03", "kind": "conversion", "unit": "jar", "norm": 12},
      {"product": "V", "center": "04", "kind": "material", "concept": "Etiqueta", "unit": "unit", "norm": 12, "std_price": 0.05},
      {"product": "V", "center": "04", "kind": "material", "concept": "Caja de cartón", "unit": "unit", "norm": 1, "std_price": 0.60},
      {"product": "V", "center": "04", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "V", "center": "05", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "P", "center": "01", "kind": "material", "concept": "Pimienta picona", "unit": "kg", "norm": 1.00, "std_price": 6.00},
      {"product": "P", "center": "01", "kind": "conversion", "unit": "kg", "norm": 1.00},
      {"product": "P", "center": "02", "kind": "material", "concept": "Aceite", "unit": "kg", "norm": 1.50, "std_price": 5.00},
      {"product": "P", "center": "02", "kind": "material", "concept": "Vinagre", "unit": "kg", "norm": 0.45, "std_price": 1.00},
      {"product": "P", "center": "02", "kind": "material", "concept": "Sal y especias", "unit": "kg", "norm": 0.15, "std_price": 8.00},
      {"product": "P", "center": "02", "kind": "conversion", "unit": "kg", "norm": 3},
      {"product": "P", "center": "03", "kind": "material", "concept": "Frasco y tapa", "unit": "unit", "norm": 12, "std_price": 0.30},
      {"product": "P", "center": "03", "kind": "conversion", "unit": "jar", "norm": 12},
      {"product": "P", "center": "04", "kind": "material", "concept": "Etiqueta", "unit": "unit", "norm": 12, "std_price": 0.05},
      {"product": "P", "center": "04", "kind": "material", "concept": "Caja de cartón", "unit": "unit", "norm": 1, "std_price": 0.60},
      {"product": "P", "center": "04", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "P", "center": "05", "kind": "conversion", "unit": "box", "norm": 1}]}'::jsonb);
end $function$
;
