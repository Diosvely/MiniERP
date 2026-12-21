-- =====================================================================
-- erp.online_case_data · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.online_case_data()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select jsonb_build_object('price', 40, 'cost', 16, 'shipping', 6, 'tax', 'IGIC7', 'export_tax', 'IGIC_EXP',   -- parámetros (pendientes de validar)
    'web', 2000, 'web_canary', 600, 'mkt', 1000, 'mkt_canary', 200, 'web_peak', 2, 'mkt_peak', 3, 'peak_month', 11,
    'web_rate', 8, 'mkt_rate', 12, 'mkt_peak_rate', 20, 'resale', 75, 'web_canary_returns', 25,
    'fee_pct', 1.4, 'fee_fixed', 0.25, 'mkt_fee_pct', 15, 'ship_canary', 4, 'ship_out', 9, 'customs', 1.5,
    'returns', jsonb_build_object('WEB', 6000, 'MKT', 4000),   -- las de enero; después, las esperadas del mes anterior
    'opening', jsonb_build_object('WEB', 5400, 'MKT', 3600),
    'staff', 12000, 'rent', 2000, 'software', 500, 'ads', 9000);
$function$
;
