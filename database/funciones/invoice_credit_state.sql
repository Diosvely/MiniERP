-- =====================================================================
-- erp.invoice_credit_state · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0160_refunds_and_locks   →   la vigente es la de 0160_refunds_and_locks
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.invoice_credit_state(p_invoice uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('base', i.total_base, 'left', i.total_base + coalesce((select sum(c.total_base) from erp.invoices c where c.corrected_invoice_id = i.id), 0),
    'advances', coalesce((select jsonb_agg(to_jsonb(q) order by q.invoice_no) from (
      select il.advance_invoice_id as invoice_id, coalesce(a.external_document_no, a.invoice_no) as invoice_no, min(g.account_no) as account_no, min(il.tax_code) as tax_code,
             -sum(il.sign * il.amount) as pending
      from erp.invoice_lines il join erp.invoices f on f.id = il.invoice_id join erp.invoices a on a.id = il.advance_invoice_id join erp.gl_accounts g on g.id = il.gl_account_id
      where f.id = i.id or f.corrected_invoice_id = i.id group by il.advance_invoice_id, 2 having -sum(il.sign * il.amount) > 0) q), '[]'::jsonb))
  from erp.invoices i where i.id = p_invoice and erp.can_read(i.company_id);
$function$
;
