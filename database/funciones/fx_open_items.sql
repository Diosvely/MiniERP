-- =====================================================================
-- erp.fx_open_items · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_open_items(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text, invoice_date date, is_advance boolean, currency_code text, fx_rate numeric, book_fx_rate numeric, total_fc numeric, paid_fc numeric, pending_fc numeric, pending_eur numeric, last_revaluation date)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with d as (select coalesce(p_date, current_date) as d)
  select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, o.partner_name, i.invoice_date, i.is_advance,
         i.currency_code, i.fx_rate,
         coalesce((select r.new_rate from erp.invoice_fx_revaluations r where r.invoice_id = i.id and r.credit_memo_id is null and r.revaluation_date <= d.d   -- 0167
                   order by r.revaluation_date desc limit 1), i.fx_rate),
         i.total_amount_fc, fc.paid, i.total_amount_fc + fc.credited - fc.paid, o.pending,
         (select max(r.revaluation_date) from erp.invoice_fx_revaluations r where r.invoice_id = i.id and r.credit_memo_id is null and r.revaluation_date <= d.d)
  from erp.invoices i
  cross join d
  join erp.open_items(p_company, (select d from d)) o on o.invoice_id = i.id
  cross join lateral (
    select coalesce((select sum(c.total_amount_fc) from erp.invoices c
                     where c.corrected_invoice_id = i.id and c.posting_date <= d.d), 0) as credited,
           coalesce((select sum(a.amount_fc) from erp.payment_applications a join erp.payments p on p.id = a.payment_id
                     where a.invoice_id = i.id and p.payment_date <= d.d
                       and (p.cancel_entry_id is null
                            or (select ce.posting_date from erp.journal_entries ce where ce.id = p.cancel_entry_id) > d.d)
                       and (a.unapplied_on is null or a.unapplied_on > d.d)), 0) as paid) fc
  where i.company_id = p_company and i.currency_code <> 'EUR' and i.document_kind = 'invoice' and erp.can_read(p_company);
$function$
;
