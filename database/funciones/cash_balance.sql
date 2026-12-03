-- =====================================================================
-- erp.cash_balance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances   →   la vigente es la de 0103_treasury_accounts_transfers_advances
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cash_balance(p_account uuid, p_date date)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce(sum(jl.debit - jl.credit), 0)
  from erp.journal_lines jl
  join erp.journal_entries e on e.id = jl.entry_id
  join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where jl.gl_account_id = p_account and erp.can_read(g.company_id)
    and e.status = 'posted' and e.entry_type <> 'closing' and e.posting_date <= p_date
    and p_date between fy.starting_date and fy.ending_date;
$function$
;
