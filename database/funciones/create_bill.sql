-- =====================================================================
-- erp.create_bill · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.create_bill(p jsonb)
 RETURNS TABLE(bill_id uuid, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_dir     text := p->>'direction';
  v_ins     text := p->>'instrument';
  v_no      text := btrim(coalesce(p->>'bill_no', ''));
  v_issue   date := (p->>'issue_date')::date;
  v_due     date := (p->>'due_date')::date;
  v_partner erp.business_partners;
  v_root    text;
  v_acc     uuid;
  v_sum     numeric;
  v_docs    text;
  v_desc    text;
  v_e       record;
  v_pay     uuid;
  v_bill    uuid;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register bills in this company'; end if;
  if v_dir is null or v_dir not in ('receivable', 'payable') then raise exception 'Invalid bill direction: %', v_dir; end if;
  if v_ins is null or v_ins not in ('bill', 'promissory') then raise exception 'Invalid bill type: %', v_ins; end if;
  if v_no = '' then raise exception 'The bill number is required'; end if;
  if v_issue is null or v_due is null then raise exception 'The issue and due dates are required'; end if;
  if v_due < v_issue then raise exception 'The due date cannot be earlier than the issue date'; end if;
  if exists (select 1 from erp.bills b where b.company_id = v_company and b.direction = v_dir and b.bill_no = v_no
             and b.status <> 'cancelled') then
    raise exception 'There is already a bill with number %', v_no;
  end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found then raise exception 'Choose the partner of the bill'; end if;
  if v_partner.gl_account_id is null then raise exception 'Partner % has no posting account', v_partner.name; end if;
  v_root := erp.bill_root(v_dir, v_partner.partner_type);
  if v_root is null then
    raise exception 'A % bill needs a %', case v_dir when 'receivable' then 'receivable' else 'payable' end,
      case v_dir when 'receivable' then 'customer or debtor' else 'vendor or creditor' end;
  end if;
  -- Las mismas reglas que un cobro o un pago: facturas pendientes de ese tercero, sin pasarse
  v_sum := erp.check_payment_applications(v_company, v_partner.id,
                                          case v_dir when 'receivable' then 'collection' else 'payment' end, p->'applications');
  v_acc := erp.bill_account(v_company, v_root, 'portfolio');

  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id in (select (x->>'invoice_id')::uuid from jsonb_array_elements(p->'applications') x);
  v_desc := coalesce(nullif(btrim(p->>'description'), ''),
                     erp.bill_label(v_ins, v_no) || ' · factura ' || v_docs || ' · ' || v_partner.name);

  -- Cliente: 4310 D / 430 H · proveedor: 400 D / 401 H
  select * into v_e from erp.bill_post(v_company, v_issue, v_desc, v_no, case v_dir
    when 'receivable' then jsonb_build_array(
      jsonb_build_object('a', v_acc, 'd', v_sum, 'p', v_partner.id),
      jsonb_build_object('a', v_partner.gl_account_id, 'c', v_sum, 'p', v_partner.id))
    else jsonb_build_array(
      jsonb_build_object('a', v_partner.gl_account_id, 'd', v_sum, 'p', v_partner.id),
      jsonb_build_object('a', v_acc, 'c', v_sum, 'p', v_partner.id)) end);

  -- La aceptación es un cobro o un pago sin dinero: así la factura queda cobrada (o pagada) con el efecto
  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
  values (v_company, case v_dir when 'receivable' then 'collection' else 'payment' end, v_partner.id, v_issue, null, v_sum,
          v_desc, v_e.entry_id)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount)
  select v_pay, (x->>'invoice_id')::uuid, v_company, round((x->>'amount')::numeric, 2)
  from jsonb_array_elements(p->'applications') x;

  insert into erp.bills (company_id, direction, instrument, bill_no, partner_id, issue_date, due_date, amount, payment_id)
  values (v_company, v_dir, v_ins, v_no, v_partner.id, v_issue, v_due, v_sum, v_pay)
  returning id into v_bill;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id)
  values (v_bill, v_company, 'accept', v_issue, null, 'portfolio', v_e.entry_id);

  bill_id := v_bill; entry_no := v_e.entry_no;
  return next;
end $function$
;
