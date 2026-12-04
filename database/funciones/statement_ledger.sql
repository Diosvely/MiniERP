-- =====================================================================
-- erp.statement_ledger · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.statement_ledger(p_statement uuid)
 RETURNS TABLE(journal_line_id uuid, posting_date date, entry_no integer, description text, amount numeric, match_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  -- la pareja solo cuenta en su conciliación: una anterior, ya cerrada, sigue viendo el apunte como lo dejó
  select jl.id, e.posting_date, e.entry_no, coalesce(nullif(jl.description, ''), e.description),
         (jl.debit - jl.credit)::numeric, case when bm.statement_id = s.id then m.match_id end
  from erp.bank_statements s
  join erp.journal_lines jl on jl.gl_account_id = s.gl_account_id
  join erp.journal_entries e on e.id = jl.entry_id
  left join erp.bank_match_ledger m on m.journal_line_id = jl.id
  left join erp.bank_matches bm on bm.id = m.match_id
  where s.id = p_statement and erp.can_read(s.company_id)
    and e.status = 'posted' and e.entry_type not in ('closing', 'closing_pl')
    and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
    and e.posting_date <= s.period_to
    and (e.posting_date >= s.period_from
         or (m.match_id is null and exists (select 1 from erp.bank_statements p
                                            where p.gl_account_id = s.gl_account_id and p.id <> s.id
                                              and p.period_to < s.period_from and e.posting_date <= p.period_to
                                              and e.posting_date >= p.period_from))
         or bm.statement_id = s.id)
  order by e.posting_date, e.entry_no, jl.line_no;
$function$
;
