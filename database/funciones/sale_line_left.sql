-- =====================================================================
-- erp.sale_line_left · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0165_assets_by_invoice_line   →   la vigente es la de 0165_assets_by_invoice_line
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.sale_line_left(p_invoice uuid, p_line integer)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select l.amount * l.sign + coalesce((select sum(k.amount * k.sign) from erp.invoice_lines k join erp.invoices c on c.id = k.invoice_id
           where c.corrected_invoice_id = l.invoice_id and c.document_kind = 'credit_memo' and k.gl_account_id = l.gl_account_id
             and (k.corrected_line_no = l.line_no or (k.corrected_line_no is null and (select count(*) from erp.invoice_lines z where z.invoice_id = l.invoice_id and z.gl_account_id = l.gl_account_id) = 1))), 0)
  from erp.invoice_lines l where l.invoice_id = p_invoice and l.line_no = p_line;
$function$
;
