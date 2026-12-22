-- =====================================================================
-- erp.budget_opening · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_opening(p_company uuid, p_year integer)
 RETURNS TABLE(item text, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with b as (
    select g.id, g.account_no as a, sum(l.debit - l.credit) as v
    from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where j.company_id = p_company and j.status = 'posted' and j.posting_date <= make_date(p_year - 1, 12, 31)
      and not exists (select 1 from erp.year_closings c where c.closing_entry_id = coalesce(j.reversal_of, j.id) or c.opening_entry_id = coalesce(j.reversal_of, j.id))
      and j.posting_date >= coalesce((select max(o.posting_date) from erp.journal_entries o where o.company_id = p_company and o.status = 'posted' and o.entry_type = 'opening'
          and o.posting_date <= make_date(p_year - 1, 12, 31)
          and not exists (select 1 from erp.year_closings c where c.opening_entry_id = o.id)), '0001-01-01')
    group by g.id, g.account_no having sum(l.debit - l.credit) <> 0),
  m as (
    select case
      when b.a ~ '^57' then 'cash'
      when b.a ~ '^(1[0-3]|[67])' then 'equity'
      when exists (select 1 from erp.retention_accounts r where r.account_id = b.id) then case when b.a like '43%' then 'retentions_in' else 'retentions_out' end
      when exists (select 1 from erp.contracts c where b.id in (c.asset_account_id, c.liability_account_id)) then 'contracts'
      when exists (select 1 from erp.contracts c where b.id = c.provision_account_id) or b.a ~ '^14' then 'provision'
      when b.a ~ '^4999' then 'refund_liability'
      when b.a ~ '^438' then 'deposits'
      when b.a ~ '^2' then 'fixed_assets'
      when b.a ~ '^3' then 'stock'
      when b.a ~ '^(43|44|490)' then 'customers'
      when b.a ~ '^40' then 'suppliers'
      when b.a ~ '^41' then 'creditors'
      when b.a ~ '^(460|465)' then 'staff'
      when b.a ~ '^47[16]' then 'social_security'
      when b.a ~ '^4751' then 'tax_irpf'
      when b.a ~ '^(4700|4750|472|477)' then 'tax_igic'
      when b.a ~ '^(4752|4709|473)' then 'corporate_tax'
      when b.a ~ '^(1[5-8]|5[0-2])' then 'loans'
      else 'other' end as item, b.v from b)
  select m.item, sum(m.v) from m group by m.item;
$function$
;
