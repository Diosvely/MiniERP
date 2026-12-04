-- =====================================================================
-- 0106 · v0.64.0 · Cartera de efectos I: letras y pagarés (ADR 0073)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (04-12-2026; diseño en el proyecto, diseno-v0.64.0.md, D1 a D8). Ruta del temario de
-- Administración de Empresas, temas 46 y 51 (primera parte; el descuento y el factoring, en la v0.64.1).
--   EFECTOS (D1, D2) · erp.bills: una letra de cambio o un pagaré, a cobrar o a pagar, que nace SIEMPRE de una o varias
--           facturas pendientes del mismo tercero. Aceptarlo es como cobrar o pagar la factura sin dinero: la factura
--           queda cobrada (o pagada) «con efecto» y la deuda cambia de cuenta: 4310 D / 430 H (cliente) o
--           400 D / 401 H (proveedor). Para deudores y acreedores, la 441 y la 411.
--   CUENTAS POR ESTADO (D4) · 4310 en cartera · 4312 en gestión de cobro · 4315 impagado (4410/4412/4415 para
--           deudores), con el tercero en cada apunte, como la 430.
--   REMESAS (D3) · erp.bill_remittances: varios efectos en cartera a un banco para que los cobre, en un solo asiento
--           (4312 D / 4310 H). De práctica: sin ficheros bancarios reales (ADR 0010). Se deshace entera.
--   COBRO / PAGO · al vencimiento: 572 D (neto) + 626 D (comisión) / 4312 o 4310 H · 401 D / 572 H.
--   IMPAGADO (D5) · 4315 D / 4310 o 4312 H; la comisión de devolución, a la 626, o sumada a la deuda del cliente si se
--           le repercute (4315 D / 572 H; pendiente de validar, A3). Se cobra después: 572 D / 4315 H. Si no se cobra,
--           el deterioro de créditos de Ajustes de cierre (D6).
--   HISTORIA · erp.bill_events: cada paso con su asiento; el último se deshace con su contraasiento.
--   PREVISIÓN (D8) · los efectos vivos entran en su vencimiento (los impagados, como cobros vencidos); el retraso
--           medio del cliente no cuenta la aceptación de un efecto como un cobro.
--   CUENTAS CONTROLADAS · 431, 441, 401 y 411 se mueven desde la Cartera de efectos (en modo estricto).
-- Pruebas: fase 90 (nueva), fases 31, 66 y 80. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------- Las remesas ----------
create table if not exists erp.bill_remittances (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies(id) on delete cascade,
  kind             text not null default 'collection' check (kind in ('collection')),   -- al cobro (el descuento, en la v0.64.1)
  bank_account_id  uuid not null references erp.gl_accounts(id),
  remit_date       date not null,
  entry_id         uuid not null references erp.journal_entries(id),
  description      text,
  cancelled_on     date,
  cancel_entry_id  uuid references erp.journal_entries(id),
  created_by       uuid default auth.uid(),
  created_at       timestamptz not null default now()
);
comment on table erp.bill_remittances is 'Practice remittances of bills sent to a bank for collection (no real bank files, ADR 0010).';

-- ---------- Los efectos ----------
create table if not exists erp.bills (
  id             uuid primary key default gen_random_uuid(),
  company_id     uuid not null references erp.companies(id) on delete cascade,
  direction      text not null check (direction in ('receivable', 'payable')),   -- a cobrar / a pagar
  instrument     text not null check (instrument in ('bill', 'promissory')),     -- letra de cambio / pagaré
  bill_no        text not null check (btrim(bill_no) <> ''),
  partner_id     uuid not null references erp.business_partners(id),
  issue_date     date not null,
  due_date       date not null,
  amount         numeric(15,2) not null check (amount > 0),
  status         text not null default 'portfolio'
                   check (status in ('portfolio', 'collection', 'paid', 'unpaid', 'recovered', 'cancelled')),
  expenses       numeric(15,2) not null default 0 check (expenses >= 0),   -- gastos del impagado repercutidos al cliente
  payment_id     uuid not null references erp.payments(id),                -- la aceptación (cobra o paga las facturas)
  remittance_id  uuid references erp.bill_remittances(id),
  created_by     uuid default auth.uid(),
  created_at     timestamptz not null default now(),
  check (due_date >= issue_date)
);
create unique index if not exists bills_no on erp.bills (company_id, direction, bill_no) where status <> 'cancelled';
create index if not exists bills_company on erp.bills (company_id, status, due_date);
create index if not exists bills_payment on erp.bills (payment_id);
create index if not exists bills_remittance on erp.bills (remittance_id) where remittance_id is not null;
comment on table erp.bills is 'Bills of exchange and promissory notes, receivable or payable, born from pending invoices (PGC 431/441, 401/411).';

