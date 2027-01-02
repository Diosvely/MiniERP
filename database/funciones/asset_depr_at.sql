-- =====================================================================
-- erp.asset_depr_at · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0046_asset_impairment 0137_errors_estimates_related 0165_assets_by_invoice_line   →   la vigente es la de 0165_assets_by_invoice_line
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.asset_depr_at(p_asset uuid, p_date date)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select erp.asset_depr_calc(p_asset, p_date, true);
$function$
;
