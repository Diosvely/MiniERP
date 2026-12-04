-- =====================================================================
-- erp.undo_bill_step · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.undo_bill_step(p_bill uuid, p_date date DEFAULT NULL::date, p_reason text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v erp.bills; v_last erp.bill_events; v_date date; v_no int;
begin
  select * into v from erp.bills where id = p_bill for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Bill not found (or no permission)'; end if;
  if v.status = 'cancelled' then raise exception 'This bill is already cancelled'; end if;
  v_last := erp.bill_last_event(v.id);
  if v_last.event in ('remit', 'discount') then raise exception 'This bill is in a remittance: undo the remittance'; end if;
  v_date := coalesce(p_date, v_last.event_date);

  perform set_config('erp.bill_engine', 'on', true);
  if v_last.event in ('accept', 'factor') then
    perform set_config('erp.payment_engine', 'on', true);
    v_no := erp.cancel_payment(v.payment_id, v_date, coalesce(nullif(btrim(p_reason), ''), 'Efecto anulado'));
    perform set_config('erp.payment_engine', 'off', true);
    update erp.bills set status = 'cancelled' where id = v.id;
    if v_last.event = 'factor' then                       -- 0107 · la operación de factoring queda deshecha
      update erp.bill_remittances set cancelled_on = v_date,
             cancel_entry_id = (select reversed_by from erp.journal_entries where id = v_last.entry_id)
      where id = v.remittance_id;
    end if;
  else
    v_no := erp.reverse_entry(v_last.entry_id, v_date, coalesce(nullif(btrim(p_reason), ''), 'Paso del efecto deshecho'));
    update erp.bills set status = v_last.from_status,
                         expenses = case when v_last.event = 'unpaid' then 0 else expenses end
    where id = v.id;
  end if;
  perform set_config('erp.bill_engine', 'off', true);
  update erp.bill_events set undone_on = v_date,
         undo_entry_id = (select reversed_by from erp.journal_entries where id = v_last.entry_id)
  where id = v_last.id;
  return v_no;
end $function$
;
