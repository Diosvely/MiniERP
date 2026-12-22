-- =====================================================================
-- erp.construction_case_data · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.construction_case_data()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select jsonb_build_object(
    'cost_a', '[0, 0, 40000, 60000, 70000, 70000, 60000, 30000, 70000, 70000, 70000, 60000]'::jsonb,   -- la obra A, mes a mes
    'cost_b', '[0, 0, 0, 0, 0, 30000, 40000, 30000, 40000, 40000, 40000, 40000]'::jsonb,              -- la obra B
    'cert_a', 70000, 'cert_b', 35000, 'sub_pct', 40, 'mat_pct', 30, 'mat_pct_b', 50, 'retention', 5,
    'revised_b', 320000, 'revised_on', '2026-09-15', 'office', 5000, 'rent', 1000, 'depreciation', 2000, 'bond', 60000, 'bond_pct', 1);
$function$
;
