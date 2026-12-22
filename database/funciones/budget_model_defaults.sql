-- =====================================================================
-- erp.budget_model_defaults · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_model_defaults(p_company uuid, p_year integer, p_engine text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare h jsonb; v_not text; v_tax numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_engine is null or p_engine not in ('factory', 'retail', 'online', 'hotel', 'services', 'construction') then raise exception 'Unknown budget engine: %', coalesce(p_engine, '—'); end if;
  if p_engine = 'factory' then return '{}'; end if;
  v_not := case p_engine when 'retail' then '^626' when 'online' then '^(623|624|626)' when 'hotel' then '^623' else '^$' end;
  v_tax := case when exists (select 1 from erp.gl_accounts where company_id = p_company and account_no ~ '^47[27]' and name ilike '%IGIC%') then 7 else 21 end;
  select jsonb_build_object('tax_rate', 25, 'payroll', jsonb_build_object('ss_share', 24, 'worker', 6.35, 'irpf', 15),
    'fixed', coalesce(jsonb_agg(jsonb_build_object('name', q.name, 'kind', q.kind, 'amount', q.v, 'per', 'year', 'growth', 0, 'tax', case when q.kind = 'cost' and q.a !~ '^(625|626|63|66)' then v_tax else 0 end) order by q.a), '[]')) into h
  from (select min(g.account_no) as a, case when g.account_no ~ '^64' then 'payroll' when g.account_no ~ '^68' then 'depreciation' else 'cost' end as kind,
               case when g.account_no ~ '^64' then 'Personal' when g.account_no ~ '^68' then 'Amortización' else g.name end as name, sum(l.debit - l.credit) as v
        from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
        where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between make_date(p_year - 1, 1, 1) and make_date(p_year - 1, 12, 31)
          and not erp.is_year_closing_entry(j.id) and g.account_no ~ '^(62|631|64|66|68)' and g.account_no !~ v_not
          and not exists (select 1 from erp.account_departments ad join erp.contracts c on c.department_id = ad.department_id where ad.gl_account_id = g.id and p_engine = 'construction')
        group by 2, 3 having sum(l.debit - l.credit) > 0) q;
  return h || case p_engine
    when 'retail' then jsonb_build_object('growth', 0, 'card_share', 65, 'card_fee', 0.4, 'invoice_days', '[15]'::jsonb, 'families',
      (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'shrinkage', 0) order by sort), '[]') from erp.goods_families where company_id = p_company))
    when 'online' then jsonb_build_object('price', 0, 'cost', 0, 'resale', 75, 'tax', v_tax, 'ship_cost', 0, 'ship_taxed', 0, 'purchase_day', 15, 'purchase_days', 30, 'channels',
      (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'kind', 'own', 'growth', 0, 'returns', 0, 'taxed', 100, 'returns_taxed', 100, 'shipping', 0, 'fee_pct', 0, 'fee_fixed', 0) order by sort), '[]') from erp.goods_families where company_id = p_company))
    when 'hotel' then jsonb_build_object('occupancy', 0, 'adr', 0, 'fb', 0, 'fb_cost', 30, 'commission', 0, 'amenities', 0, 'credit_share', 0, 'credit_days', 60, 'deposits', 0, 'tax', v_tax, 'food_tax', 3, 'food_day', 31, 'food_days', 30)
    when 'services' then jsonb_build_object('hours', 0, 'rate', 0, 'realization', 100, 'tax', v_tax, 'fee_days', 30, 'hour_days', 30, 'outlays', 0, 'outlay_days', 30, 'fees',
      (select coalesce(jsonb_agg(jsonb_build_object('code', j.code, 'name', j.name, 'growth', 0) order by j.code), '[]') from erp.service_jobs j where j.company_id = p_company and exists (select 1 from erp.recurring_invoices r where r.job_id = j.id)))
    else jsonb_build_object('collect_days', 60, 'retention', 5, 'sub_retention', 5, 'materials_day', 15, 'materials_days', 30, 'sub_day', 31, 'sub_days', 30, 'tax', v_tax, 'new_contracts', '[]'::jsonb) end;
end $function$
;
