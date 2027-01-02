-- =====================================================================
-- erp.fx_advance_shares · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_advance_shares(p_company uuid)
 RETURNS TABLE(invoice_id uuid, account_no text, share numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select i.id, (select g.account_no from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.invoice_id = i.id order by l.line_no limit 1),
         coalesce(i.total_base / nullif(i.total_amount, 0) * least(1, greatest(0, erp.advance_pending_fc(i.id))
           / nullif((select sum(coalesce(l.amount_fc, round(l.amount * i.fx_rate, 2))) from erp.invoice_lines l where l.invoice_id = i.id), 0)), 0)
  from erp.invoices i where i.company_id = p_company and i.is_advance and i.document_kind = 'invoice' and i.currency_code <> 'EUR' and erp.can_read(p_company);
$function$
;
