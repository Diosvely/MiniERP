-- =====================================================================
-- erp.form_349_ops · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.form_349_ops(p_company uuid)
 RETURNS TABLE(partner_id uuid, op_key text, amount numeric, op_date date, original_date date)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with l as materialized (select * from erp.intra_eu_lines(p_company))
  select l.partner_id, l.op_key, l.amount, l.posting_date,
         (select min(o.posting_date) from l o where o.invoice_id = l.corrected_invoice_id and o.op_key = l.op_key)
  from l;
$function$
;
