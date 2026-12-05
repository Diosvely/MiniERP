-- =====================================================================
-- erp.memory_moves · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0110_annual_report_notes   →   la vigente es la de 0110_annual_report_notes
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.memory_moves(p_company uuid, p_year integer, p_prefixes text[])
 RETURNS TABLE(prefix text, opening numeric, debit numeric, credit numeric, closing numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select p.prefix,
         coalesce(sum(l.debit - l.credit) filter (where e.entry_type = 'opening'), 0),
         coalesce(sum(l.debit) filter (where e.entry_type = 'normal'), 0),
         coalesce(sum(l.credit) filter (where e.entry_type = 'normal'), 0),
         coalesce(sum(l.debit - l.credit), 0)
  from unnest(p_prefixes) p(prefix)
  left join erp.gl_accounts g on g.company_id = p_company and g.account_no like p.prefix || '%'
  left join erp.journal_lines l on l.gl_account_id = g.id and l.company_id = p_company
  left join erp.journal_entries e on e.id = l.entry_id and e.status = 'posted' and e.entry_type in ('opening', 'normal')
       and e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
  where erp.can_report(p_company) and (l.id is null or e.id is not null)
  group by p.prefix;
$function$
;
