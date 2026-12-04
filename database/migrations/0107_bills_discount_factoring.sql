-- =====================================================================
-- 0107 · v0.64.1 · Cartera de efectos II: descuento comercial y factoring (ADR 0074)
-- ---------------------------------------------------------------------
-- Segunda parte de los temas 46 y 51 del temario (diseño v0.64.0, aprobado por Diosvely el 04-12-2026, D1 a D8).
--   DESCUENTO · erp.discount_bills: una remesa al descuento. El banco adelanta el nominal menos intereses y comisión:
--           4311 D / 4310 H y 572 D (líquido) + 6653 D (intereses) + 626 D (comisión) / 5208 H (nominal).
--           Al vencimiento, si el cliente paga: 5208 D / 4311 H (sin dinero: el banco ya lo adelantó). Si no paga:
--           4315 D / 4311 H y 5208 D / 572 H (el banco nos lo carga), con la comisión de devolución a la 626 o
--           repercutida al cliente.
--   FACTORING · erp.factor_invoices: se ceden facturas pendientes de un cliente a una entidad.
--           Sin recurso (la entidad asume el riesgo: baja del crédito, NRV 9.ª): 572 D + 6657 D + 626 D / 430 H.
--           Con recurso (el riesgo sigue en la empresa): 432 D / 430 H y 572 D + 6657 D + 626 D / 5209 H; cuando el
--           cliente paga al factor: 5209 D / 432 H; si no paga, el factor nos lo devuelve: 4315 D / 432 H y
--           5209 D / 572 H (pendiente de validar por Diosvely: la 4315 para una factura cedida devuelta).
--           Subcuentas de la 665: 6653 descuento y 6657 factoring, con «otras entidades de crédito» (pendiente de
--           validar, AF-59).
--   RIESGO VIVO (D8) · lo descontado (5208) y lo cedido con recurso (5209) no trae dinero en la previsión, pero se ve.
--   AUDITOR · `bills_overdue`: efectos vencidos sin su paso (cobro, pago o impagado).
--   SEG-35 · la conciliación no registra contra la 239/209 ni la 5208/5209 (van por su módulo).
-- Pruebas: fase 91 (nueva), fases 31 y 80. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------- Los estados y las operaciones nuevas ----------
alter table erp.bill_remittances drop constraint if exists bill_remittances_kind_check;
alter table erp.bill_remittances add constraint bill_remittances_kind_check check (kind in ('collection', 'discount', 'factoring'));
alter table erp.bill_remittances add column if not exists interest numeric(15,2) not null default 0 check (interest >= 0);
alter table erp.bill_remittances add column if not exists fee numeric(15,2) not null default 0 check (fee >= 0);
alter table erp.bill_remittances add column if not exists with_recourse boolean;
comment on table erp.bill_remittances is 'Practice bank operations with bills: remittances for collection or discount, and factoring (no real bank files, ADR 0010).';

alter table erp.bills drop constraint if exists bills_instrument_check;
alter table erp.bills add constraint bills_instrument_check check (instrument in ('bill', 'promissory', 'factoring'));
alter table erp.bills drop constraint if exists bills_status_check;
alter table erp.bills add constraint bills_status_check
  check (status in ('portfolio', 'collection', 'discounted', 'factored', 'paid', 'unpaid', 'recovered', 'cancelled'));
alter table erp.bill_events drop constraint if exists bill_events_event_check;
alter table erp.bill_events add constraint bill_events_event_check
  check (event in ('accept', 'factor', 'remit', 'discount', 'collect', 'pay', 'unpaid', 'recover'));

-- ---------- Cuentas: 4311 descontados, 432 factoring, y las del banco ----------
create or replace function erp.bill_account(p_company uuid, p_root text, p_state text) returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare v_prefix text; v_name text;
begin
  if p_root in ('401', '411') then
    v_prefix := p_root;
    v_name := case p_root when '401' then 'Proveedores, efectos comerciales a pagar' else 'Acreedores, efectos comerciales a pagar' end;
  elsif p_root = '432' then                                  -- 0107 · factoring con recurso
    v_prefix := '432'; v_name := 'Clientes, operaciones de factoring';
  else
    v_prefix := p_root || case p_state when 'portfolio' then '0' when 'discounted' then '1' when 'collection' then '2'
                                       when 'unpaid' then '5' end;
    v_name := case p_root when '431' then '' else 'Deudores, ' end
              || case p_state when 'portfolio' then 'efectos comerciales en cartera'
                              when 'discounted' then 'efectos comerciales descontados'
                              when 'collection' then 'efectos comerciales en gestión de cobro'
                              when 'unpaid' then 'efectos comerciales impagados' end;
    v_name := upper(left(v_name, 1)) || substr(v_name, 2);
  end if;
  return erp.adjust_account(p_company, v_prefix, v_name);
end $$;
revoke all on function erp.bill_account(uuid, text, text) from public, anon, authenticated;

-- La cuenta de un estado de un efecto (la de factoring es la 432; la de cartera de un pagaré a pagar, la 401/411)
create or replace function erp.bill_state_account(v erp.bills, p_state text) returns uuid
language sql security definer set search_path = erp, public as $$
  select case when p_state = 'factored' then erp.bill_account(v.company_id, '432', null)
              else erp.bill_account(v.company_id, erp.bill_root(v.direction, bp.partner_type), p_state) end
  from erp.business_partners bp where bp.id = v.partner_id;
$$;
revoke all on function erp.bill_state_account(erp.bills, text) from public, anon, authenticated;

