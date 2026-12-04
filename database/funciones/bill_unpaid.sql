-- =====================================================================
-- erp.bill_unpaid · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_unpaid(p_bill uuid, p_date date, p_fee numeric DEFAULT 0, p_charge boolean DEFAULT false)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v      erp.bills;
  v_pn   text;
  v_fee  numeric := round(coalesce(p_fee, 0), 2);
  v_bank uuid;
  v_debt numeric := 0;
  v_kind text;
  v_e    record;
begin
  v := erp.open_bill(p_bill, p_date);
  if v.direction <> 'receivable' then raise exception 'Only receivable bills can be unpaid'; end if;
  if v.status not in ('portfolio', 'collection', 'discounted', 'factored') then
    raise exception 'This bill is not pending (status %)', v.status;
  end if;
  if p_date < v.due_date then raise exception 'A bill is unpaid only from its due date (%)', v.due_date; end if;
  if v_fee < 0 then raise exception 'The bank fee cannot be negative'; end if;
  if v_fee > 0 and v.status = 'portfolio' then raise exception 'Bank fees only apply to bills sent to the bank'; end if;
  select bp.name into v_pn from erp.business_partners bp where bp.id = v.partner_id;
  select r.bank_account_id into v_bank from erp.bill_remittances r where r.id = v.remittance_id;
  if v.status in ('discounted', 'factored') then
    v_debt := v.amount;                                   -- el banco nos carga lo que adelantó
    v_kind := case v.status when 'discounted' then 'discount' else 'factoring' end;
  end if;

  select * into v_e from erp.bill_post(v.company_id, p_date,
    'Impagado ' || case v.instrument when 'factoring' then 'factoring ' || v.bill_no else erp.bill_label(v.instrument, v.bill_no) end
    || ' · ' || v_pn, v.bill_no, jsonb_build_array(
      jsonb_build_object('a', erp.bill_account(v.company_id, erp.bill_root('receivable', (select partner_type from erp.business_partners where id = v.partner_id)), 'unpaid'),
                         'd', v.amount + case when p_charge then v_fee else 0 end, 'p', v.partner_id),
      jsonb_build_object('a', erp.bill_bank_account(v.company_id, null, 'fee'), 'd', case when p_charge then 0 else v_fee end),
      jsonb_build_object('a', case when v_kind is not null then erp.bill_bank_account(v.company_id, v_kind, 'debt') end, 'd', v_debt),
      jsonb_build_object('a', erp.bill_state_account(v, v.status), 'c', v.amount, 'p', v.partner_id),
      jsonb_build_object('a', v_bank, 'c', v_fee + v_debt)));

  update erp.bills set status = 'unpaid', expenses = case when p_charge then v_fee else 0 end where id = v.id;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, fee, charged, cash_account_id)
  values (v.id, v.company_id, 'unpaid', p_date, v.status, 'unpaid', v_e.entry_id, v_fee, coalesce(p_charge, false) and v_fee > 0, v_bank);
  return v_e.entry_no;
end $function$
;
