-- =====================================================================
-- erp.withholding_manual · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.withholding_manual(p_company uuid, p_from date, p_to date)
 RETURNS TABLE(entries integer, amount numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select count(distinct e.id)::int, coalesce(sum(l.credit - l.debit), 0)
  from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id join erp.journal_entries e on e.id = l.entry_id
  where g.company_id = p_company and g.account_no like '4751%' and g.account_no not like '47512%' and l.credit > 0
    and e.status = 'posted' and e.entry_type not in ('opening', 'closing') and e.posting_date between p_from and p_to and e.reversal_of is null and e.reversed_by is null
    and not exists (select 1 from erp.invoices i where i.entry_id = e.id) and not exists (select 1 from erp.payroll_runs r where r.entry_id = e.id);
$function$
;