-- Las cuentas del banco: la deuda (5208 descuento · 5209 factoring) y los intereses (6653 · 6657, AF-59)
create or replace function erp.bill_bank_account(p_company uuid, p_kind text, p_what text) returns uuid
language sql security definer set search_path = erp, public as $$
  select case
    when p_kind = 'discount' and p_what = 'debt'     then erp.adjust_account(p_company, '5208', 'Deudas por efectos descontados')
    when p_kind = 'factoring' and p_what = 'debt'    then erp.adjust_account(p_company, '5209', 'Deudas por operaciones de factoring')
    when p_kind = 'discount' and p_what = 'interest' then erp.adjust_account(p_company, '6653', 'Intereses por descuento de efectos en otras entidades de crédito')
    when p_kind = 'factoring' and p_what = 'interest' then erp.adjust_account(p_company, '6657', 'Intereses por operaciones de factoring con otras entidades de crédito')
    when p_what = 'fee' then erp.adjust_account(p_company, '626', 'Servicios bancarios y similares')
  end;
$$;
revoke all on function erp.bill_bank_account(uuid, text, text) from public, anon, authenticated;

-- Comprueba la liquidación del banco: intereses y comisión, no negativos y menos que el nominal
create or replace function erp.bill_check_settlement(p_total numeric, p_interest numeric, p_fee numeric) returns void
language plpgsql immutable as $$
begin
  if coalesce(p_interest, 0) < 0 or coalesce(p_fee, 0) < 0 then raise exception 'Interest and fees cannot be negative'; end if;
  if coalesce(p_interest, 0) + coalesce(p_fee, 0) >= p_total then
    raise exception 'Interest and fees must be less than the nominal amount (%)', p_total;
  end if;
end $$;
revoke all on function erp.bill_check_settlement(numeric, numeric, numeric) from public, anon, authenticated;

-- ---------- Remesa al descuento ----------
create or replace function erp.discount_bills(p_company uuid, p_bank_account_no text, p_date date, p_bills uuid[],
                                              p_interest numeric, p_fee numeric default 0, p_description text default null)
returns table(remittance_id uuid, entry_no integer)
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_bank  erp.gl_accounts;
  v_lines jsonb := '[]';
  v_b     record;
  v_n     int := 0;
  v_total numeric := 0;
  v_int   numeric := round(coalesce(p_interest, 0), 2);
  v_fee   numeric := round(coalesce(p_fee, 0), 2);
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
    if v_b.company_id <> p_company or v_b.direction <> 'receivable' or v_b.status <> 'portfolio' or v_b.instrument = 'factoring' then
      raise exception 'Only receivable bills in portfolio can be remitted (%)', v_b.bill_no;
    end if;
    if p_date < (v_b.last).event_date then
      raise exception 'The date cannot be earlier than the last step of the bill (%)', (v_b.last).event_date;
    end if;
    if p_date > v_b.due_date then raise exception 'A matured bill cannot be discounted (%)', v_b.bill_no; end if;
    v_n := v_n + 1; v_total := v_total + v_b.amount;
    v_lines := v_lines
      || jsonb_build_object('a', erp.bill_account(p_company, erp.bill_root('receivable', v_b.partner_type), 'discounted'),
                            'd', v_b.amount, 'p', v_b.partner_id)
      || jsonb_build_object('a', erp.bill_account(p_company, erp.bill_root('receivable', v_b.partner_type), 'portfolio'),
                            'c', v_b.amount, 'p', v_b.partner_id);
  end loop;
  if v_n <> cardinality(array(select distinct unnest(p_bills))) then raise exception 'Bill not found (or no permission)'; end if;
  perform erp.bill_check_settlement(v_total, v_int, v_fee);

  -- La liquidación del banco: líquido + intereses + comisión = nominal, que se debe al banco hasta el vencimiento
  v_lines := v_lines
    || jsonb_build_object('a', v_bank.id, 'd', v_total - v_int - v_fee)
    || jsonb_build_object('a', erp.bill_bank_account(p_company, 'discount', 'interest'), 'd', v_int)
    || jsonb_build_object('a', erp.bill_bank_account(p_company, 'discount', 'fee'), 'd', v_fee)
    || jsonb_build_object('a', erp.bill_bank_account(p_company, 'discount', 'debt'), 'c', v_total);

  select * into v_e from erp.bill_post(p_company, p_date,
    coalesce(nullif(btrim(p_description), ''), 'Remesa al descuento · ' || v_n || ' efectos · ' || v_bank.name), 'DESCUENTO', v_lines);
  insert into erp.bill_remittances (company_id, kind, bank_account_id, remit_date, entry_id, description, interest, fee)
  values (p_company, 'discount', v_bank.id, p_date, v_e.entry_id, nullif(btrim(p_description), ''), v_int, v_fee)
  returning id into v_rem;
  update erp.bills set status = 'discounted', remittance_id = v_rem where id = any (p_bills);
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, cash_account_id)
  select b.id, p_company, 'discount', p_date, 'portfolio', 'discounted', v_e.entry_id, v_bank.id from erp.bills b where b.id = any (p_bills);

  remittance_id := v_rem; entry_no := v_e.entry_no;
  return next;
end $$;

-- ---------- Factoring: ceder facturas pendientes de un cliente ----------
--   p: {company_id, bill_no, partner_id, recourse, bank_account_no, op_date, due_date, interest, fee, description,
--       applications: [{invoice_id, amount}]}
create or replace function erp.factor_invoices(p jsonb)
returns table(bill_id uuid, entry_no integer)
language plpgsql security definer set search_path = erp, public set jit = off as $$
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
end $$;

