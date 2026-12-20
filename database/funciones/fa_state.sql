-- =====================================================================
-- erp.fa_state · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_state(p_asset uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object(
    'gross', coalesce(sum(e.gross_change), 0),
    'accrued', coalesce(sum(e.accrued_change), 0),
    'impairment', coalesce(sum(e.impairment_change), 0),
    'carrying', coalesce(sum(e.gross_change + e.accrued_change - e.impairment_change), 0),
    'last_date', max(e.event_date),
    'last_interest', max(e.event_date) filter (where e.kind = 'interest'))
  from erp.financial_asset_events e
  where e.asset_id = p_asset and (p_date is null or e.event_date <= p_date);
$function$
;
