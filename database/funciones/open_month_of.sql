-- =====================================================================
-- erp.open_month_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.open_month_of(p_company uuid, p_date date)
 RETURNS erp.fiscal_years
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.fiscal_years;
begin
  v := erp.open_year_of(p_company, p_date);
  if (select status from erp.accounting_periods where fiscal_year_id = v.id and p_date between starting_date and ending_date) <> 'open' then
    raise exception 'The month % is closed: reopen it first', to_char(p_date, 'MM/YYYY');
  end if;
  return v;
end $function$
;
