-- =====================================================================
-- erp.forecast_depreciation · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast   →   la vigente es la de 0125_management_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_depreciation(p_company uuid, p_month date)
 RETURNS TABLE(code text, name text, account text, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select a.code, a.name, g.account_no,
         round(erp.asset_depr_at(a.id, (date_trunc('month', p_month) + interval '1 month - 1 day')::date)
               - erp.asset_depr_at(a.id, (date_trunc('month', p_month) - interval '1 day')::date), 2)
  from erp.fixed_assets a join erp.gl_accounts g on g.id = a.expense_account_id
  where a.company_id = p_company and a.start_date <= (date_trunc('month', p_month) + interval '1 month - 1 day')::date
    and (a.disposal_date is null or a.disposal_date >= date_trunc('month', p_month)::date);
$function$
;
