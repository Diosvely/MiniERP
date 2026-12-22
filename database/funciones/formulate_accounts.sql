-- =====================================================================
-- erp.formulate_accounts · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.formulate_accounts(p_company uuid, p_year integer, p_date date)
 RETURNS date
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_fy erp.fiscal_years; v_max date;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'Fiscal year % does not exist', p_year; end if;
  if exists (select 1 from erp.accounts_formulations where company_id = p_company and year = p_year) then
    raise exception 'The annual accounts of % are already formulated', p_year;
  end if;
  v_max := erp.formulation_limit(p_company, p_year);
  if p_date is null or p_date <= v_fy.ending_date or p_date > v_max then
    raise exception 'The annual accounts are formulated between % and % (art. 253 LSC)', v_fy.ending_date + 1, v_max;
  end if;
  if exists (select 1 from erp.subsequent_events e where e.company_id = p_company and e.year = p_year and e.status = 'active' and e.event_date > p_date) then
    raise exception 'There is a subsequent event after %: choose a later date', p_date;
  end if;
  insert into erp.accounts_formulations (company_id, year, formulated_on) values (p_company, p_year, p_date);
  return p_date;
end $function$
;
