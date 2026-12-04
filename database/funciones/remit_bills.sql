-- =====================================================================
-- erp.remit_bills · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.remit_bills(p_company uuid, p_bank_account_no text, p_date date, p_bills uuid[], p_description text DEFAULT NULL::text)
 RETURNS TABLE(remittance_id uuid, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_bank  erp.gl_accounts;
  v_lines jsonb := '[]';
  v_b     record;
  v_n     int := 0;
  v_total numeric := 0;
  v_e     record;
  v_rem   uuid;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to register bills in this company'; end if;
  if p_date is null then raise exception 'The date is required'; end if;
  v_bank := erp.bill_cash(p_company, p_bank_account_no);
  if left(v_bank.account_no, 3) <> '572' then raise exception 'A remittance goes to a bank account (572)'; end if;
  if coalesce(cardinality(p_bills), 0) = 0 then raise exception 'Choose at least one bill'; end if;

  for v_b in
    select b.*, bp.partner_type, erp.bill_last_event(b.id) as last
    from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
    where b.id = any (p_bills) for update of b
  loop
    if v_b.company_id <> p_company or v_b.direction <> 'receivable' or v_b.status <> 'portfolio' then
      raise exception 'Only receivable bills in portfolio can be remitted (%)', v_b.bill_no;
    end if;
    if p_date < (v_b.last).event_date then
      raise exception 'The date cannot be earlier than the last step of the bill (%)', (v_b.last).event_date;
    end if;
    v_n := v_n + 1; v_total := v_total + v_b.amount;
    v_lines := v_lines
      || jsonb_build_object('a', erp.bill_account(p_company, erp.bill_root('receivable', v_b.partner_type), 'collection'),
                            'd', v_b.amount, 'p', v_b.partner_id)
      || jsonb_build_object('a', erp.bill_account(p_company, erp.bill_root('receivable', v_b.partner_type), 'portfolio'),
                            'c', v_b.amount, 'p', v_b.partner_id);
  end loop;
  if v_n <> cardinality(array(select distinct unnest(p_bills))) then raise exception 'Bill not found (or no permission)'; end if;

  select * into v_e from erp.bill_post(p_company, p_date,
    coalesce(nullif(btrim(p_description), ''), 'Remesa al cobro · ' || v_n || ' efectos · ' || v_bank.name), 'REMESA', v_lines);
  insert into erp.bill_remittances (company_id, bank_account_id, remit_date, entry_id, description)
  values (p_company, v_bank.id, p_date, v_e.entry_id, nullif(btrim(p_description), ''))
  returning id into v_rem;
  update erp.bills set status = 'collection', remittance_id = v_rem where id = any (p_bills);
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, cash_account_id)
  select b.id, p_company, 'remit', p_date, 'portfolio', 'collection', v_e.entry_id, v_bank.id from erp.bills b where b.id = any (p_bills);

  remittance_id := v_rem; entry_no := v_e.entry_no;
  return next;
end $function$
;
