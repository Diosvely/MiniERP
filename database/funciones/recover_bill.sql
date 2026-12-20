-- =====================================================================
-- erp.recover_bill · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio 0127_closing_cleanup   →   la vigente es la de 0127_closing_cleanup
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recover_bill(p_bill uuid, p_date date, p_cash_account_no text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v erp.bills; v_cash erp.gl_accounts; v_pn text; v_e record;
begin
  v := erp.open_bill(p_bill, p_date);
  if v.status <> 'unpaid' then raise exception 'Only unpaid bills can be recovered'; end if;
  v_cash := erp.bill_cash(v.company_id, p_cash_account_no);
  select bp.name into v_pn from erp.business_partners bp where bp.id = v.partner_id;
  select * into v_e from erp.bill_post(v.company_id, p_date,
    'Cobro del impagado ' || case v.instrument when 'factoring' then 'factoring ' || v.bill_no else erp.bill_label(v.instrument, v.bill_no) end
    || ' · ' || v_pn, v.bill_no, jsonb_build_array(
      jsonb_build_object('a', v_cash.id, 'd', v.amount + v.expenses),
      jsonb_build_object('a', erp.bill_unpaid_account(v), 'c', v.amount + v.expenses, 'p', v.partner_id)));
  update erp.bills set status = 'recovered' where id = v.id;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, cash_account_id)
  values (v.id, v.company_id, 'recover', p_date, 'unpaid', 'recovered', v_e.entry_id, v_cash.id);
  return v_e.entry_no;
end $function$
;
