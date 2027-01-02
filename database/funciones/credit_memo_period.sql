-- =====================================================================
-- erp.credit_memo_period · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0161_tax_year_end   →   la vigente es la de 0161_tax_year_end
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.credit_memo_period(p_company uuid, p_cause text, p_received date, p_posting date, p_corrected uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('rule', r.rule, 'due_year', extract(year from d.due)::int, 'due_quarter', extract(quarter from d.due)::int,
    'posting_year', extract(year from p_posting)::int, 'posting_quarter', extract(quarter from p_posting)::int,
    'ok', date_trunc('quarter', d.due) = date_trunc('quarter', p_posting),
    'settled', exists (select 1 from erp.tax_settlements s where s.company_id = p_company and s.tax_type = erp.company_tax_type(p_company) and s.status = 'posted' and d.due <= s.period_end))
  from (select case when p_cause in ('return_discount', 'bad_debt', 'law_error') then 'reception' when p_cause = 'insolvency' then 'origin' when p_cause = 'other' then 'amend' end as rule) r
  cross join lateral (select case when r.rule = 'reception' then p_received
                                  else (select i.posting_date from erp.invoices i where i.id = p_corrected and i.company_id = p_company) end as due) d
  where erp.can_read(p_company) and r.rule is not null;
$function$
;
