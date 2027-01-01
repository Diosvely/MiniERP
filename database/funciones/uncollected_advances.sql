-- =====================================================================
-- erp.uncollected_advances · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.uncollected_advances(p_company uuid, p_invoices uuid[])
 RETURNS TABLE(invoice_id uuid, invoice_no text, pending numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select o.invoice_id, coalesce(o.external_document_no, o.invoice_no), o.pending
  from erp.open_items(p_company, '9999-12-31') o join erp.invoices i on i.id = o.invoice_id
  where erp.can_read(p_company) and o.invoice_id = any (p_invoices) and i.is_advance and o.pending > 0 order by 2;
$function$
;
