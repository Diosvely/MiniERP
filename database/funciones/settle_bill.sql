-- =====================================================================
-- erp.settle_bill · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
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
  v_root text;
  v_from text;
  v_cash erp.gl_accounts;
  v_fee  numeric := round(coalesce(p_fee, 0), 2);
  v_lbl  text;
  v_pn   text;
  v_lines jsonb;
  v_e    record;
begin
  v := erp.open_bill(p_bill, p_date);
  if v.status not in ('portfolio', 'collection') then raise exception 'This bill is not pending (status %)', v.status; end if;
  if v_fee < 0 or v_fee >= v.amount then raise exception 'The bank fee must be between 0 and the bill amount'; end if;
  select erp.bill_root(v.direction, bp.partner_type), bp.name into v_root, v_pn from erp.business_partners bp where bp.id = v.partner_id;
  v_lbl := erp.bill_label(v.instrument, v.bill_no);
  if v.status = 'collection' then
    select g.* into v_cash from erp.bill_remittances r join erp.gl_accounts g on g.id = r.bank_account_id where r.id = v.remittance_id;
  else
    v_cash := erp.bill_cash(v.company_id, p_cash_account_no);
  end if;
  v_from := v.status;

  if v.direction = 'receivable' then
    v_lines := jsonb_build_array(
      jsonb_build_object('a', v_cash.id, 'd', v.amount - v_fee),
      jsonb_build_object('a', erp.adjust_account(v.company_id, '626', 'Servicios bancarios y similares'), 'd', v_fee),
      jsonb_build_object('a', erp.bill_account(v.company_id, v_root, v_from), 'c', v.amount, 'p', v.partner_id));
  else
    v_lines := jsonb_build_array(
      jsonb_build_object('a', erp.bill_account(v.company_id, v_root, 'portfolio'), 'd', v.amount, 'p', v.partner_id),
      jsonb_build_object('a', erp.adjust_account(v.company_id, '626', 'Servicios bancarios y similares'), 'd', v_fee),
      jsonb_build_object('a', v_cash.id, 'c', v.amount + v_fee));
  end if;
  select * into v_e from erp.bill_post(v.company_id, p_date,
    case v.direction when 'receivable' then 'Cobro ' else 'Pago ' end || v_lbl || ' · ' || v_pn, v.bill_no, v_lines);

  update erp.bills set status = 'paid' where id = v.id;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, fee, cash_account_id)
  values (v.id, v.company_id, case v.direction when 'receivable' then 'collect' else 'pay' end, p_date, v_from, 'paid',
          v_e.entry_id, v_fee, v_cash.id);
  return v_e.entry_no;
end $function$
;
