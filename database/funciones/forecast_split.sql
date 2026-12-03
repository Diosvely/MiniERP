-- =====================================================================
-- erp.forecast_split · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0104_treasury_forecast   →   la vigente es la de 0104_treasury_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_split(p_company uuid, p_prefix text, p_date date, p_from date, OUT older numeric, OUT recent numeric)
 RETURNS record
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with m as (
    select coalesce(sum(jl.credit - jl.debit), 0) as b,
           coalesce(sum(jl.credit) filter (where e.posting_date >= p_from), 0) as r
    from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
    join erp.gl_accounts g on g.id = jl.gl_account_id join erp.fiscal_years fy on fy.id = e.fiscal_year_id
    where g.company_id = p_company and g.account_no like p_prefix || '%' and e.status = 'posted'
      and e.posting_date <= p_date and p_date between fy.starting_date and fy.ending_date)
  select greatest(0, b - least(greatest(b, 0), r)), least(greatest(b, 0), r) from m;
$function$
;
