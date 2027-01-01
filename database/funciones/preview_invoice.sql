-- =====================================================================
-- erp.preview_invoice · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0011_invoices 0130_foreign_currency 0137_errors_estimates_related 0158_operation_date   →   la vigente es la de 0158_operation_date
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.preview_invoice(p jsonb)
 RETURNS TABLE(line_no integer, account_no text, account_name text, debit numeric, credit numeric, tax_code text, tax_base numeric, line_role text)
 LANGUAGE sql
AS $function$
  select e.line_no, e.account_no, e.account_name, e.debit, e.credit,
         case when e.line_role = 'base' then null else e.tax_code end, e.tax_base, e.line_role
  from erp.invoice_entry_lines(erp.fx_invoice_payload(erp.related_invoice_payload(erp.operation_invoice_payload(p)))) e
  order by e.line_no nulls last;
$function$
;