create table if not exists erp.bill_events (
  id              uuid primary key default gen_random_uuid(),
  seq             bigint generated always as identity,   -- el orden de los pasos (en una transacción, now() no cambia)
  bill_id         uuid not null references erp.bills(id) on delete cascade,
  company_id      uuid not null references erp.companies(id) on delete cascade,
  event           text not null check (event in ('accept', 'remit', 'collect', 'pay', 'unpaid', 'recover')),
  event_date      date not null,
  from_status     text,
  to_status       text not null,
  entry_id        uuid references erp.journal_entries(id),
  fee             numeric(15,2) not null default 0,
  charged         boolean not null default false,
  cash_account_id uuid references erp.gl_accounts(id),
  undone_on       date,
  undo_entry_id   uuid references erp.journal_entries(id),
  created_by      uuid default auth.uid(),
  created_at      timestamptz not null default now()
);
create index if not exists bill_events_bill on erp.bill_events (bill_id, seq);
create index if not exists bill_events_entry on erp.bill_events (entry_id) where entry_id is not null;
create index if not exists bill_events_company on erp.bill_events (company_id);
create index if not exists bill_remittances_entry on erp.bill_remittances (entry_id);
create index if not exists bill_remittances_company on erp.bill_remittances (company_id);
create index if not exists bill_remittances_bank on erp.bill_remittances (bank_account_id);
create index if not exists bill_remittances_cancel on erp.bill_remittances (cancel_entry_id) where cancel_entry_id is not null;
create index if not exists bills_partner on erp.bills (partner_id);
create index if not exists bill_events_cash on erp.bill_events (cash_account_id) where cash_account_id is not null;
create index if not exists bill_events_undo on erp.bill_events (undo_entry_id) where undo_entry_id is not null;

-- Solo se leen desde la web: se escriben con las funciones de abajo
alter table erp.bills enable row level security;
alter table erp.bill_events enable row level security;
alter table erp.bill_remittances enable row level security;
drop policy if exists read on erp.bills;
drop policy if exists read on erp.bill_events;
drop policy if exists read on erp.bill_remittances;
create policy read on erp.bills for select to authenticated using (erp.can_read(company_id));
create policy read on erp.bill_events for select to authenticated using (erp.can_read(company_id));
create policy read on erp.bill_remittances for select to authenticated using (erp.can_read(company_id));
revoke all on erp.bills, erp.bill_events, erp.bill_remittances from anon, public;
grant select on erp.bills, erp.bill_events, erp.bill_remittances to authenticated;

-- ---------- Cuentas ----------
-- La raíz de las cuentas de efectos del tercero: 431 cliente · 441 deudor · 401 proveedor · 411 acreedor
create or replace function erp.bill_root(p_direction text, p_partner_type text) returns text
language sql immutable as $$
  select case
    when p_direction = 'receivable' and p_partner_type = 'customer' then '431'
    when p_direction = 'receivable' and p_partner_type = 'debtor'   then '441'
    when p_direction = 'payable'    and p_partner_type = 'vendor'   then '401'
    when p_direction = 'payable'    and p_partner_type = 'creditor' then '411'
  end;
$$;

-- La subcuenta de un estado (0 cartera · 2 gestión de cobro · 5 impagado; las de pagar no tienen estados)
create or replace function erp.bill_account(p_company uuid, p_root text, p_state text) returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare v_prefix text; v_name text;
begin
  if p_root in ('401', '411') then
    v_prefix := p_root;
    v_name := case p_root when '401' then 'Proveedores, efectos comerciales a pagar' else 'Acreedores, efectos comerciales a pagar' end;
  else
    v_prefix := p_root || case p_state when 'portfolio' then '0' when 'collection' then '2' when 'unpaid' then '5' end;
    v_name := case p_root when '431' then '' else 'Deudores, ' end
              || case p_state when 'portfolio' then 'efectos comerciales en cartera'
                              when 'collection' then 'efectos comerciales en gestión de cobro'
                              when 'unpaid' then 'efectos comerciales impagados' end;
    v_name := upper(left(v_name, 1)) || substr(v_name, 2);
  end if;
  return erp.adjust_account(p_company, v_prefix, v_name);
end $$;
revoke all on function erp.bill_account(uuid, text, text) from public, anon, authenticated;

-- Una cuenta de caja o banco (57) que admite movimientos
create or replace function erp.bill_cash(p_company uuid, p_no text) returns erp.gl_accounts
language plpgsql stable security definer set search_path = erp, public as $$
declare v erp.gl_accounts;
begin
  select * into v from erp.gl_accounts where company_id = p_company and account_no = btrim(p_no) and account_type = 'posting';
  if not found or left(v.account_no, 2) <> '57' then raise exception 'Choose a cash or bank account (57)'; end if;
  if v.blocked then raise exception 'Account % is blocked', v.account_no; end if;
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v.id and not ca.active) then
    raise exception 'Cash account % is closed', v.account_no;
  end if;
  return v;
end $$;
revoke all on function erp.bill_cash(uuid, text) from public, anon, authenticated;

-- El asiento de un paso: líneas [{a: cuenta, d, c, p: tercero}]
create or replace function erp.bill_post(p_company uuid, p_date date, p_desc text, p_doc text, p_lines jsonb,
                                         out entry_id uuid, out entry_no int)
