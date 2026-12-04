-- =====================================================================
-- erp.factor_invoices · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.factor_invoices(p jsonb)
 RETURNS TABLE(bill_id uuid, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_no      text := btrim(coalesce(p->>'bill_no', ''));
  v_date    date := (p->>'op_date')::date;
  v_due     date := (p->>'due_date')::date;
  v_rec     boolean := coalesce((p->>'recourse')::boolean, false);
  v_int     numeric := round(coalesce((p->>'interest')::numeric, 0), 2);
  v_fee     numeric := round(coalesce((p->>'fee')::numeric, 0), 2);
  v_partner erp.business_partners;
  v_bank    erp.gl_accounts;
  v_sum     numeric;
  v_docs    text;
  v_desc    text;
  v_lines   jsonb;
  v_e       record;
  v_pay     uuid;
  v_rem     uuid;
  v_bill    uuid;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register bills in this company'; end if;
  if v_no = '' then raise exception 'The bill number is required'; end if;
  if v_date is null or v_due is null then raise exception 'The issue and due dates are required'; end if;
  if v_due < v_date then raise exception 'The due date cannot be earlier than the issue date'; end if;
  if exists (select 1 from erp.bills b where b.company_id = v_company and b.direction = 'receivable' and b.bill_no = v_no
             and b.status <> 'cancelled') then
    raise exception 'There is already a bill with number %', v_no;
  end if;
  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found then raise exception 'Choose the partner of the bill'; end if;
  if v_partner.partner_type <> 'customer' then raise exception 'Factoring is done with customer invoices'; end if;
  v_bank := erp.bill_cash(v_company, p->>'bank_account_no');
  if left(v_bank.account_no, 3) <> '572' then raise exception 'A remittance goes to a bank account (572)'; end if;
  v_sum := erp.check_payment_applications(v_company, v_partner.id, 'collection', p->'applications');
  perform erp.bill_check_settlement(v_sum, v_int, v_fee);

  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id in (select (x->>'invoice_id')::uuid from jsonb_array_elements(p->'applications') x);
  v_desc := coalesce(nullif(btrim(p->>'description'), ''),
    'Factoring ' || case when v_rec then 'con' else 'sin' end || ' recurso ' || v_no || ' · factura ' || v_docs || ' · ' || v_partner.name);

  -- El banco adelanta el nominal menos intereses y comisión
  v_lines := jsonb_build_array(
    jsonb_build_object('a', v_bank.id, 'd', v_sum - v_int - v_fee),
    jsonb_build_object('a', erp.bill_bank_account(v_company, 'factoring', 'interest'), 'd', v_int),
    jsonb_build_object('a', erp.bill_bank_account(v_company, 'factoring', 'fee'), 'd', v_fee));
  if v_rec then
    -- Con recurso: el crédito sigue siendo nuestro (432) y lo adelantado es una deuda (5209)
    v_lines := v_lines
      || jsonb_build_object('a', erp.bill_account(v_company, '432', null), 'd', v_sum, 'p', v_partner.id)
      || jsonb_build_object('a', v_partner.gl_account_id, 'c', v_sum, 'p', v_partner.id)
      || jsonb_build_object('a', erp.bill_bank_account(v_company, 'factoring', 'debt'), 'c', v_sum);
  else
    -- Sin recurso: el crédito se da de baja (NRV 9.ª)
    v_lines := v_lines || jsonb_build_object('a', v_partner.gl_account_id, 'c', v_sum, 'p', v_partner.id);
  end if;
  select * into v_e from erp.bill_post(v_company, v_date, v_desc, v_no, v_lines);

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
  values (v_company, 'collection', v_partner.id, v_date, case when v_rec then null else v_bank.id end, v_sum, v_desc, v_e.entry_id)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount)
  select v_pay, (x->>'invoice_id')::uuid, v_company, round((x->>'amount')::numeric, 2) from jsonb_array_elements(p->'applications') x;

  insert into erp.bill_remittances (company_id, kind, bank_account_id, remit_date, entry_id, description, interest, fee, with_recourse)
  values (v_company, 'factoring', v_bank.id, v_date, v_e.entry_id, nullif(btrim(p->>'description'), ''), v_int, v_fee, v_rec)
  returning id into v_rem;
  insert into erp.bills (company_id, direction, instrument, bill_no, partner_id, issue_date, due_date, amount, status, payment_id, remittance_id)
  values (v_company, 'receivable', 'factoring', v_no, v_partner.id, v_date, v_due, v_sum,
          case when v_rec then 'factored' else 'paid' end, v_pay, v_rem)
  returning id into v_bill;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, fee, cash_account_id)
  values (v_bill, v_company, 'factor', v_date, null, case when v_rec then 'factored' else 'paid' end, v_e.entry_id, v_fee, v_bank.id);

  bill_id := v_bill; entry_no := v_e.entry_no;
  return next;
end $function$
;
