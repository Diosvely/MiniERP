-- =====================================================================
-- erp.advisory_kpis · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.advisory_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare s jsonb; t jsonb; v_to date; v_fy uuid; v_wip numeric; v_income numeric; v_bill numeric;
begin
  if not erp.can_read(p_company) then return null; end if;
  s := erp.service_profitability(p_company, p_year, p_month); t := s->'totals';
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  select id into v_fy from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date;
  select coalesce(sum(erp.account_balance_in_year(a.id, v_fy, v_to)), 0) into v_wip
  from (select asset_account_id as id from erp.service_jobs where company_id = p_company and asset_account_id is not null) a;
  v_income := (t->>'income')::numeric; v_bill := (t->>'billable')::numeric;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', extract(day from v_to)::int, 'template', 'advisory', 'counted', true,
    'facts', jsonb_build_object('income', v_income, 'result', t->'result', 'margin', t->'margin', 'idle', t->'idle', 'idle_share', t->'idle_share', 'others', t->'others', 'missing_cost', t->'missing_cost',
      'grades', s->'grades', 'jobs', s->'jobs', 'totals', t),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'utilization', 'unit', 'pct', 'value', t->'utilization', 'parts', jsonb_build_object('billable', v_bill, 'available', t->'available')),
      jsonb_build_object('code', 'realization', 'unit', 'pct', 'value', t->'realization', 'parts', jsonb_build_object('income', v_income, 'standard', t->'standard')),
      jsonb_build_object('code', 'income_hour', 'unit', 'eur', 'value', case when v_bill > 0 then round(v_income / v_bill, 2) end, 'parts', jsonb_build_object('income', v_income, 'billable', v_bill)),
      jsonb_build_object('code', 'retainer_share', 'unit', 'pct', 'value', case when v_income > 0 then round((t->>'retainers')::numeric / v_income * 100, 2) end,
        'parts', jsonb_build_object('retainers', t->'retainers', 'income', v_income)),
      jsonb_build_object('code', 'job_margin', 'unit', 'pct', 'value', t->'margin_pct', 'parts', jsonb_build_object('margin', t->'margin', 'income', v_income)),
      jsonb_build_object('code', 'idle_cost', 'unit', 'eur', 'value', t->'idle', 'parts', jsonb_build_object('cost', t->'operating_cost', 'used', t->'cost')),
      jsonb_build_object('code', 'wip', 'unit', 'eur', 'value', v_wip, 'parts', '{}'::jsonb)));
end $function$
;
