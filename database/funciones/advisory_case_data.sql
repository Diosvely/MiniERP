-- =====================================================================
-- erp.advisory_case_data · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.advisory_case_data()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select jsonb_build_object(
    -- la retención de IRPF de las ventas a empresas y autónomos: null (una S. L. no la lleva) o 'IRPF15'
    'withholding', null,
    'fee_company', 300, 'fee_self', 90, 'review', 9000, 'setup_price', 3000, 'setup_hours', 60, 'setup_first', 1000, 'outlays', 600,
    'hourly_pct', 95, 'return_fee', 80, 'returns', 40,
    'wages', '[["64000001", 6000], ["64000002", 7040], ["64000003", 7200], ["64000004", 2160]]'::jsonb,   -- con la Seguridad Social de la empresa
    'rent', 1800, 'software', 400, 'insurance', 300, 'other', 700, 'depreciation', 400);
$function$
;
