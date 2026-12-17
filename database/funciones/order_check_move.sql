-- =====================================================================
-- erp.order_check_move · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_check_move(p_order erp.work_orders, p_date date)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_fy erp.fiscal_years;
begin
  if p_order.status <> 'open' then raise exception 'Order % is already closed (finished or delivered): it does not take more costs', p_order.code; end if;
  if p_date is null then raise exception 'Choose the date'; end if;
  if p_date < p_order.start_date then raise exception 'Order % starts on %', p_order.code, p_order.start_date; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_order.company_id and p_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', p_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if erp.order_month_closed(p_order.company_id, p_date) then
    raise exception 'The order month of %/% (or a later one) is closed: reopen it first', lpad(extract(month from p_date)::text, 2, '0'), extract(year from p_date);
  end if;
end $function$
;
