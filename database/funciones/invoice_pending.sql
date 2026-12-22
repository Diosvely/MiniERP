-- =====================================================================
-- erp.invoice_pending · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0035_payments 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.invoice_pending(p_invoice uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
AS $function$
  select o.pending from erp.invoices i cross join lateral erp.open_items(i.company_id, '9999-12-31') o where i.id = p_invoice and o.invoice_id = i.id;
$function$
;
