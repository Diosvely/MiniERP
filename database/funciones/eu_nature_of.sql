-- =====================================================================
-- erp.eu_nature_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.eu_nature_of(p_invoice uuid, p_code text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with n as (
    select case when i.id = p_invoice then 1 else 2 end as o, erp.eu_nature(i.invoice_type, g.account_no, coalesce(i.advance_for, a.advance_for)) as nature
    from erp.invoices i
    join erp.invoice_lines l on l.invoice_id = i.id and l.tax_code = p_code
    join erp.gl_accounts g on g.id = l.gl_account_id
    left join erp.invoices a on a.id = l.advance_invoice_id
    where i.id = p_invoice or i.id = (select c.corrected_invoice_id from erp.invoices c where c.id = p_invoice)),
  u as (select o, min(nature) as nature from n where nature is not null group by o having count(distinct nature) = 1)
  select coalesce((select u.nature from u order by u.o limit 1), 'goods');
$function$
;