language plpgsql security definer set search_path = erp, public as $$
declare v_fy uuid; v_n int := 0; x jsonb;
begin
  select id into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', p_date; end if;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (p_company, v_fy, p_date, left(p_desc, 250), left(p_doc, 60)) returning id into entry_id;
  for x in select * from jsonb_array_elements(p_lines) loop
    if coalesce((x->>'d')::numeric, 0) = 0 and coalesce((x->>'c')::numeric, 0) = 0 then continue; end if;
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
    values (entry_id, p_company, v_n, (x->>'a')::uuid, coalesce((x->>'d')::numeric, 0), coalesce((x->>'c')::numeric, 0),
            (x->>'p')::uuid);
  end loop;
  entry_no := erp.post_entry(entry_id);
end $$;
revoke all on function erp.bill_post(uuid, date, text, text, jsonb) from public, anon, authenticated;

-- El nombre de un efecto en los asientos y la previsión: «Letra L-7» / «Pagaré P-3»
create or replace function erp.bill_label(p_instrument text, p_no text) returns text
language sql immutable as $$
  select case p_instrument when 'bill' then 'Letra ' else 'Pagaré ' end || p_no;
$$;

-- El último paso vivo de un efecto (para las fechas y para deshacer)
create or replace function erp.bill_last_event(p_bill uuid) returns erp.bill_events
language sql stable as $$
  select * from erp.bill_events where bill_id = p_bill and undone_on is null order by seq desc limit 1;
$$;

-- Lee un efecto para cambiarlo: existe, se puede escribir, la fecha no va hacia atrás
create or replace function erp.open_bill(p_bill uuid, p_date date) returns erp.bills
language plpgsql security definer set search_path = erp, public as $$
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
end $$;
revoke all on function erp.open_bill(uuid, date) from public, anon, authenticated;

-- ---------- Crear un efecto desde las facturas pendientes (D1) ----------
--   p: {company_id, direction, instrument, bill_no, partner_id, issue_date, due_date, description,
--       applications: [{invoice_id, amount}]}
create or replace function erp.create_bill(p jsonb)
returns table(bill_id uuid, entry_no integer)
language plpgsql security definer set search_path = erp, public set jit = off as $$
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
end $$;

-- ---------- Remesa al cobro (D3): varios efectos en cartera a un banco ----------
create or replace function erp.remit_bills(p_company uuid, p_bank_account_no text, p_date date, p_bills uuid[],
                                           p_description text default null)
returns table(remittance_id uuid, entry_no integer)
language plpgsql security definer set search_path = erp, public set jit = off as $$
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
end $$;

-- ---------- Cobrar o pagar un efecto al vencimiento ----------
--   a cobrar en cartera: 57 D / 4310 H · en gestión: 572 D (neto) + 626 D (comisión) / 4312 H (el banco de la remesa)
--   a pagar: 401 D (+ 626 D comisión) / 57 H
create or replace function erp.settle_bill(p_bill uuid, p_date date, p_cash_account_no text default null, p_fee numeric default 0)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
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
end $$;

-- ---------- Impagado (D5) ----------
--   en cartera: 4315 D / 4310 H · en gestión: 4315 D / 4312 H y la comisión de devolución: 626 D / 572 H, o
--   repercutida al cliente: 4315 D / 572 H (pendiente de validar, A3)
create or replace function erp.bill_unpaid(p_bill uuid, p_date date, p_fee numeric default 0, p_charge boolean default false)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v      erp.bills;
  v_root text;
  v_pn   text;
  v_fee  numeric := round(coalesce(p_fee, 0), 2);
  v_bank uuid;
  v_e    record;
begin
  v := erp.open_bill(p_bill, p_date);
  if v.direction <> 'receivable' then raise exception 'Only receivable bills can be unpaid'; end if;
  if v.status not in ('portfolio', 'collection') then raise exception 'This bill is not pending (status %)', v.status; end if;
  if p_date < v.due_date then raise exception 'A bill is unpaid only from its due date (%)', v.due_date; end if;
  if v_fee < 0 then raise exception 'The bank fee cannot be negative'; end if;
  if v_fee > 0 and v.status <> 'collection' then raise exception 'Bank fees only apply to bills sent to the bank'; end if;
  select erp.bill_root(v.direction, bp.partner_type), bp.name into v_root, v_pn from erp.business_partners bp where bp.id = v.partner_id;
  select r.bank_account_id into v_bank from erp.bill_remittances r where r.id = v.remittance_id;

  select * into v_e from erp.bill_post(v.company_id, p_date,
    'Impagado ' || erp.bill_label(v.instrument, v.bill_no) || ' · ' || v_pn, v.bill_no, jsonb_build_array(
      jsonb_build_object('a', erp.bill_account(v.company_id, v_root, 'unpaid'),
                         'd', v.amount + case when p_charge then v_fee else 0 end, 'p', v.partner_id),
      jsonb_build_object('a', erp.adjust_account(v.company_id, '626', 'Servicios bancarios y similares'),
                         'd', case when p_charge then 0 else v_fee end),
      jsonb_build_object('a', erp.bill_account(v.company_id, v_root, v.status), 'c', v.amount, 'p', v.partner_id),
      jsonb_build_object('a', v_bank, 'c', v_fee)));

  update erp.bills set status = 'unpaid', expenses = case when p_charge then v_fee else 0 end where id = v.id;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, fee, charged, cash_account_id)
  values (v.id, v.company_id, 'unpaid', p_date, v.status, 'unpaid', v_e.entry_id, v_fee, coalesce(p_charge, false) and v_fee > 0, v_bank);
  return v_e.entry_no;
