-- =====================================================================
-- erp.open_bill · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.open_bill(p_bill uuid, p_date date)
 RETURNS erp.bills
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.bills; v_last erp.bill_events;
begin
  select * into v from erp.bills where id = p_bill for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Bill not found (or no permission)'; end if;
  if p_date is null then raise exception 'The date is required'; end if;
  v_last := erp.bill_last_event(v.id);
  if p_date < coalesce(v_last.event_date, v.issue_date) then
    raise exception 'The date cannot be earlier than the last step of the bill (%)', coalesce(v_last.event_date, v.issue_date);
  end if;
  return v;
end $function$
;
