-- =====================================================================
-- erp.fx_year_end_items · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_year_end_items(p_company uuid, p_date date)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text, invoice_date date, is_advance boolean, currency_code text, fx_rate numeric, book_fx_rate numeric, total_fc numeric, paid_fc numeric, pending_fc numeric, pending_eur numeric, last_revaluation date)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select o.* from erp.fx_open_items(p_company, p_date) o
  where (o.pending_fc <> 0 or o.pending_eur <> 0)
    and (not (o.is_advance and o.pending_fc > 0) or erp.advance_pending_fc(o.invoice_id, p_date) <= 0
         or exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = o.invoice_id and r.revaluation_date = p_date and r.credit_memo_id is null));
$function$
;
