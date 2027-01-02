-- =====================================================================
-- erp.withholding_detail · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.withholding_detail(p_company uuid, p_year integer, p_quarter integer)
 RETURNS TABLE(side text, form text, withholding_code text, rate_pct numeric, source text, doc_id uuid, doc_no text, entry_no integer, doc_date date, event_date date, basis text, recipient_key text, tax_id text, recipient text, recipients integer, unknown_legal_form boolean, base numeric, amount numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select x.side, x.form, x.withholding_code, x.rate_pct, x.source, x.doc_id, x.doc_no, je.entry_no, x.doc_date, x.event_date, x.basis,
         case when x.source = 'payroll' then null else min(x.recipient_key) end, min(x.tax_id), case when x.source = 'payroll' then null else min(x.recipient) end, count(distinct x.recipient_key)::int,
         x.basis = 'accrual' and bool_or((select bp.legal_form from erp.business_partners bp where bp.id = x.recipient_id) is null), sum(x.base), sum(x.amount)
  from erp.withholding_events(p_company) x join erp.journal_entries je on je.id = x.entry_id
  where x.event_date between erp.quarter_start(p_year, p_quarter) and erp.quarter_end(p_year, p_quarter)
  group by x.side, x.form, x.withholding_code, x.rate_pct, x.source, x.doc_id, x.doc_no, je.entry_no, x.doc_date, x.event_date, x.basis
  order by x.side desc, x.event_date, x.doc_no;
$function$
;
