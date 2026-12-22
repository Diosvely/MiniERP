-- =====================================================================
-- erp.restatements_overview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.restatements_overview(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select case when erp.can_read(p_company) then jsonb_build_object(
    'adjustments', coalesce((select jsonb_agg(erp.prior_adjust_json(a.id) order by a.code desc) from erp.prior_period_adjustments a where a.company_id = p_company), '[]'),
    'estimates', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'asset', f.code, 'name', f.name, 'date', c.effective_date, 'old_life_months', c.old_life_months,
        'new_life_months', c.new_life_months, 'old_residual', c.old_residual, 'new_residual', c.new_residual, 'net_value', c.net_value, 'old_monthly', c.old_monthly,
        'new_monthly', c.new_monthly, 'reason', c.reason) order by c.effective_date desc, f.code)
      from erp.asset_estimate_changes c join erp.fixed_assets f on f.id = c.asset_id where c.company_id = p_company), '[]'),
    'years', coalesce((select jsonb_agg(jsonb_build_object('year', y.year, 'status', y.status) order by y.year) from erp.fiscal_years y where y.company_id = p_company), '[]'),
    'stock_method', (select erp.stock_method(p_company, max(y.year)) from erp.fiscal_years y where y.company_id = p_company and y.status = 'open'
                     having exists (select 1 from erp.stock_settings s where s.company_id = p_company))) end;
$function$
;