end $$;

-- ---------- Cobrar un impagado: 57 D / 4315 H (con los gastos repercutidos) ----------
create or replace function erp.recover_bill(p_bill uuid, p_date date, p_cash_account_no text)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v erp.bills; v_cash erp.gl_accounts; v_root text; v_pn text; v_e record;
begin
  v := erp.open_bill(p_bill, p_date);
  if v.status <> 'unpaid' then raise exception 'Only unpaid bills can be recovered'; end if;
  v_cash := erp.bill_cash(v.company_id, p_cash_account_no);
  select erp.bill_root(v.direction, bp.partner_type), bp.name into v_root, v_pn from erp.business_partners bp where bp.id = v.partner_id;
  select * into v_e from erp.bill_post(v.company_id, p_date,
    'Cobro del impagado ' || erp.bill_label(v.instrument, v.bill_no) || ' · ' || v_pn, v.bill_no, jsonb_build_array(
      jsonb_build_object('a', v_cash.id, 'd', v.amount + v.expenses),
      jsonb_build_object('a', erp.bill_account(v.company_id, v_root, 'unpaid'), 'c', v.amount + v.expenses, 'p', v.partner_id)));
  update erp.bills set status = 'recovered' where id = v.id;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, cash_account_id)
  values (v.id, v.company_id, 'recover', p_date, 'unpaid', 'recovered', v_e.entry_id, v_cash.id);
  return v_e.entry_no;
end $$;

-- ---------- Deshacer el último paso de un efecto (con su contraasiento) ----------
--   la aceptación: anula el cobro o pago sin dinero (la factura vuelve a estar pendiente) y el efecto queda anulado;
--   la remesa no se deshace efecto a efecto: se deshace la remesa entera
create or replace function erp.undo_bill_step(p_bill uuid, p_date date default null, p_reason text default null)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v erp.bills; v_last erp.bill_events; v_date date; v_no int;
begin
  select * into v from erp.bills where id = p_bill for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Bill not found (or no permission)'; end if;
  if v.status = 'cancelled' then raise exception 'This bill is already cancelled'; end if;
  v_last := erp.bill_last_event(v.id);
  if v_last.event = 'remit' then raise exception 'This bill is in a remittance: undo the remittance'; end if;
  v_date := coalesce(p_date, v_last.event_date);

  perform set_config('erp.bill_engine', 'on', true);
  if v_last.event = 'accept' then
    perform set_config('erp.payment_engine', 'on', true);
    v_no := erp.cancel_payment(v.payment_id, v_date, coalesce(nullif(btrim(p_reason), ''), 'Efecto anulado'));
    perform set_config('erp.payment_engine', 'off', true);
    update erp.bills set status = 'cancelled' where id = v.id;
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

-- ---------- Deshacer una remesa entera (sus efectos vuelven a cartera) ----------
create or replace function erp.undo_remittance(p_remittance uuid, p_date date default null, p_reason text default null)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v erp.bill_remittances; v_no int;
begin
  select * into v from erp.bill_remittances where id = p_remittance for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Remittance not found (or no permission)'; end if;
  if v.cancelled_on is not null then raise exception 'This remittance is already undone'; end if;
  if exists (select 1 from erp.bills b where b.remittance_id = v.id and b.status <> 'collection') then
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

-- Los pasos de un efecto no se anulan sueltos desde el diario: se deshacen en la Cartera de efectos
create or replace function erp.tg_entry_bill_reverse() returns trigger
language plpgsql set jit = off as $$
begin
  if new.reversal_of is not null and coalesce(current_setting('erp.bill_engine', true), '') <> 'on'
     and (exists (select 1 from erp.bill_events where entry_id = new.reversal_of and undone_on is null)
          or exists (select 1 from erp.bill_remittances where entry_id = new.reversal_of and cancelled_on is null)) then
    raise exception 'This entry belongs to a bill: undo it from the bill portfolio';
  end if;
  return new;
end $$;
drop trigger if exists entry_bill_reverse on erp.journal_entries;
create trigger entry_bill_reverse before insert on erp.journal_entries
  for each row execute function erp.tg_entry_bill_reverse();

-- Las piezas internas no se llaman desde fuera
revoke all on function erp.bill_root(text, text), erp.bill_label(text, text), erp.bill_last_event(uuid), erp.tg_entry_bill_reverse()
  from public, anon, authenticated;