-- ---------- Cobrar o pagar un efecto al vencimiento (con descontados y factoring) ----------
--   a cobrar en cartera: 57 D / 4310 H · en gestión: 572 D (neto) + 626 D (comisión) / 4312 H
--   descontado y atendido: 5208 D / 4311 H · cedido con recurso y cobrado por el factor: 5209 D / 432 H (sin dinero)
--   a pagar: 401 D (+ 626 D comisión) / 57 H
create or replace function erp.settle_bill(p_bill uuid, p_date date, p_cash_account_no text default null, p_fee numeric default 0)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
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
end $$;

-- ---------- Impagado (con descontados y factoring con recurso) ----------
--   en cartera: 4315 D / 4310 H · en gestión: 4315 D / 4312 H · descontado: 4315 D / 4311 H y 5208 D / 572 H ·
--   cedido con recurso: 4315 D / 432 H y 5209 D / 572 H. La comisión de devolución: 626 D / 572 H, o repercutida al
--   cliente: 4315 D / 572 H (pendiente de validar por Diosvely, AF-60)
create or replace function erp.bill_unpaid(p_bill uuid, p_date date, p_fee numeric default 0, p_charge boolean default false)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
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
end $$;

-- ---------- Deshacer el último paso (la operación de factoring se anula como una aceptación) ----------
create or replace function erp.undo_bill_step(p_bill uuid, p_date date default null, p_reason text default null)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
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
end $$;

-- ---------- Deshacer una remesa entera (al cobro o al descuento) ----------
create or replace function erp.undo_remittance(p_remittance uuid, p_date date default null, p_reason text default null)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v erp.bill_remittances; v_no int; v_state text;
begin
  select * into v from erp.bill_remittances where id = p_remittance for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Remittance not found (or no permission)'; end if;
  if v.kind = 'factoring' then raise exception 'A factoring operation is undone from the bill portfolio'; end if;
  if v.cancelled_on is not null then raise exception 'This remittance is already undone'; end if;
  v_state := case v.kind when 'discount' then 'discounted' else 'collection' end;
  if exists (select 1 from erp.bills b where b.remittance_id = v.id and b.status <> v_state) then
    raise exception 'Some bills of the remittance were already collected or unpaid: undo those steps first';
  end if;
  perform set_config('erp.bill_engine', 'on', true);
  v_no := erp.reverse_entry(v.entry_id, coalesce(p_date, v.remit_date), coalesce(nullif(btrim(p_reason), ''), 'Remesa deshecha'));
  perform set_config('erp.bill_engine', 'off', true);
  update erp.bill_remittances set cancelled_on = coalesce(p_date, v.remit_date),
         cancel_entry_id = (select reversed_by from erp.journal_entries where id = v.entry_id)
  where id = v.id;
  update erp.bill_events e set undone_on = coalesce(p_date, v.remit_date), undo_entry_id = (select reversed_by from erp.journal_entries where id = v.entry_id)
  where e.entry_id = v.entry_id and e.undone_on is null;
  update erp.bills set status = 'portfolio', remittance_id = null where remittance_id = v.id;
  return v_no;
end $$;

-- El riesgo vivo: lo descontado y lo cedido con recurso que aún no ha vencido o no se ha atendido (D8)
create or replace function erp.bills_risk(p_company uuid)
returns table(kind text, bills integer, amount numeric, next_due date)
language sql stable security definer set search_path = erp, public as $$
  select case b.status when 'discounted' then 'discount' else 'factoring' end, count(*)::int, sum(b.amount), min(b.due_date)
  from erp.bills b
  where b.company_id = p_company and erp.can_read(p_company) and b.status in ('discounted', 'factored')
  group by 1 order by 1;
$$;

revoke all on function erp.discount_bills(uuid, text, date, uuid[], numeric, numeric, text), erp.factor_invoices(jsonb),
  erp.bills_risk(uuid) from public, anon;
grant execute on function erp.discount_bills(uuid, text, date, uuid[], numeric, numeric, text), erp.factor_invoices(jsonb),
  erp.bills_risk(uuid) to authenticated;

-- ---------- Cuentas controladas: la 432 y las deudas con el banco por efectos ----------
insert into erp.control_rules (account_prefix, modules, side, note, note_en) values
('432', '{bills}', 'both', 'Clientes, operaciones de factoring: la mueven la cesión con recurso y su vencimiento.', 'Customers, factoring: posted by the assignment with recourse and its maturity.'),
('5208', '{bills}', 'both', 'Deudas por efectos descontados: la mueven la remesa al descuento y el vencimiento de cada efecto.', 'Debts for discounted bills: posted by the discount remittance and each bill maturity.'),
('5209', '{bills}', 'both', 'Deudas por operaciones de factoring: las mueven la cesión con recurso y su vencimiento.', 'Debts for factoring: posted by the assignment with recourse and its maturity.')
on conflict (account_prefix) do update set modules = excluded.modules, side = excluded.side, note = excluded.note, note_en = excluded.note_en;

