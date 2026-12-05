-- =====================================================================
-- erp.cycle_accounts · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0109_horizontal_cycle_nof   →   la vigente es la de 0109_horizontal_cycle_nof
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cycle_accounts(p_company uuid, p_year integer, p_to date)
 RETURNS TABLE(account_no text, opening numeric, closing numeric, flow numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select g.account_no,
         coalesce(sum(l.debit - l.credit) filter (where e.entry_type = 'opening'), 0),
         coalesce(sum(l.debit - l.credit), 0),
         coalesce(sum(l.debit - l.credit) filter (where e.entry_type = 'normal'), 0)
  from erp.journal_entries e
  join erp.journal_lines l on l.entry_id = e.id and l.company_id = p_company
  join erp.gl_accounts g on g.id = l.gl_account_id
  where e.company_id = p_company and erp.can_report(p_company)
    and e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
    and e.status = 'posted' and e.entry_type in ('opening', 'normal') and e.posting_date <= p_to
  group by g.account_no;
$function$
;
