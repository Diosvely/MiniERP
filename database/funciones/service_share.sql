-- =====================================================================
-- erp.service_share · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.service_share(p_invoice uuid, p_code text)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when coalesce(sum(q.amount), 0) = 0 then case erp.eu_nature_of(p_invoice, p_code) when 'services' then 1 else 0 end
              else coalesce(sum(q.amount) filter (where q.nature = 'services'), 0) / sum(q.amount) end
  from (select l.amount, coalesce(erp.eu_nature(i.invoice_type, g.account_no, coalesce(i.advance_for, a.advance_for)), erp.eu_nature_of(p_invoice, p_code)) as nature
        from erp.invoice_lines l join erp.invoices i on i.id = l.invoice_id join erp.gl_accounts g on g.id = l.gl_account_id left join erp.invoices a on a.id = l.advance_invoice_id
        where l.invoice_id = p_invoice and l.tax_code = p_code) q;
$function$
;