-- ---------- Auditor: efectos vencidos sin su paso ----------
insert into erp.audit_checks (code, sort, area, severity, title, title_en, why, why_en, fix, fix_en, screen, concept) values
('bills_overdue', 69, 'ledger', 'warning',
 'Efectos vencidos sin su paso',
 'Matured bills without their step',
 'Un efecto vencido tiene que estar cobrado, pagado o impagado. Si sigue en cartera, en el banco, descontado o cedido, la 431, la 5208 o la 5209 enseñan una deuda o un riesgo que ya no existe.',
 'A matured bill must be collected, paid or unpaid. If it is still in portfolio, at the bank, discounted or assigned, 431, 5208 or 5209 show a debt or a risk that no longer exists.',
 'En Tesorería → Cartera de efectos, registra su cobro, su pago o su impagado.',
 'In Treasury → Bill portfolio, register its collection, payment or dishonour.',
 'treasury/bills', 'openItem')
on conflict (code) do update set sort = excluded.sort, area = excluded.area, severity = excluded.severity,
  title = excluded.title, title_en = excluded.title_en, why = excluded.why, why_en = excluded.why_en,
  fix = excluded.fix, fix_en = excluded.fix_en, screen = excluded.screen, concept = excluded.concept;

-- ---------- Funciones que ya existían y cambian ----------

