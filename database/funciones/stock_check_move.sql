-- =====================================================================
-- erp.stock_check_move · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex   →   la vigente es la de 0120_stock_kardex
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_check_move(p_company uuid, p_material uuid, p_date date)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_start date; v_last date; v_fy erp.fiscal_years;
begin
  select start_date into v_start from erp.stock_settings where company_id = p_company;
  if v_start is null then raise exception 'The warehouse is not active in this company'; end if;
  if p_date is null then raise exception 'Choose the date'; end if;
  if p_date < v_start then raise exception 'The warehouse starts on %: no moves before that day', v_start; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', p_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if exists (select 1 from erp.stock_months sm where sm.company_id = p_company and sm.status = 'closed'
             and (sm.year, sm.month) >= (extract(year from p_date)::int, extract(month from p_date)::int)) then
    raise exception 'The warehouse of %/% (or a later month) is closed: reopen it to add moves',
      lpad(extract(month from p_date)::text, 2, '0'), extract(year from p_date);
  end if;
  select max(move_date) into v_last from erp.stock_moves where material_id = p_material;
  if v_last > p_date then
    raise exception 'The kardex goes in date order: the last move of this material is on %', v_last;
  end if;
end $function$
;