-- Lo que puede llamar la web
revoke all on function erp.create_bill(jsonb), erp.remit_bills(uuid, text, date, uuid[], text),
  erp.settle_bill(uuid, date, text, numeric), erp.bill_unpaid(uuid, date, numeric, boolean),
  erp.recover_bill(uuid, date, text), erp.undo_bill_step(uuid, date, text), erp.undo_remittance(uuid, date, text)
  from public, anon;
grant execute on function erp.create_bill(jsonb), erp.remit_bills(uuid, text, date, uuid[], text),
  erp.settle_bill(uuid, date, text, numeric), erp.bill_unpaid(uuid, date, numeric, boolean),
  erp.recover_bill(uuid, date, text), erp.undo_bill_step(uuid, date, text), erp.undo_remittance(uuid, date, text)
  to authenticated;

-- ---------- Cuentas controladas: las mueve la Cartera de efectos ----------
insert into erp.control_rules (account_prefix, modules, side, note, note_en) values
('431', '{bills}', 'both', 'Clientes, efectos comerciales a cobrar: los mueven la aceptación, la remesa, el cobro y el impagado de cada efecto.', 'Customers, bills receivable: posted by the acceptance, remittance, collection and dishonour of each bill.'),
('441', '{bills}', 'both', 'Deudores, efectos comerciales a cobrar: los mueve la Cartera de efectos.', 'Debtors, bills receivable: posted by the bill portfolio.'),
('401', '{bills}', 'both', 'Proveedores, efectos comerciales a pagar: los mueven la aceptación y el pago de cada efecto.', 'Suppliers, bills payable: posted by the acceptance and payment of each bill.'),
('411', '{bills}', 'both', 'Acreedores, efectos comerciales a pagar: los mueve la Cartera de efectos.', 'Creditors, bills payable: posted by the bill portfolio.')
on conflict (account_prefix) do update set modules = excluded.modules, side = excluded.side, note = excluded.note, note_en = excluded.note_en;

-- ---------- Funciones que ya existían y cambian ----------