-- 0107 · el auditor, con los efectos vencidos
CREATE OR REPLACE FUNCTION erp.run_audit_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS TABLE(code text, sort integer, area text, status text, title text, title_en text, why text, why_en text, fix text, fix_en text, screen text, book numeric, ledger numeric, difference numeric, items integer, details jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_to     date := coalesce(p_to_date, (select f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year));
  v_type   text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  r        record;
  v_sev    text;
  v_prefix text;
  v_sign   int;
  v_err    boolean;
  v_book numeric; v_ledger numeric; v_items int; v_det jsonb;
  v_al     erp.audit_line[];   -- v0.52.3: los apuntes del ejercicio con su origen, calculados UNA vez para todas
  v_rules  jsonb;   -- v0.52.2: reglas de las cuentas controladas de la empresa
begin
  -- v0.52.3: el permiso, una vez (erp.can_report, como la seguridad fila a fila) y no en cada fila de cada consulta;
  -- todas las consultas de abajo filtran por la empresa
  if not erp.can_report(p_company) then return; end if;
  if v_type is null or v_to is null then return; end if;
  -- v0.52.4: solo los apuntes que usan las comprobaciones (cuentas 47, con impuesto y asientos manuales)
  select array_agg(x) into v_al from erp.audit_lines_checks(p_company, p_year, v_to) x;
  v_al := coalesce(v_al, '{}');     -- empresa o ejercicio que no existe (o no se puede ver)

  for r in select * from erp.audit_checks c order by c.sort loop
    v_book := null; v_ledger := null; v_items := 0; v_det := '[]'; v_sev := r.severity;

    if r.code in ('vat_input', 'vat_output') then
      -- 472 al Debe (soportado) · 477 al Haber (repercutido); sin liquidación ni prorrata
      v_prefix := case r.code when 'vat_input' then '472' else '477' end;
      v_sign   := case r.code when 'vat_input' then 1 else -1 end;
      select coalesce(sum(v_sign * (a.debit - a.credit)) filter (where a.source = 'invoice'), 0),
             coalesce(sum(v_sign * (a.debit - a.credit)), 0)
      into v_book, v_ledger
      from unnest(v_al) a
      where a.account_no like v_prefix || '%' and a.source not in ('settlement', 'pro_rata');
      -- Detalle: asientos manuales o importados (cada uno junto con su contraasiento: si se anularon, no salen)
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(v_sign * (a.debit - a.credit)) as amount
        from unnest(v_al) a
        where a.account_no like v_prefix || '%' and a.source in ('manual', 'import')
        group by a.k, a.source having sum(a.debit - a.credit) <> 0
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'tax_quota' then
      -- v0.33.1: apuntes manuales o importados en 472 / 477 con base y tipo, cuya cuota no es base × tipo
      --   (tolerancia de 1 céntimo por redondeo; un asiento ya anulado no cuenta)
      with x as (
        select e.id as entry_id, e.entry_no, e.posting_date,
               case when e.import_batch_id is not null then 'import' else 'manual' end as source,
               g.account_no, l.tax_code, c.rate_pct, l.tax_base,
               abs(l.debit - l.credit) as amount, round(abs(l.tax_base) * c.rate_pct / 100, 2) as expected
        from erp.journal_lines l
        join erp.journal_entries e on e.id = l.entry_id
        join erp.fiscal_years fy on fy.id = e.fiscal_year_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        join erp.tax_codes c on c.code = l.tax_code
        where e.company_id = p_company and fy.year = p_year and e.status = 'posted' and e.entry_type = 'normal'
          and l.company_id = p_company and g.company_id = p_company and fy.company_id = p_company   -- v0.52.3
          and e.posting_date <= v_to and e.reversal_of is null
          and not exists (select 1 from erp.journal_entries rv
                          where rv.reversal_of = e.id and rv.status = 'posted' and rv.posting_date <= v_to)
          and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
          and (g.account_no like '472%' or g.account_no like '477%')
          and coalesce(l.tax_base, 0) <> 0
      ), n as (
        select x.*, row_number() over (order by x.posting_date, x.entry_no) as rn
        from x where abs(x.amount - x.expected) > 0.01
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'rate_pct', n.rate_pct, 'tax_base', n.tax_base,
                                                   'amount', n.amount, 'expected', n.expected)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'withholdings' then
      -- Libro: retenciones practicadas en facturas recibidas (modelos 111 / 115)
      select coalesce(sum(w.withholding_amount), 0) into v_book
      from erp.v_withholding_register w
      where w.company_id = p_company and w.fiscal_year = p_year and w.side = 'withheld' and w.posting_date <= v_to;
      -- v0.38.0: más el IRPF de las nóminas (también va al modelo 111, casillas 01 a 03)
      v_book := v_book + coalesce((select sum(s.irpf) from erp.payslips s
                                   join erp.payroll_runs pr on pr.id = s.run_id
                                   join erp.journal_entries je on je.id = pr.entry_id
                                   join erp.fiscal_years f on f.id = je.fiscal_year_id
                                   where pr.company_id = p_company and pr.status = 'posted' and f.year = p_year and pr.period <= v_to), 0);
      -- Contabilidad: asientos que ABONAN la 4751 (las retenciones). Los que la cargan son el ingreso en Hacienda.
      -- Un contraasiento va con su original (por eso se agrupa por k y el signo es el del original).
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(a.credit - a.debit) as amount,
               (select sum(l.credit - l.debit) from erp.journal_lines l join erp.gl_accounts ga on ga.id = l.gl_account_id
                where l.entry_id = a.k and ga.account_no like '4751%' and ga.account_no not like '47512%') as original
        from unnest(v_al) a
        where a.account_no like '4751%' and a.account_no not like '47512%'   -- v0.42.0: la 47512 (dividendos) va al modelo 123
        group by a.k, a.source
      ), n as (
        select g.*, e.entry_no, e.posting_date,
               row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
        where g.original > 0
      )
      select coalesce(sum(n.amount), 0),
             count(*) filter (where n.source in ('manual', 'import') and n.amount <> 0)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.source in ('manual', 'import') and n.amount <> 0), '[]')
      into v_ledger, v_items, v_det
      from n;

    elsif r.code = 'tax_forms_settlements' then
      -- v0.39.0 · el resultado de cada modelo trimestral (303 / 420, desde el libro registro) frente a su liquidación
      --   contabilizada (desde la contabilidad): un trimestre liquidado aceptando una diferencia
      with q as (
        select g.q, erp.quarter_end(p_year, g.q) as q_end,
               (select b.amount from erp.tax_form_boxes(p_company, p_year, g.q) b where b.box = case v_type when 'VAT' then '46' else '41' end) as form_result,
               (select s.output_tax - s.input_tax from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type
                  and s.year = p_year and s.quarter = g.q and s.status = 'posted') as settled
        from generate_series(1, 4) g(q)
        where erp.quarter_end(p_year, g.q) <= v_to
      ), n as (   -- solo los trimestres liquidados (los que faltan por liquidar los avisa el asistente de cierre)
        select q.*, row_number() over (order by q.q) as rn from q
        where q.settled is not null and q.settled <> q.form_result
      )
      select (select coalesce(sum(form_result), 0) from q where settled is not null), (select coalesce(sum(settled), 0) from q), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('quarter', n.q, 'form', case v_type when 'VAT' then '303' else '420' end,
                                                   'form_result', n.form_result, 'settled', n.settled, 'amount', coalesce(n.settled, 0) - n.form_result)
                                order by n.rn), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'form347_missing_vat' then
      -- v0.39.0 · terceros que hay que declarar en el 347 (más de 3.005,06 € en el año) y no tienen NIF
      with n as (select f.*, row_number() over (order by f.partner_name) as rn from erp.form_347(p_company, p_year) f where f.missing_vat_no)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', n.partner_id, 'partner_name', n.partner_name, 'op_key', n.op_key,
                                                   'amount', n.total) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'sources_review' then
      -- v0.39.0 · fuentes oficiales sin revisar en más de un año (las normas y las instrucciones cambian)
      with n as (select s.*, row_number() over (order by s.checked, s.key) as rn from erp.sources s where s.checked < current_date - interval '1 year')
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('key', n.key, 'name', n.title, 'issuer', n.issuer, 'checked', n.checked) order by n.rn), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'partners' then
      with x as (
        select 'purchase' as t, a.* from erp.aging(p_company, 'purchase', v_to) a
        union all
        select 'sale', a.* from erp.aging(p_company, 'sale', v_to) a
      ), d as (
        select x.*, row_number() over (order by abs(x.account_balance - x.total) desc, x.partner_name) as rn
        from x where x.account_balance <> x.total
      )
      select coalesce(sum(d.total), 0), coalesce(sum(d.account_balance), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', d.partner_id, 'partner_name', d.partner_name,
                                                   'account_no', d.partner_account_no, 'invoice_type', d.t,
                                                   'pending', d.total, 'balance', d.account_balance,
                                                   'amount', d.account_balance - d.total)
                                order by d.rn) filter (where d.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from d;

    elsif r.code = 'anomalies' then
      select count(*)::int, bool_or(b.severity = 'error'),
             coalesce(jsonb_agg(jsonb_build_object('account_no', b.account_no, 'account_name', b.name, 'expected', b.expected,
                                                   'amount', b.balance, 'reclass_to', b.reclass_to, 'severity', b.severity,
                                                   'note', b.note, 'note_en', b.note_en)), '[]')
      into v_items, v_err, v_det
      from erp.balance_anomalies(p_company, p_year, null, v_to) b;
      if v_err then v_sev := 'error'; end if;
      v_det := coalesce((select jsonb_agg(j.d) from jsonb_array_elements(v_det) with ordinality j(d, n) where j.n <= 50), '[]');

    elsif r.code = 'tax_territory' then
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, min(a.tax_code) as tax_code, sum(a.debit - a.credit) as amount
        from unnest(v_al) a join erp.tax_codes c on c.code = a.tax_code
        where c.tax_type <> v_type
        group by a.k, a.source
        having count(*) filter (where a.entry_id = a.k) > count(*) filter (where a.entry_id <> a.k)  -- sin anular
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'controlled' then
      -- Manuales sin anular que tocan una cuenta controlada; no cuentan los vinculados a un pago (ya están conciliados)
      -- v0.52.2: en bloque (antes, erp.entry_controlled_lines asiento por asiento: 20 s con muchos asientos manuales).
      -- Las reglas de las cuentas de la empresa, en un mapa { cuenta: { modules, side } } (una búsqueda por cuenta), y
      -- cada asiento se queda con su primera línea (por su orden) que toca una cuenta controlada por el lado que controla.
      select coalesce(jsonb_object_agg(d.account_no, jsonb_build_object('modules', to_jsonb(x.modules), 'side', x.side)), '{}')
      into v_rules
      from (select g.account_no from erp.gl_accounts g where g.company_id = p_company) d
      cross join lateral erp.control_rule_for(d.account_no) x
      where x.account_prefix is not null and cardinality(x.modules) > 0;

      with m as (
        select distinct a.entry_id, a.entry_no, a.posting_date
        from unnest(v_al) a
        where a.source = 'manual' and a.entry_id = a.k
      ), hit as (
        select distinct on (m.entry_id) m.entry_id, m.entry_no, m.posting_date, g.account_no,
               v_rules -> g.account_no -> 'modules' as modules
        from m
        join erp.journal_lines l on l.entry_id = m.entry_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        where v_rules ? g.account_no
          and (v_rules -> g.account_no ->> 'side' = 'both'
               or (v_rules -> g.account_no ->> 'side' = 'debit'  and coalesce(l.debit, 0) > 0)
               or (v_rules -> g.account_no ->> 'side' = 'credit' and coalesce(l.credit, 0) > 0))
          and not exists (select 1 from erp.journal_entries x
                          where x.reversal_of = m.entry_id and x.status = 'posted' and x.posting_date <= v_to)
          and not exists (select 1 from erp.payments py where py.entry_id = m.entry_id and py.linked and py.cancelled_on is null)
        order by m.entry_id, l.line_no
      ), n as (
        select hit.*, row_number() over (order by hit.posting_date, hit.entry_no) as rn from hit
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'account_no', n.account_no, 'modules', n.modules)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'assets_ledger' then
      -- v0.35.0 · cada cuenta de inmovilizado (coste de los activos en uso) y de amortización acumulada (lo amortizado)
      --   frente a su saldo contable a la fecha (sin terrenos 210 / 220, que no tienen ficha amortizable)
      with f as (
        select a.asset_account_id as acc, sum(a.cost) as book from erp.fixed_assets a
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to) and a.acquisition_date <= v_to
        group by 1
        union all
        select a.depreciation_account_id, -sum(d.amount) from erp.fixed_assets a
        join erp.asset_depreciations d on d.asset_id = a.id and d.period_end <= v_to
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
        union all
        -- v0.37.0 · el deterioro (29x) frente al deterioro neto de las fichas
        select (select jl.gl_account_id from erp.journal_lines jl join erp.gl_accounts g2 on g2.id = jl.gl_account_id
                where jl.entry_id = ev.entry_id and g2.account_no like '29%' limit 1),
               -sum(case ev.kind when 'impairment' then ev.amount else -ev.amount end)
        from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
        where ev.company_id = p_company and ev.kind in ('impairment', 'reversal') and ev.event_date <= v_to
          and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
      ), l as (
        -- saldo acumulado a la fecha: todos los ejercicios, sin los asientos de cierre ni las aperturas del propio ERP
        -- (repetirían saldos); una apertura IMPORTADA sí cuenta
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (left(g.account_no, 2) in ('20', '21', '22', '28') or left(g.account_no, 3) in ('290', '291', '292'))
          and left(g.account_no, 3) not in ('210', '220')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'assets_pending' then
      -- v0.35.0 · activos con amortización pendiente hasta el último fin de mes de la fecha de corte
      -- (último fin de mes: la propia fecha si es fin de mes; si no, el del mes anterior)
      with c as (select (date_trunc('month', v_to + 1) - interval '1 day')::date as cut),
      p as (
        select a.id, a.code, a.name, a.start_date,
               erp.asset_depr_at(a.id, c.cut) - erp.asset_posted(a.id) as pending,
               (select max(d.period_end) from erp.asset_depreciations d where d.asset_id = a.id) as last_period
        from erp.fixed_assets a cross join c
        where a.company_id = p_company and a.status = 'active'
      ), n as (select p.*, row_number() over (order by p.code) as rn from p where p.pending > 0)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('asset_id', n.id, 'code', n.code, 'name', n.name, 'amount', n.pending,
                                                   'last_period', n.last_period) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'adjustments_ledger' then
      -- v0.36.0 · 480 / 485 / 4009 / 4309 frente a las periodificaciones vivas y 490 frente a los deterioros vivos, a la fecha
      --   (viva: contabilizada hasta la fecha y aún sin revertir, aplicar ni anular a esa fecha)
      with f as (
        select a.balance_account_id as acc,
               sum(case when a.kind in ('prepaid_expense', 'accrued_income') then a.amount else -a.amount end) as book
        from erp.accruals a
        where a.company_id = p_company and a.cutoff_date <= v_to
          and (a.reversal_date is null or a.reversal_date > v_to)
          and (a.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = a.cancel_entry_id) > v_to)
        group by 1
        union all
        select (select g.id from erp.gl_accounts g join erp.journal_lines jl on jl.gl_account_id = g.id
                where jl.entry_id = i.entry_id and g.account_no like '490%' limit 1), -sum(i.amount)
        from erp.receivable_impairments i
        where i.company_id = p_company and i.impair_date <= v_to
          and (i.end_date is null or i.end_date > v_to)
          and (i.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = i.cancel_entry_id) > v_to)
        group by 1
      ), l as (
        -- saldo acumulado a la fecha (todos los ejercicios, sin cierres ni aperturas del propio ERP), como assets_ledger
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (g.account_no like '480%' or g.account_no like '485%' or g.account_no like '4009%'
               or g.account_no like '4309%' or g.account_no like '490%')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'accruals_unreversed' then
      -- v0.36.0 · periodificaciones de un ejercicio anterior que siguen sin revertir en este
      with fy as (select f.starting_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select a.id, a.code, a.description, a.cutoff_date, a.amount, row_number() over (order by a.code) as rn
        from erp.accruals a cross join fy
        where a.company_id = p_company and a.status = 'active' and a.cutoff_date < fy.starting_date and fy.starting_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('accrual_id', n.id, 'code', n.code, 'name', n.description,
                                                   'cutoff_date', n.cutoff_date, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code in ('provisions_ledger', 'inventory_ledger', 'payroll_ledger', 'financing_ledger', 'grants_ledger', 'advances_ledger') then
      -- v0.37.0 · las cuentas de provisiones (141 / 142 / 5292 / 5293 / 499) y de existencias (30-36 / 39) frente a lo
      --   que han contabilizado sus módulos: la diferencia es un asiento manual o un saldo importado sin su ficha
      with lm as (
        select g.id as acc, sum(jl.debit - jl.credit) as amount,
               bool_or(exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
                       or exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id and ic.status = 'posted')
                       -- v0.38.0: la nómina y sus pagos
                       or exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))
                       -- v0.43.0: los préstamos y el leasing (también la factura de la cuota)
                       or exists (select 1 from erp.loan_events le where le.entry_id = e.id and le.status = 'posted')
                       -- v0.44.0: las subvenciones, y la regularización de los grupos 8 y 9 contra la 130 del cierre
                       or exists (select 1 from erp.grant_events ge where ge.entry_id = e.id and ge.status = 'posted')
                       or e.entry_type = 'closing_pl'
                       -- v0.62.0: las facturas de anticipo y las que lo descuentan (438 / 407)
                       or exists (select 1 from erp.invoices iv where iv.entry_id = e.id
                                  and (iv.is_advance or exists (select 1 from erp.invoice_lines il
                                                                where il.invoice_id = iv.id and il.advance_invoice_id is not null)))) as module
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and case r.code when 'provisions_ledger' then g.account_no ~ '^(141|142|5292|5293|499)'
                          when 'payroll_ledger' then g.account_no ~ '^(465|476)'   -- v0.38.0
                          when 'financing_ledger' then g.account_no ~ '^(170|171|174|520|521|524|527|528)'   -- v0.43.0
                          when 'grants_ledger' then g.account_no ~ '^(13[0-2]|172|522|4708|8|9)'   -- v0.44.0
                          when 'advances_ledger' then g.account_no ~ '^(407|438|239|209)'   -- v0.62.0 · 0105: AF-51
                          else g.account_no ~ '^3[0-6]|^39' end
          -- un movimiento anulado y su contraasiento se compensan: ninguno de los dos cuenta como del módulo
          and not (e.reversal_of is not null or e.reversed_by is not null)
        group by g.id, e.id
      ), x as (
        select acc, coalesce(sum(amount) filter (where module), 0) as book, sum(amount) as ledger from lm group by acc
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'provisions_review' then
      -- v0.37.0 · al cierre, provisiones vivas sin revisar en el ejercicio (NRV 15.ª: se revisan en cada cierre)
      with fy as (select f.starting_date, f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select pv.id, pv.code, pv.description, erp.provision_balance(pv.id) as balance,
               (select max(m.movement_date) from erp.provision_movements m where m.provision_id = pv.id) as last_date,
               row_number() over (order by pv.code) as rn
        from erp.provisions pv cross join fy
        where pv.company_id = p_company and pv.status = 'active' and v_to >= fy.ending_date
          and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date < fy.starting_date)
          and not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                          and m.movement_date between fy.starting_date and fy.ending_date)
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('provision_id', n.id, 'code', n.code, 'name', n.description,
                                                   'amount', n.balance, 'last_date', n.last_date) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bank_reconciliation' then
      -- 0105 · K5: un banco con movimientos en los dos últimos meses y sin conciliación cerrada en ese tiempo
      with n as (
        select g.account_no, g.name,
               (select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed') as last_rec,
               row_number() over (order by g.account_no) as rn
        from erp.cash_accounts ca join erp.gl_accounts g on g.id = ca.gl_account_id
        where ca.company_id = p_company and ca.kind = 'bank' and ca.active
          and exists (select 1 from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
                      where jl.gl_account_id = g.id and e.status = 'posted' and e.posting_date between v_to - 60 and v_to
                        and e.entry_type not in ('closing', 'closing_pl'))
          and coalesce((select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed'),
                       '-infinity'::date) < v_to - 60
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'last_date', n.last_rec)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bills_overdue' then
      -- 0107 · efectos vencidos (a la fecha) que siguen en cartera, en el banco, descontados o cedidos
      with n as (
        select b.bill_no, b.instrument, b.status, b.due_date, b.amount, bp.name as partner_name,
               row_number() over (order by b.due_date, b.bill_no) as rn
        from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
        where b.company_id = p_company and b.status in ('portfolio', 'collection', 'discounted', 'factored')
          and b.due_date < v_to and b.issue_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('bill_no', n.bill_no, 'instrument', n.instrument, 'status', n.status,
                                                   'due_date', n.due_date, 'partner_name', n.partner_name, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'impairments_collected' then
      -- v0.36.0 · deterioro individual vivo de una factura que ya no tiene nada pendiente (cobrada o rectificada)
      with n as (
        select i.id, i.code, i.amount, o.invoice_no, o.partner_name, row_number() over (order by i.code) as rn
        from erp.receivable_impairments i
        join erp.open_items(p_company, v_to) o on o.invoice_id = i.invoice_id
        where i.company_id = p_company and i.method = 'individual' and i.status = 'active' and i.impair_date <= v_to
          and o.pending <= 0
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('impairment_id', n.id, 'code', n.code, 'invoice_no', n.invoice_no,
                                                   'partner_name', n.partner_name, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;
    end if;

    code := r.code; sort := r.sort; area := r.area;
    status := case when coalesce(v_ledger, 0) = coalesce(v_book, 0) and v_items = 0 then 'ok' else v_sev end;
    title := r.title; title_en := r.title_en; why := r.why; why_en := r.why_en; fix := r.fix; fix_en := r.fix_en;
    screen := r.screen; book := v_book; ledger := v_ledger;
    difference := case when v_book is null then null else v_ledger - v_book end;
    items := v_items; details := v_det;
    return next;
  end loop;
end $function$
;

-- 0107 · SEG-35: la conciliación no registra contra las cuentas de otros módulos
CREATE OR REPLACE FUNCTION erp.post_bank_line(p_line uuid, p_account_no text, p_withholding_pct numeric DEFAULT 0, p_description text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  l       erp.bank_statement_lines;
  s       erp.bank_statements;
  v_acc   erp.gl_accounts;
  v_ret   erp.gl_accounts;
  v_fy    uuid;
  v_entry uuid;
  v_no    int;
  v_gross numeric;
  v_wh    numeric := 0;
  v_m     uuid;
  v_desc  text;
begin
  select * into l from erp.bank_statement_lines where id = p_line;
  if not found then raise exception 'Statement line not found (or no permission)'; end if;
  s := erp.open_statement(l.statement_id);
  if l.match_id is not null then raise exception 'This statement line is already matched'; end if;
  select * into v_acc from erp.gl_accounts where company_id = s.company_id and account_no = p_account_no and account_type = 'posting';
  if not found then raise exception 'Account % does not exist', coalesce(p_account_no, ''); end if;
  if v_acc.account_no ~ '^(57|43|40|41|438|407|46|47|239|209|5208|5209)' then   -- 0107 · SEG-35: anticipos de inmovilizado y deudas por efectos, por su módulo
    raise exception 'Account % is registered from its own module (payments, transfers or taxes)', v_acc.account_no;
  end if;
  if coalesce(p_withholding_pct, 0) < 0 or coalesce(p_withholding_pct, 0) >= 100 then raise exception 'Invalid withholding percentage'; end if;
  if l.amount < 0 and coalesce(p_withholding_pct, 0) > 0 then raise exception 'A withholding only applies to income'; end if;
  select id into v_fy from erp.fiscal_years where company_id = s.company_id and l.booking_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', l.booking_date; end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), l.concept), 250);
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (s.company_id, v_fy, l.booking_date, v_desc) returning id into v_entry;
  if l.amount < 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
      (v_entry, s.company_id, 1, v_acc.id, -l.amount, 0),
      (v_entry, s.company_id, 2, s.gl_account_id, 0, -l.amount);
  else
    -- intereses con retención: el banco paga el neto; el bruto va al ingreso y la retención, a la 473
    v_gross := round(l.amount / (1 - coalesce(p_withholding_pct, 0) / 100), 2);
    v_wh := v_gross - l.amount;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
      (v_entry, s.company_id, 1, s.gl_account_id, l.amount, 0);
    if v_wh > 0 then
      select * into v_ret from erp.gl_accounts where company_id = s.company_id and account_no like '473%' and account_type = 'posting'
      order by account_no limit 1;
      if not found then
        perform erp.create_posting_account(s.company_id, rpad('473', length(v_acc.account_no), '0'), 'Hacienda Pública, retenciones y pagos a cuenta');
        select * into v_ret from erp.gl_accounts where company_id = s.company_id and account_no = rpad('473', length(v_acc.account_no), '0');
      end if;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
        (v_entry, s.company_id, 2, v_ret.id, v_wh, 0);
    end if;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
      (v_entry, s.company_id, 3, v_acc.id, 0, v_gross);
  end if;
  v_no := erp.post_entry(v_entry);

  insert into erp.bank_matches (company_id, statement_id, auto, entry_id) values (s.company_id, s.id, false, v_entry) returning id into v_m;
  update erp.bank_statement_lines set match_id = v_m where id = l.id;
  insert into erp.bank_match_ledger (match_id, journal_line_id, company_id)
  select v_m, jl.id, s.company_id from erp.journal_lines jl where jl.entry_id = v_entry and jl.gl_account_id = s.gl_account_id;
  return v_no;
end $function$
;
