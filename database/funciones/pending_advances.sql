-- =====================================================================
-- erp.pending_advances · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.pending_advances(p_company uuid, p_partner uuid DEFAULT NULL::uuid, p_type text DEFAULT NULL::text)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, invoice_date date, total_base numeric, tax_code text, pending numeric, account_no text, currency_code text, pending_fc numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, i.invoice_date, i.total_base,
         (select il.tax_code from erp.invoice_lines il where il.invoice_id = i.id order by il.line_no limit 1),
         erp.advance_pending(i.id),
         (select a.account_no from erp.invoice_lines il join erp.gl_accounts a on a.id = il.gl_account_id
          where il.invoice_id = i.id order by il.line_no limit 1),
         i.currency_code, erp.advance_pending_fc(i.id)   -- 0167
  from erp.invoices i
  where i.company_id = p_company and erp.can_read(p_company) and i.is_advance and i.document_kind = 'invoice'
    and (p_partner is null or i.partner_id = p_partner) and (p_type is null or i.invoice_type = p_type)
    and erp.advance_pending(i.id) > 0.005
  order by i.invoice_date, i.invoice_no;
$function$
;
