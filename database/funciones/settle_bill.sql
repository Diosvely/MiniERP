-- =====================================================================
-- erp.settle_bill · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.settle_bill(p_bill uuid, p_date date, p_cash_account_no text DEFAULT NULL::text, p_fee numeric DEFAULT 0)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v      erp.bills;
  v_from text;
  v_cash erp.gl_accounts;
  v_fee  numeric := round(coalesce(p_fee, 0), 2);
  v_lbl  text;
  v_pn   text;
  v_lines jsonb;
  v_e    record;
begin
  v := erp.open_bill(p_bill, p_date);
  if v.status not in ('portfolio', 'collection', 'discounted', 'factored') then
    raise exception 'This bill is not pending (status %)', v.status;
  end if;
  if v_fee < 0 or v_fee >= v.amount then raise exception 'The bank fee must be between 0 and the bill amount'; end if;
  select bp.name into v_pn from erp.business_partners bp where bp.id = v.partner_id;
  v_lbl := case v.instrument when 'factoring' then 'factoring ' || v.bill_no else erp.bill_label(v.instrument, v.bill_no) end;
  v_from := v.status;

  if v_from in ('discounted', 'factored') then
    -- El banco ya adelantó el dinero: al vencer, se cancela la deuda con el banco contra el efecto
    if v_fee <> 0 then raise exception 'There is no bank fee when a discounted or factored bill matures'; end if;
    if p_date < v.due_date then raise exception 'A discounted or factored bill is settled from its due date (%)', v.due_date; end if;
    select g.* into v_cash from erp.bill_remittances r join erp.gl_accounts g on g.id = r.bank_account_id where r.id = v.remittance_id;
    v_lines := jsonb_build_array(
      jsonb_build_object('a', erp.bill_bank_account(v.company_id, case v_from when 'discounted' then 'discount' else 'factoring' end, 'debt'), 'd', v.amount),
      jsonb_build_object('a', erp.bill_state_account(v, v_from), 'c', v.amount, 'p', v.partner_id));
  else
    if v.status = 'collection' then
      select g.* into v_cash from erp.bill_remittances r join erp.gl_accounts g on g.id = r.bank_account_id where r.id = v.remittance_id;
    else
      v_cash := erp.bill_cash(v.company_id, p_cash_account_no);
    end if;
    if v.direction = 'receivable' then
      v_lines := jsonb_build_array(
        jsonb_build_object('a', v_cash.id, 'd', v.amount - v_fee),
        jsonb_build_object('a', erp.bill_bank_account(v.company_id, null, 'fee'), 'd', v_fee),
        jsonb_build_object('a', erp.bill_state_account(v, v_from), 'c', v.amount, 'p', v.partner_id));
    else
      v_lines := jsonb_build_array(
        jsonb_build_object('a', erp.bill_state_account(v, 'portfolio'), 'd', v.amount, 'p', v.partner_id),
        jsonb_build_object('a', erp.bill_bank_account(v.company_id, null, 'fee'), 'd', v_fee),
        jsonb_build_object('a', v_cash.id, 'c', v.amount + v_fee));
    end if;
  end if;
  select * into v_e from erp.bill_post(v.company_id, p_date,
    case when v_from in ('discounted', 'factored') then 'Vencimiento atendido ' when v.direction = 'receivable' then 'Cobro ' else 'Pago ' end
    || v_lbl || ' · ' || v_pn, v.bill_no, v_lines);

  update erp.bills set status = 'paid' where id = v.id;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, fee, cash_account_id)
  values (v.id, v.company_id, case v.direction when 'receivable' then 'collect' else 'pay' end, p_date, v_from, 'paid',
          v_e.entry_id, v_fee, v_cash.id);
  return v_e.entry_no;
end $function$
;