-- 0106 · una aceptación de efecto no se anula desde Cobros y pagos
CREATE OR REPLACE FUNCTION erp.cancel_payment(p_payment uuid, p_date date DEFAULT NULL::date, p_reason text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_p   erp.payments;
  v_no  int;
begin
  select * into v_p from erp.payments where id = p_payment;
  if not found or not erp.can_write(v_p.company_id) then raise exception 'Payment not found (or no permission)'; end if;
  if v_p.cancel_entry_id is not null or v_p.cancelled_on is not null then raise exception 'This payment is already cancelled'; end if;
  -- 0106 · la aceptación de un efecto se deshace en la Cartera de efectos (si no, el efecto seguiría vivo)
  if coalesce(current_setting('erp.bill_engine', true), '') <> 'on' and exists (select 1 from erp.bills b where b.payment_id = v_p.id) then
    raise exception 'This payment is a bill: undo it from the bill portfolio';
  end if;

  if v_p.linked then
    -- 0103 · H-011: antes se borraba (y con él, qué facturas pagaba). Ahora se marca: el asiento manual se queda como
    -- estaba y las aplicaciones quedan desaplicadas con fecha y usuario
    update erp.payments set cancelled_on = coalesce(p_date, current_date), cancelled_by = auth.uid(),
                            cancel_reason = nullif(btrim(p_reason), '')
    where id = v_p.id;
    -- el vínculo era un error desde el principio: deja de contar desde la fecha del pago (no hay contraasiento)
    update erp.payment_applications set unapplied_on = v_p.payment_date, unapplied_by = auth.uid()
    where payment_id = v_p.id;
    return null;
  end if;

  perform set_config('erp.payment_engine', 'on', true);
  v_no := erp.reverse_entry(v_p.entry_id, coalesce(p_date, v_p.payment_date), coalesce(nullif(btrim(p_reason), ''), 'Pago anulado'));
  perform set_config('erp.payment_engine', 'off', true);
  update erp.payments set cancel_entry_id = (select reversed_by from erp.journal_entries where id = v_p.entry_id),
                          cancelled_on = coalesce(p_date, v_p.payment_date), cancelled_by = auth.uid(),
                          cancel_reason = nullif(btrim(p_reason), '')
  where id = v_p.id;
  update erp.payment_applications set unapplied_on = coalesce(p_date, v_p.payment_date), unapplied_by = auth.uid()
  where payment_id = v_p.id;
  return v_no;
end $function$
;

-- 0106 · los asientos de la Cartera de efectos no son manuales
CREATE OR REPLACE FUNCTION erp.entry_is_manual(p_entry uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select e.entry_type = 'normal' and e.reversal_of is null and e.reversed_by is null and e.import_batch_id is null
     and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
     and not exists (select 1 from erp.tax_settlements s where s.entry_id = e.id)
     and not exists (select 1 from erp.pro_rata p where p.entry_id = e.id)
     and not exists (select 1 from erp.year_closings c where e.id in (c.closing_pl_entry_id, c.closing_entry_id, c.opening_entry_id))
     and not exists (select 1 from erp.payments py where py.entry_id = e.id and not py.linked)
     and not exists (select 1 from erp.asset_depreciations d where d.entry_id = e.id)
     and not exists (select 1 from erp.fixed_assets fa where fa.disposal_entry_id = e.id)
     and not exists (select 1 from erp.asset_events ae where ae.entry_id = e.id)   -- v0.37.0
     -- v0.36.0: periodificaciones y deterioros
     and not exists (select 1 from erp.accruals ac where e.id in (ac.entry_id, ac.reversal_entry_id))
     and not exists (select 1 from erp.receivable_impairments ri where e.id in (ri.entry_id, ri.end_entry_id))
     -- v0.37.0: provisiones
     and not exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
     and not exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id)   -- v0.37.0: inventario
     and not exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))   -- v0.38.0
     and not exists (select 1 from erp.corporate_tax_returns ct where e.id in (ct.current_entry_id, ct.deferred_entry_id))   -- v0.41.0
     and not exists (select 1 from erp.equity_operations eo where e.id = any (eo.entry_ids))   -- v0.42.0
     and not exists (select 1 from erp.loan_events le where le.entry_id = e.id)   -- v0.43.0
     and not exists (select 1 from erp.grant_events ge where ge.entry_id = e.id)   -- v0.44.0
     and not exists (select 1 from erp.bill_events be where be.entry_id = e.id)     -- v0.64.0: efectos
     and not exists (select 1 from erp.bill_remittances br where br.entry_id = e.id)
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- 0106 · el retraso medio no cuenta la aceptación de un efecto como un cobro
CREATE OR REPLACE FUNCTION erp.partner_payment_delay(p_partner uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select greatest(0, coalesce(round(sum((p.payment_date - coalesce(i.due_date, i.invoice_date)) * a.amount)
                                      / nullif(sum(a.amount), 0)), 0))::int
  from erp.payment_applications a
  join erp.payments p on p.id = a.payment_id
  join erp.invoices i on i.id = a.invoice_id
  where i.partner_id = p_partner and erp.can_read(i.company_id)
    and p.cancelled_on is null and p.cancel_entry_id is null and a.unapplied_on is null
    and not exists (select 1 from erp.bills b where b.payment_id = p.id);   -- 0106: aceptar un efecto no es cobrar
$function$
;

-- 0106 · el borrado de la empresa, con los efectos
CREATE OR REPLACE FUNCTION erp.purge_company_step(p_company uuid, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_ids  uuid[];
  v_left int;
begin
  perform set_config('erp.deleting_company', 'on', true);   -- solo dura esta transacción

  -- Documentos que apuntan a asientos (en la primera tanda; en las siguientes ya no hay nada)
  delete from erp.grants                 where company_id = p_company;   -- v0.44.0 (sus movimientos, en cascada)
  delete from erp.loans                  where company_id = p_company;   -- v0.43.0 (su cuadro y sus movimientos, en cascada)
  delete from erp.equity_operations      where company_id = p_company;   -- v0.42.0
  delete from erp.corporate_tax_returns  where company_id = p_company;   -- v0.41.0 (sus ajustes, en cascada)
  delete from erp.payroll_runs           where company_id = p_company;   -- v0.38.0 (las nóminas de cada empleado, en cascada)
  delete from erp.employees              where company_id = p_company;   -- v0.38.0
  delete from erp.inventory_counts       where company_id = p_company;   -- v0.37.0 (sus líneas, en cascada)
  delete from erp.provision_movements    where company_id = p_company;   -- v0.37.0
  delete from erp.provisions             where company_id = p_company;   -- v0.37.0
  delete from erp.receivable_writeoffs   where company_id = p_company;   -- v0.36.0 (antes que los pagos)
  delete from erp.receivable_impairments where company_id = p_company;   -- v0.36.0
  delete from erp.accruals               where company_id = p_company;   -- v0.36.0
  delete from erp.asset_depreciations where company_id = p_company;
  delete from erp.fixed_assets    where company_id = p_company;
  delete from erp.bank_statements where company_id = p_company;   -- 0105 (sus líneas y parejas, en cascada; apuntan a apuntes)
  delete from erp.cash_transfers  where company_id = p_company;   -- v0.62.0 (apuntan a asientos)
  delete from erp.bills           where company_id = p_company;   -- 0106 (sus pasos, en cascada; antes que los pagos)
  delete from erp.bill_remittances where company_id = p_company;  -- 0106
  delete from erp.payments        where company_id = p_company;   -- sus aplicaciones, en cascada
  delete from erp.year_closings   where company_id = p_company;
  delete from erp.pro_rata        where company_id = p_company;
  delete from erp.tax_settlements where company_id = p_company;
  delete from erp.invoices        where company_id = p_company;   -- sus líneas, en cascada

  -- Tanda de asientos (los más recientes primero) + su pareja de anulación
  with b as (
    select id, reversal_of, reversed_by from erp.journal_entries
    where company_id = p_company
    order by posting_date desc, entry_no desc nulls first
    limit greatest(p_batch, 1)
  )
  select array_agg(distinct x) into v_ids
  from (select id from b
        union all select reversal_of from b where reversal_of is not null
        union all select reversed_by from b where reversed_by is not null) s(x);

  if v_ids is not null then
    delete from erp.journal_lines   where entry_id = any (v_ids);
    delete from erp.journal_entries where id = any (v_ids);
  end if;

  select count(*)::int into v_left from erp.journal_entries where company_id = p_company;
  if v_left = 0 then
    delete from erp.import_lines where company_id = p_company;
    delete from erp.companies    where id = p_company;
  end if;

  perform set_config('erp.deleting_company', 'off', true);
  return v_left;
end $function$
;

-- 0106 · la previsión de tesorería, con los efectos
CREATE OR REPLACE FUNCTION erp.cash_forecast_rows(p_company uuid, p_date date, p_mode text)
 RETURNS TABLE(line text, flow_date date, amount numeric, estimated boolean, doc_id uuid, doc text, partner text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
#variable_conflict use_column
declare
  v_date  date := coalesce(p_date, current_date);
  v_ws    date := date_trunc('week', coalesce(p_date, current_date))::date;   -- el lunes de la semana (H5)
  v_end   date;
  v_bal   numeric;
  v_run   record;
  v_net   numeric; v_ss numeric; v_irpf numeric; v_old numeric; v_new numeric; v_pref text; v_line text;
  m       date;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed'; end if;
  if p_mode not in ('due', 'delay') then raise exception 'Invalid forecast mode: %', p_mode; end if;
  v_end := v_ws + 13 * 7 - 1;

  -- Saldo inicial: las fichas de caja y banco abiertas · crédito: descubiertos y lo que queda de las pólizas
  return query
  select 'opening'::text, null::date, coalesce(sum(erp.cash_balance(ca.gl_account_id, v_date)), 0), false, null::uuid, null::text, null::text
  from erp.cash_accounts ca where ca.company_id = p_company and ca.active and ca.kind in ('cash', 'bank');
  return query
  select 'credit'::text, null::date, coalesce(sum(case when ca.kind = 'bank' then ca.limit_amount
                                           else greatest(0, ca.limit_amount + erp.cash_balance(ca.gl_account_id, v_date)) end), 0),
         false, null::uuid, null::text, null::text
  from erp.cash_accounts ca where ca.company_id = p_company and ca.active and ca.kind in ('bank', 'credit_line');

  -- Cobros y pagos de las partidas abiertas (H1, H2)
  return query
  select case when o.invoice_type = 'sale' and o.due_date < v_date then 'overdue_collections'
              when o.invoice_type = 'sale' then 'collections' else 'payments' end,
         case when o.invoice_type = 'sale' and o.due_date < v_date then o.due_date
              when o.invoice_type = 'sale' and p_mode = 'delay' then o.due_date + erp.partner_payment_delay(o.partner_id)
              when o.invoice_type = 'sale' then o.due_date
              else greatest(o.due_date, v_date) end,
         (case when o.invoice_type = 'sale' then o.pending else -o.pending end)::numeric,
         false, o.invoice_id, coalesce(o.external_document_no, o.invoice_no), o.partner_name
  from erp.open_items(p_company, v_date) o
  where abs(o.pending) > 0.005;

  -- 0106 · los efectos vivos (D8): a cobrar, en su vencimiento (los impagados, como cobros vencidos, con los gastos
  -- repercutidos); a pagar, en su vencimiento. El banco cobra la remesa al vencimiento: no cambia la fecha.
  return query
  select case when b.direction = 'receivable' and (b.status = 'unpaid' or b.due_date < v_date) then 'overdue_collections'
              when b.direction = 'receivable' then 'collections' else 'payments' end,
         case when b.direction = 'payable' then greatest(b.due_date, v_date) else b.due_date end,
         (case when b.direction = 'receivable' then b.amount + b.expenses else -b.amount end)::numeric,
         false, b.id, erp.bill_label(b.instrument, b.bill_no), bp.name
  from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
  where b.company_id = p_company and b.status in ('portfolio', 'collection', 'unpaid') and b.issue_date <= v_date;

  -- Cuotas de préstamos y leasing
  return query
  select 'loans'::text, s.due_date, -s.payment::numeric, false, l.id, coalesce(l.description, l.kind) || ' · ' || s.n, null::text
  from erp.loan_schedule s join erp.loans l on l.id = s.loan_id
  where s.company_id = p_company and s.due_date between v_date and v_end;

  -- IVA/IGIC liquidado sin pagar (4750) y retenciones (4751): lo del trimestre anterior, en su plazo (vencido: ya);
  -- lo del trimestre en curso, en el suyo
  for v_pref, v_line in select * from (values ('4750', 'tax'), ('4751', 'withholdings')) x loop
    select * into v_old, v_new from erp.forecast_split(p_company, v_pref, v_date, date_trunc('quarter', v_date)::date);
    if v_old > 0.005 then
      return query select v_line, greatest(v_date, erp.quarter_tax_deadline((date_trunc('quarter', v_date) - interval '1 day')::date)),
                          -v_old, false, null::uuid, v_pref, null::text;
    end if;
    if v_new > 0.005 then
      return query select v_line, erp.quarter_tax_deadline(v_date), -v_new, false, null::uuid, v_pref, null::text;
    end if;
  end loop;
  -- H6 · el IVA/IGIC del trimestre en curso, estimado: 477 − 472 a la fecha (a devolver no cuenta)
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where g.company_id = p_company and (g.account_no like '477%' or g.account_no like '472%') and e.status = 'posted'
    and e.posting_date <= v_date and v_date between fy.starting_date and fy.ending_date;
  if v_bal > 0.005 then
    return query select 'tax'::text, erp.quarter_tax_deadline(v_date), -v_bal, true, null::uuid, '477 − 472'::text, null::text;
  end if;

  -- Seguridad Social (476): lo de antes de este mes, a fin de mes; lo de este mes, a fin del siguiente ·
  -- sueldos pendientes (465): ya
  select * into v_old, v_new from erp.forecast_split(p_company, '476', v_date, date_trunc('month', v_date)::date);
  if v_old > 0.005 then
    return query select 'social_security'::text, (date_trunc('month', v_date) + interval '1 month - 1 day')::date,
                        -v_old, false, null::uuid, '476'::text, null::text;
  end if;
  if v_new > 0.005 then
    return query select 'social_security'::text, (date_trunc('month', v_date) + interval '2 months - 1 day')::date,
                        -v_new, false, null::uuid, '476'::text, null::text;
  end if;
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where g.company_id = p_company and g.account_no like '465%' and e.status = 'posted' and e.posting_date <= v_date
    and v_date between fy.starting_date and fy.ending_date;
  if v_bal > 0.005 then
    return query select 'payroll'::text, v_date, -v_bal, false, null::uuid, '465'::text, null::text;
  end if;

  -- H3 · las nóminas de los meses que vienen, repitiendo la última (neto a fin de mes, Seguridad Social al mes
  -- siguiente, IRPF en el plazo de su trimestre)
  select r.* into v_run from erp.payroll_runs r
  where r.company_id = p_company and r.status = 'posted' and r.period <= v_end order by r.period desc limit 1;
  if found then
    select coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '465%'), 0),
           coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '476%'), 0),
           coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '4751%'), 0)
      into v_net, v_ss, v_irpf
    from erp.journal_lines jl join erp.gl_accounts g on g.id = jl.gl_account_id where jl.entry_id = v_run.entry_id;
    m := (date_trunc('month', v_run.period) + interval '2 months - 1 day')::date;   -- el fin del mes siguiente
    while m <= v_end loop
      if m >= v_date and v_net > 0 then return query select 'payroll'::text, m, -v_net, true, null::uuid, to_char(m, 'MM/YYYY'), null::text; end if;
      if (date_trunc('month', m) + interval '2 months - 1 day')::date between v_date and v_end and v_ss > 0 then
        return query select 'social_security'::text, (date_trunc('month', m) + interval '2 months - 1 day')::date, -v_ss, true, null::uuid,
                                       to_char(m, 'MM/YYYY'), null::text;
      end if;
      if erp.quarter_tax_deadline(m) between v_date and v_end and v_irpf > 0 then
        return query select 'withholdings'::text, erp.quarter_tax_deadline(m), -v_irpf, true, null::uuid, to_char(m, 'MM/YYYY'), null::text;
      end if;
      m := (date_trunc('month', m) + interval '2 months - 1 day')::date;
    end loop;
  end if;

  -- Impuesto sobre Sociedades (4752): el 25 de julio (ejercicio natural)
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where g.company_id = p_company and g.account_no like '4752%' and e.status = 'posted' and e.posting_date <= v_date;
  if v_bal > 0.005 then
    return query select 'corporate_tax'::text,
      case when v_date <= make_date(extract(year from v_date)::int, 7, 25) then make_date(extract(year from v_date)::int, 7, 25)
           else make_date(extract(year from v_date)::int + 1, 7, 25) end, -v_bal, false, null::uuid, '4752'::text, null::text;
  end if;

  -- H4 · partidas manuales, con su repetición
  return query
  select 'manual'::text, d::date, i.amount::numeric, false, i.id, i.description, null::text
  from erp.cash_forecast_items i
  cross join lateral generate_series(i.item_date,
           case i.repeat when 'none' then i.item_date else least(coalesce(i.repeat_until, v_end), v_end) end,
           case i.repeat when 'weekly' then interval '1 week' else interval '1 month' end) d
  where i.company_id = p_company and d::date between v_date and v_end;

  return;
end $function$
;
