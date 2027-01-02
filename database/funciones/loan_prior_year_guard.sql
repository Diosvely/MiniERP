-- =====================================================================
-- erp.loan_prior_year_guard · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.loan_prior_year_guard(p_loan uuid, p_date date)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare l erp.loans; f record; x jsonb;
begin
  select * into l from erp.loans where id = p_loan;
  for f in select y.year, y.ending_date from erp.fiscal_years y where y.company_id = l.company_id and y.status = 'open' and y.ending_date < p_date and y.ending_date >= l.start_date order by y.year loop
    select q into x from jsonb_array_elements(erp.loan_year_end_preview(l.company_id, f.ending_date)->'loans') q where (q->>'loan_id')::uuid = l.id;
    if x->>'later' is null and ((x->>'accrual')::numeric <> 0 or (x->>'reclassification')::numeric <> 0) then
      raise exception 'Post the year end of % at % before an instalment of the next year', l.code, f.ending_date;
    end if;
  end loop;
end $function$
;
