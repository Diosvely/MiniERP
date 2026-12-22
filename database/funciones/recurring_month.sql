-- =====================================================================
-- erp.recurring_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recurring_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_rows jsonb; v_t jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'customer', b.name, 'partner_id', b.id, 'description', r.description, 'account_no', g.account_no, 'job', j.name, 'job_en', j.name_en,
      'amount', r.amount, 'tax_code', r.tax_code, 'withholding_code', r.withholding_code, 'day', r.day, 'start_date', r.start_date, 'end_date', r.end_date, 'date', d.invoice_date,
      'invoice_no', i.invoice_no) order by j.sort nulls last, b.name, r.id), '[]'::jsonb),
    jsonb_build_object('count', count(*), 'done', count(d.invoice_id), 'amount', coalesce(sum(r.amount), 0), 'pending', coalesce(sum(r.amount) filter (where d.invoice_id is null), 0))
  into v_rows, v_t
  from erp.recurring_due(p_company, p_year, p_month) d join erp.recurring_invoices r on r.id = d.recurring_id join erp.business_partners b on b.id = r.partner_id
  join erp.gl_accounts g on g.id = r.gl_account_id left join erp.service_jobs j on j.id = r.job_id left join erp.invoices i on i.id = d.invoice_id;
  return jsonb_build_object('year', p_year, 'month', p_month, 'rows', v_rows, 'totals', v_t, 'any', exists (select 1 from erp.recurring_invoices where company_id = p_company),
    'jobs', (select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'code', j.code, 'name', j.name, 'name_en', j.name_en, 'partner_id', j.partner_id, 'tax_code', j.tax_code) order by j.sort, j.code), '[]'::jsonb)
      from erp.service_jobs j where j.company_id = p_company and j.kind in ('retainer', 'other') and j.status = 'open'));
end $function$
;
