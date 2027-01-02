-- =====================================================================
-- erp.advance_pending_fc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.advance_pending_fc(p_invoice uuid, p_date date DEFAULT NULL::date)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select (case when i.total_tax = 0 and i.total_surcharge = 0 then i.total_amount_fc
               else (select sum(coalesce(l.amount_fc, round(l.amount * i.fx_rate, 2))) from erp.invoice_lines l where l.invoice_id = i.id) end)
       + coalesce((select sum(l.sign * coalesce(l.amount_fc, round(l.amount * f.fx_rate, 2))) from erp.invoice_lines l join erp.invoices f on f.id = l.invoice_id
                   where l.advance_invoice_id = i.id and (p_date is null or f.posting_date <= p_date)), 0)
       - coalesce((select sum(coalesce(l.amount_fc, round(l.amount * c.fx_rate, 2))) from erp.invoice_lines l join erp.invoices c on c.id = l.invoice_id
                   where c.corrected_invoice_id = i.id and c.document_kind = 'credit_memo' and (p_date is null or c.posting_date <= p_date)), 0)
  from erp.invoices i where i.id = p_invoice and i.currency_code <> 'EUR';
$function$
;
