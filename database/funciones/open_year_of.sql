-- =====================================================================
-- erp.open_year_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.open_year_of(p_company uuid, p_date date)
 RETURNS erp.fiscal_years
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.fiscal_years;
begin
  select * into v from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', p_date; end if;
  if v.status <> 'open' then raise exception 'Fiscal year % is closed', v.year; end if;
  return v;
end $function$
;
