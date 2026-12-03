-- =====================================================================
-- 0103 · v0.62.0 · Tesorería I: las cuentas, los traspasos, los anticipos y el historial (ADR 0069)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (03-12-2026; diseño en el proyecto, diseno-v0.62.0.md, G1 a G4). Primera versión del módulo de
-- Tesorería (P-01). No cambia ningún asiento ya hecho.
--   CUENTAS DE TESORERÍA · erp.cash_accounts: la ficha de cada caja (570/571), cuenta corriente (572-575) o póliza de
--           crédito (5201), con banco, IBAN (siempre inventado), límite y si está activa. Se crean solas para las
--           subcuentas 570-575 (también las que ya existen: G4); la póliza se da de alta a mano.
--   CAJA (G1) · la caja en negativo ya no se podía contabilizar, en ninguno de los dos modos: la 570 bloquea los saldos
--           al revés desde la v0.13.0 (solo un diario importado puede traerla así, y entonces se señala). Se mantiene: es
--           más estricto que lo aprobado en el diseño. Lo nuevo es el aviso antes de registrar (erp.cash_check), también
--           para los traspasos. El límite de una cuenta corriente solo avisa (G2): un descubierto puede ser real.
--   TRASPASOS · erp.cash_transfers, erp.post_cash_transfer y erp.cancel_cash_transfer (con su contraasiento).
--   ANTICIPOS (G3, H-007) · la factura de anticipo (casilla «Es un anticipo») va a la 438 o a la 407, con su impuesto
--           (el cobro anticipado devenga el IVA: art. 75.Dos LIVA; en IGIC, la regla equivalente, pendiente de validar
--           por Diosvely). La factura final lo descuenta con una línea a esa cuenta, en negativo, que señala la factura de
--           anticipo: no se puede descontar más de lo pendiente ni con otro impuesto. Comprobación del auditor nueva:
--           «advances_ledger» (la 438 y la 407 solo se mueven desde estas facturas).
--   HISTORIAL (H-011) · anular un cobro o pago ya no borra nada: erp.payments gana cancelled_on, cancelled_by y
--           cancel_reason; erp.payment_applications, unapplied_on y unapplied_by. Las funciones que suman aplicaciones
--           solo cuentan las vigentes (partidas abiertas, flujos de efectivo, vinculación y comprobaciones).
-- Pruebas: fase 87 (nueva), fase 29 (H-011) y la guardiana (fase 80). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------- H-011 · el historial de cobros y pagos ----------
alter table erp.payments add column if not exists cancelled_on date;
alter table erp.payments add column if not exists cancelled_by uuid;
alter table erp.payments add column if not exists cancel_reason text;
alter table erp.payment_applications add column if not exists unapplied_on date;
alter table erp.payment_applications add column if not exists unapplied_by uuid;
-- Los pagos del módulo ya anulados (con contraasiento): su fecha de anulación
update erp.payments p set cancelled_on = ce.posting_date
from erp.journal_entries ce where ce.id = p.cancel_entry_id and p.cancelled_on is null;
update erp.payment_applications a set unapplied_on = p.cancelled_on
from erp.payments p where p.id = a.payment_id and p.cancelled_on is not null and a.unapplied_on is null;

-- ---------- Anticipos: la marca de la factura y de la línea que lo descuenta ----------
alter table erp.invoices add column if not exists is_advance boolean not null default false;
alter table erp.invoice_lines add column if not exists advance_invoice_id uuid references erp.invoices(id);
create index if not exists invoice_lines_advance on erp.invoice_lines (advance_invoice_id) where advance_invoice_id is not null;

-- ¿Es una factura de anticipo? La casilla, o la rectificativa de una factura de anticipo
create or replace function erp.invoice_is_advance(p jsonb) returns boolean
language sql stable set search_path = erp, public as $$
  select coalesce((p->>'is_advance')::boolean, false)
      or exists (select 1 from erp.invoices i where i.id = nullif(p->>'corrected_invoice_id', '')::uuid and i.is_advance);
$$;

-- Lo que queda por descontar de una factura de anticipo: su base − lo descontado en facturas − sus rectificativas
create or replace function erp.advance_pending(p_invoice uuid) returns numeric
language sql stable set search_path = erp, public as $$
  select i.total_base
       - coalesce((select sum(il.amount) from erp.invoice_lines il where il.advance_invoice_id = i.id), 0)
       - coalesce((select sum(il.amount) from erp.invoice_lines il join erp.invoices c on c.id = il.invoice_id
                   where c.corrected_invoice_id = i.id and c.document_kind = 'credit_memo'), 0)
  from erp.invoices i where i.id = p_invoice;
$$;

-- Las facturas de anticipo con algo pendiente (para elegir cuál descontar en la factura final)
create or replace function erp.pending_advances(p_company uuid, p_partner uuid default null, p_type text default null)
returns table (invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid,
               invoice_date date, total_base numeric, tax_code text, pending numeric, account_no text)
language sql stable set search_path = erp, public as $$
  select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, i.invoice_date, i.total_base,
         (select il.tax_code from erp.invoice_lines il where il.invoice_id = i.id order by il.line_no limit 1),
         erp.advance_pending(i.id),
         (select a.account_no from erp.invoice_lines il join erp.gl_accounts a on a.id = il.gl_account_id
          where il.invoice_id = i.id order by il.line_no limit 1)
  from erp.invoices i
  where i.company_id = p_company and erp.can_read(p_company) and i.is_advance and i.document_kind = 'invoice'
    and (p_partner is null or i.partner_id = p_partner) and (p_type is null or i.invoice_type = p_type)
    and erp.advance_pending(i.id) > 0.005
  order by i.invoice_date, i.invoice_no;
$$;

-- Una línea que descuenta un anticipo: del mismo tercero y tipo, a su cuenta, con su impuesto y sin pasarse
create or replace function erp.check_advance_line(p_company uuid, p_type text, p_partner uuid, p_invoice uuid,
                                                  p_account text, p_tax text, p_amount numeric, p_line int)
returns void language plpgsql stable set search_path = erp, public as $$
declare v erp.invoices; v_tax text; v_pending numeric;
begin
  select * into v from erp.invoices where id = p_invoice and company_id = p_company;
  if not found or not v.is_advance or v.document_kind <> 'invoice' then
    raise exception 'Line %: the invoice to deduct is not an advance invoice', p_line;
  end if;
  if v.partner_id <> p_partner or v.invoice_type <> p_type then
    raise exception 'Line %: the advance belongs to another partner', p_line;
  end if;
  if p_account !~ (case p_type when 'sale' then '^438' else '^407' end) then
    raise exception 'Line %: an advance is deducted on account % (advances)', p_line, case p_type when 'sale' then '438' else '407' end;
  end if;
  select il.tax_code into v_tax from erp.invoice_lines il where il.invoice_id = v.id order by il.line_no limit 1;
  if v_tax is distinct from p_tax then
    raise exception 'Line %: the advance was invoiced with %, deduct it with the same tax code', p_line, v_tax;
  end if;
  v_pending := erp.advance_pending(v.id);
  if round(p_amount, 2) > v_pending + 0.005 then
    raise exception 'Line %: only % of that advance is left to deduct', p_line, v_pending;
  end if;
end $$;

-- ---------- Las cuentas de tesorería ----------
create table if not exists erp.cash_accounts (
  id            uuid primary key default gen_random_uuid(),
  company_id    uuid not null references erp.companies(id) on delete cascade,
  gl_account_id uuid not null unique references erp.gl_accounts(id) on delete cascade,
  kind          text not null check (kind in ('cash', 'bank', 'credit_line')),
  bank_name     text,
  iban          text,                        -- siempre inventado: el Mini ERP es para practicar (política de datos)
  limit_amount  numeric(15,2) not null default 0 check (limit_amount >= 0),   -- descubierto autorizado o límite de la póliza
  active        boolean not null default true,
  created_at    timestamptz not null default now()
);
create index if not exists cash_accounts_company on erp.cash_accounts (company_id);
comment on table erp.cash_accounts is 'v0.62.0 · The record of each cash, bank or credit-line account (fictitious IBAN).';
alter table erp.cash_accounts enable row level security;
drop policy if exists read on erp.cash_accounts;
create policy read on erp.cash_accounts for select to authenticated using (erp.can_read(company_id));
revoke all on erp.cash_accounts from anon, public;
grant select on erp.cash_accounts to authenticated;   -- se escriben con erp.save_cash_account

-- Cada subcuenta nueva de caja o bancos (570-575) tiene su ficha desde el primer día
create or replace function erp.tg_cash_account_default() returns trigger
language plpgsql security definer set search_path = erp, public as $$
begin
  if new.account_type = 'posting' and new.account_no ~ '^57[0-5]' then
    insert into erp.cash_accounts (company_id, gl_account_id, kind)
    values (new.company_id, new.id, case when new.account_no ~ '^57[01]' then 'cash' else 'bank' end)
    on conflict (gl_account_id) do nothing;
  end if;
  return new;
end $$;
drop trigger if exists cash_account_default on erp.gl_accounts;
create trigger cash_account_default after insert on erp.gl_accounts for each row execute function erp.tg_cash_account_default();
-- G4: las que ya existen
insert into erp.cash_accounts (company_id, gl_account_id, kind)
select g.company_id, g.id, case when g.account_no ~ '^57[01]' then 'cash' else 'bank' end
from erp.gl_accounts g where g.account_type = 'posting' and g.account_no ~ '^57[0-5]'
on conflict (gl_account_id) do nothing;

-- Alta o cambio de una ficha (la póliza de crédito, 5201, se da de alta aquí)
create or replace function erp.save_cash_account(p jsonb) returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_acc     erp.gl_accounts;
  v_kind    text := coalesce(p->>'kind', 'bank');
  v_id      uuid;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to change this company'; end if;
  select * into v_acc from erp.gl_accounts where company_id = v_company and account_no = btrim(p->>'account_no') and account_type = 'posting';
  if not found then raise exception 'Account % does not exist', coalesce(p->>'account_no', ''); end if;
  if v_kind not in ('cash', 'bank', 'credit_line') then raise exception 'Invalid cash account type: %', v_kind; end if;
  if v_acc.account_no !~ (case v_kind when 'cash' then '^57[01]' when 'bank' then '^57[2-5]' else '^5201' end) then
    raise exception 'Account % cannot be a %', v_acc.account_no,
      case v_kind when 'cash' then 'cash account (570 or 571)' when 'bank' then 'bank account (572 to 575)' else 'credit line (5201)' end;
  end if;
  if coalesce((p->>'limit_amount')::numeric, 0) < 0 then raise exception 'The limit cannot be negative'; end if;
  insert into erp.cash_accounts (company_id, gl_account_id, kind, bank_name, iban, limit_amount, active)
  values (v_company, v_acc.id, v_kind, nullif(btrim(p->>'bank_name'), ''), nullif(upper(replace(p->>'iban', ' ', '')), ''),
          coalesce((p->>'limit_amount')::numeric, 0), coalesce((p->>'active')::boolean, true))
  on conflict (gl_account_id) do update set kind = excluded.kind, bank_name = excluded.bank_name, iban = excluded.iban,
    limit_amount = excluded.limit_amount, active = excluded.active
  returning id into v_id;
  return v_id;
end $$;

-- Saldo de una cuenta de tesorería a una fecha (el del ejercicio de esa fecha, con la apertura y sin el cierre)
create or replace function erp.cash_balance(p_account uuid, p_date date) returns numeric
language sql stable security definer set search_path = erp, public as $$
  select coalesce(sum(jl.debit - jl.credit), 0)
  from erp.journal_lines jl
  join erp.journal_entries e on e.id = jl.entry_id
  join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where jl.gl_account_id = p_account and erp.can_read(g.company_id)
    and e.status = 'posted' and e.entry_type <> 'closing' and e.posting_date <= p_date
    and p_date between fy.starting_date and fy.ending_date;
$$;

-- Lo que pasaría si sale este importe: { balance, after, kind, limit, warning } (warning: 'cash_negative' si la caja
-- queda en negativo; 'over_limit' si la cuenta corriente pasa su límite; null si no)
create or replace function erp.cash_check(p_company uuid, p_account_no text, p_date date, p_amount numeric) returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
declare v_acc erp.gl_accounts; v_ca erp.cash_accounts; v_bal numeric; v_after numeric; v_kind text;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed'; end if;
  select * into v_acc from erp.gl_accounts where company_id = p_company and account_no = p_account_no;
  if not found then return null; end if;
  select * into v_ca from erp.cash_accounts where gl_account_id = v_acc.id;
  v_kind := coalesce(v_ca.kind, case when v_acc.account_no ~ '^57[01]' then 'cash' else 'bank' end);
  v_bal := erp.cash_balance(v_acc.id, p_date);
  v_after := v_bal - coalesce(p_amount, 0);
  return jsonb_build_object('balance', v_bal, 'after', v_after, 'kind', v_kind, 'limit', coalesce(v_ca.limit_amount, 0),
    'warning', case when v_kind = 'cash' and v_after < -0.005 then 'cash_negative'
                    when v_kind <> 'cash' and v_after < -coalesce(v_ca.limit_amount, 0) - 0.005 then 'over_limit' end);
end $$;

-- ---------- Traspasos entre cuentas de tesorería ----------
create table if not exists erp.cash_transfers (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies(id) on delete cascade,
  transfer_date    date not null,
  from_account_id  uuid not null references erp.gl_accounts(id),
  to_account_id    uuid not null references erp.gl_accounts(id),
  amount           numeric(15,2) not null check (amount > 0),
  description      text,
  entry_id         uuid not null references erp.journal_entries(id),
  cancel_entry_id  uuid references erp.journal_entries(id),
  created_by       uuid default auth.uid(),
  created_at       timestamptz not null default now(),
  check (from_account_id <> to_account_id)
);
create index if not exists cash_transfers_company on erp.cash_transfers (company_id, transfer_date);
create index if not exists cash_transfers_from on erp.cash_transfers (from_account_id);
create index if not exists cash_transfers_to on erp.cash_transfers (to_account_id);
create index if not exists cash_transfers_entry on erp.cash_transfers (entry_id);
create index if not exists cash_transfers_cancel on erp.cash_transfers (cancel_entry_id) where cancel_entry_id is not null;
alter table erp.cash_transfers enable row level security;
drop policy if exists read on erp.cash_transfers;
create policy read on erp.cash_transfers for select to authenticated using (erp.can_read(company_id));
revoke all on erp.cash_transfers from anon, public;
grant select on erp.cash_transfers to authenticated;   -- se escriben con erp.post_cash_transfer

create or replace function erp.post_cash_transfer(p jsonb)
returns table (transfer_id uuid, entry_no int)
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'transfer_date')::date;
  v_amount  numeric := round((p->>'amount')::numeric, 2);
  v_from    erp.gl_accounts;
  v_to      erp.gl_accounts;
  v_fy      uuid;
  v_entry   uuid;
  v_desc    text;
  v_id      uuid;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_date is null then raise exception 'The transfer date is required'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The amount must be greater than zero'; end if;
  select g.* into v_from from erp.gl_accounts g join erp.cash_accounts ca on ca.gl_account_id = g.id
  where g.company_id = v_company and g.account_no = p->>'from_account_no' and ca.active;
  if not found then raise exception 'Choose an active cash account to transfer from'; end if;
  select g.* into v_to from erp.gl_accounts g join erp.cash_accounts ca on ca.gl_account_id = g.id
  where g.company_id = v_company and g.account_no = p->>'to_account_no' and ca.active;
  if not found then raise exception 'Choose an active cash account to transfer to'; end if;
  if v_from.id = v_to.id then raise exception 'Choose two different accounts'; end if;

  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;
  v_desc := coalesce(nullif(btrim(p->>'description'), ''), 'Traspaso ' || v_from.account_no || ' → ' || v_to.account_no);
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (v_company, v_fy, v_date, left(v_desc, 250)) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
    (v_entry, v_company, 1, v_to.id, v_amount, 0),
    (v_entry, v_company, 2, v_from.id, 0, v_amount);
  entry_no := erp.post_entry(v_entry);
  insert into erp.cash_transfers (company_id, transfer_date, from_account_id, to_account_id, amount, description, entry_id)
  values (v_company, v_date, v_from.id, v_to.id, v_amount, v_desc, v_entry) returning id into v_id;
  transfer_id := v_id;
  return next;
end $$;

create or replace function erp.cancel_cash_transfer(p_transfer uuid, p_date date default null, p_reason text default null)
returns int language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v erp.cash_transfers; v_no int;
begin
  select * into v from erp.cash_transfers where id = p_transfer;
  if not found or not erp.can_write(v.company_id) then raise exception 'Transfer not found (or no permission)'; end if;
  if v.cancel_entry_id is not null then raise exception 'This transfer is already cancelled'; end if;
  v_no := erp.reverse_entry(v.entry_id, coalesce(p_date, v.transfer_date), coalesce(nullif(btrim(p_reason), ''), 'Traspaso anulado'));
  update erp.cash_transfers set cancel_entry_id = (select reversed_by from erp.journal_entries where id = v.entry_id) where id = v.id;
  return v_no;
end $$;

revoke all on function erp.save_cash_account(jsonb), erp.post_cash_transfer(jsonb), erp.cancel_cash_transfer(uuid, date, text),
  erp.cash_check(uuid, text, date, numeric), erp.cash_balance(uuid, date),
  erp.pending_advances(uuid, uuid, text), erp.advance_pending(uuid), erp.invoice_is_advance(jsonb),
  erp.check_advance_line(uuid, text, uuid, uuid, text, text, numeric, int), erp.tg_cash_account_default() from public, anon;
grant execute on function erp.save_cash_account(jsonb), erp.post_cash_transfer(jsonb), erp.cancel_cash_transfer(uuid, date, text),
  erp.cash_check(uuid, text, date, numeric), erp.cash_balance(uuid, date), erp.pending_advances(uuid, uuid, text), erp.advance_pending(uuid),
  erp.invoice_is_advance(jsonb), erp.check_advance_line(uuid, text, uuid, uuid, text, text, numeric, int) to authenticated;

-- ---------- La lista de cobros y pagos, con su anulación ----------
create or replace view erp.v_payments with (security_invoker = true) as
select p.id, p.company_id, p.payment_type, p.partner_id, bp.name as partner_name, gp.account_no as partner_account_no,
       p.payment_date, g.account_no as cash_account_no, g.name as cash_account_name, p.amount, p.description,
       e.entry_no, fy.year as fiscal_year, p.linked, ce.entry_no as cancel_entry_no, ce.posting_date as cancel_date,
       (select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date)
        from erp.payment_applications a join erp.invoices i on i.id = a.invoice_id where a.payment_id = p.id) as invoices,
       p.cancelled_on, p.cancel_reason   -- 0103 · H-011
from erp.payments p
join erp.business_partners bp on bp.id = p.partner_id
left join erp.gl_accounts gp on gp.id = bp.gl_account_id
left join erp.gl_accounts g on g.id = p.cash_account_id
join erp.journal_entries e on e.id = p.entry_id
join erp.fiscal_years fy on fy.id = e.fiscal_year_id
left join erp.journal_entries ce on ce.id = p.cancel_entry_id;
revoke all on erp.v_payments from anon, public;
grant select on erp.v_payments to authenticated;

-- ---------- Comprobación nueva del auditor: los anticipos frente a la contabilidad ----------
insert into erp.audit_checks (code, sort, area, severity, title, title_en, why, why_en, fix, fix_en, screen, concept) values
('advances_ledger', 67, 'ledger', 'warning',
 'Anticipos frente a la contabilidad',
 'Advances against the books',
 'La 438 (anticipos de clientes) y la 407 (anticipos a proveedores) solo deben moverse con las facturas de anticipo y las facturas que los descuentan: así cada saldo tiene su factura, con su IVA o IGIC devengado. Un asiento manual deja un anticipo sin factura.',
 'Accounts 438 (advances from customers) and 407 (advances to vendors) should only be posted by advance invoices and the invoices that deduct them: so each balance has its invoice, with its VAT or IGIC accrued. A manual entry leaves an advance without an invoice.',
 'Registra el anticipo con una factura de anticipo (y anula el asiento manual), o descuéntalo en la factura final.',
 'Record the advance with an advance invoice (and reverse the manual entry), or deduct it in the final invoice.',
 'invoices', 'vat')
on conflict (code) do update set sort = excluded.sort, area = excluded.area, severity = excluded.severity,
  title = excluded.title, title_en = excluded.title_en, why = excluded.why, why_en = excluded.why_en,
  fix = excluded.fix, fix_en = excluded.fix_en, screen = excluded.screen, concept = excluded.concept;

-- ---------- Funciones que cambian (versión de 0103) ----------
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
end $function$;

CREATE OR REPLACE FUNCTION erp.post_payment(p jsonb)
 RETURNS TABLE(payment_id uuid, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_type    text := p->>'payment_type';
  v_date    date := (p->>'payment_date')::date;
  v_partner erp.business_partners;
  v_cash    erp.gl_accounts;
  v_fy      uuid;
  v_sum     numeric;
  v_entry   uuid;
  v_no      int;
  v_pay     uuid;
  v_docs    text;
  v_desc    text;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_type is null or v_type not in ('payment', 'collection') then raise exception 'Invalid payment type: %', v_type; end if;
  if v_date is null then raise exception 'The payment date is required'; end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found then raise exception 'Choose the partner of the payment'; end if;
  if v_partner.gl_account_id is null then raise exception 'Partner % has no posting account', v_partner.name; end if;
  if v_partner.partner_type <> all ((case v_type when 'payment' then array['vendor', 'creditor'] else array['customer', 'debtor'] end)) then
    raise exception 'A % needs a %', case v_type when 'payment' then 'payment' else 'collection' end,
      case v_type when 'payment' then 'vendor or creditor' else 'customer or debtor' end;
  end if;

  select * into v_cash from erp.gl_accounts
  where company_id = v_company and account_no = p->>'cash_account_no' and account_type = 'posting';
  if not found or left(v_cash.account_no, 2) <> '57' then
    raise exception 'Choose a cash or bank account (57)';
  end if;
  if v_cash.blocked then raise exception 'Account % is blocked', v_cash.account_no; end if;
  -- 0103 · Tesorería I: una cuenta de tesorería dada de baja no admite movimientos. (La caja en negativo ya la impide,
  -- en los dos modos, el bloqueo de saldos al revés de la 570 desde la v0.13.0: erp.tg_entry_check_inverse.)
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v_cash.id and not ca.active) then
    raise exception 'Cash account % is closed', v_cash.account_no;
  end if;

  v_sum := erp.check_payment_applications(v_company, v_partner.id, v_type, p->'applications');

  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;

  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id in (select (x->>'invoice_id')::uuid from jsonb_array_elements(p->'applications') x);
  v_desc := coalesce(nullif(btrim(p->>'description'), ''),
                     case v_type when 'payment' then 'Pago ' else 'Cobro ' end || 'factura ' || v_docs || ' · ' || v_partner.name);

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy, v_date, left(v_desc, 250), left(v_docs, 60))
  returning id into v_entry;
  -- Pago: el acreedor al Debe (se le debe menos) y el banco al Haber · Cobro: al revés
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  values
    (v_entry, v_company, 1, case v_type when 'payment' then v_partner.gl_account_id else v_cash.id end, v_sum, 0,
     case v_type when 'payment' then v_partner.id end),
    (v_entry, v_company, 2, case v_type when 'payment' then v_cash.id else v_partner.gl_account_id end, 0, v_sum,
     case v_type when 'collection' then v_partner.id end);
  v_no := erp.post_entry(v_entry);

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
  values (v_company, v_type, v_partner.id, v_date, v_cash.id, v_sum, v_desc, v_entry)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount)
  select v_pay, (x->>'invoice_id')::uuid, v_company, round((x->>'amount')::numeric, 2)
  from jsonb_array_elements(p->'applications') x;

  payment_id := v_pay; entry_no := v_no;
  return next;
end $function$;

CREATE OR REPLACE FUNCTION erp.open_items(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text, partner_account_no text, invoice_date date, posting_date date, due_date date, amount_due numeric, credited numeric, paid numeric, pending numeric, status text, days_overdue integer)
 LANGUAGE sql
 STABLE
AS $function$
  with d as (select coalesce(p_date, current_date) as d),
  base as (
    select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, bp.name, g.account_no,
           i.invoice_date, i.posting_date, coalesce(i.due_date, i.invoice_date) as due,
           i.total_amount - i.withholding_amount as due_amount,
           coalesce((select sum(c.total_amount - c.withholding_amount) from erp.invoices c
                     where c.corrected_invoice_id = i.id and c.posting_date <= d.d), 0) as credited,
           coalesce((select sum(a.amount) from erp.payment_applications a
                     join erp.payments p on p.id = a.payment_id
                     where a.invoice_id = i.id and p.payment_date <= d.d
                       and (p.cancel_entry_id is null
                            or (select ce.posting_date from erp.journal_entries ce where ce.id = p.cancel_entry_id) > d.d)
                       -- 0103 · H-011: una aplicación desaplicada (pago vinculado anulado) cuenta hasta el día anterior
                       and (a.unapplied_on is null or a.unapplied_on > d.d)), 0) as paid,
           d.d as at
    from erp.invoices i
    cross join d
    join erp.business_partners bp on bp.id = i.partner_id
    left join erp.gl_accounts g on g.id = bp.gl_account_id
    where i.company_id = p_company and i.document_kind = 'invoice' and i.posting_date <= d.d
  )
  select id, invoice_type, invoice_no, external_document_no, partner_id, name, account_no,
         invoice_date, posting_date, due,
         due_amount, credited, paid, due_amount + credited - paid,
         case when due_amount + credited - paid <= 0 then 'paid'
              when paid > 0 or credited <> 0 then 'partial' else 'pending' end,
         case when due_amount + credited - paid > 0 then greatest(at - due, 0) end
  from base;
$function$;

CREATE OR REPLACE FUNCTION erp.link_payment(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_e       erp.journal_entries;
  v_partner erp.business_partners;
  v_type    text;
  v_side    numeric;
  v_used    numeric;
  v_sum     numeric;
  v_cash    uuid;
  v_pay     uuid;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  select * into v_e from erp.journal_entries where id = (p->>'entry_id')::uuid and company_id = v_company;
  if not found or v_e.status <> 'posted' then raise exception 'Choose a posted entry of this company'; end if;
  if v_e.reversed_by is not null or v_e.reversal_of is not null then
    raise exception 'A reversed entry (or a reversal) cannot be linked as a payment';
  end if;
  if exists (select 1 from erp.invoices where entry_id = v_e.id)
     or exists (select 1 from erp.tax_settlements where entry_id = v_e.id)
     or exists (select 1 from erp.payments where entry_id = v_e.id and not linked) then
    raise exception 'Entry % was generated by a document: it cannot be linked as a payment', v_e.entry_no;
  end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found or v_partner.gl_account_id is null then raise exception 'Choose the partner of the payment'; end if;
  v_type := case when v_partner.partner_type in ('vendor', 'creditor') then 'payment' else 'collection' end;

  select coalesce(sum(case v_type when 'payment' then l.debit else l.credit end), 0) into v_side
  from erp.journal_lines l where l.entry_id = v_e.id and l.gl_account_id = v_partner.gl_account_id;
  select coalesce(sum(pa.amount), 0) into v_used
  from erp.payments py join erp.payment_applications pa on pa.payment_id = py.id
  where py.entry_id = v_e.id and py.cancel_entry_id is null and py.cancelled_on is null;   -- 0103 · H-011

  v_sum := erp.check_payment_applications(v_company, v_partner.id, v_type, p->'applications');
  if v_sum > v_side - v_used then
    raise exception 'Entry % only moves % on the account of % (% already linked)', v_e.entry_no, v_side, v_partner.name, v_used;
  end if;

  select l.gl_account_id into v_cash from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
  where l.entry_id = v_e.id and g.account_no like '57%' order by l.line_no limit 1;

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id, linked)
  values (v_company, v_type, v_partner.id, v_e.posting_date, v_cash, v_sum, v_e.description, v_e.id, true)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount)
  select v_pay, (x->>'invoice_id')::uuid, v_company, round((x->>'amount')::numeric, 2)
  from jsonb_array_elements(p->'applications') x;
  return v_pay;
end $function$;

CREATE OR REPLACE FUNCTION erp.cf_line_flows(p_company uuid, p_year integer)
 RETURNS TABLE(entry_id uuid, account_no text, account_name text, account_name_en text, flow numeric, home_line text, adjust_line text, direct_line text, in_result boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with base as (
    select l.entry_id, g.id as acc_id, g.account_no, g.name, g.name_en, -sum(l.debit - l.credit) as flow
    -- v0.52.2: primero los asientos del ejercicio (por su índice) y después sus apuntes
    from (select e.id from erp.journal_entries e
          where e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
            and e.company_id = p_company and erp.counts_in_reports(e.status, e.id) and e.entry_type = 'normal'
          offset 0) e
    join erp.journal_lines l on l.entry_id = e.id and l.company_id = p_company   -- v0.52.3
    join erp.gl_accounts g on g.id = l.gl_account_id
    where g.account_no not like '57%'
    group by l.entry_id, g.id, g.account_no, g.name, g.name_en
    having sum(l.debit - l.credit) <> 0),
  -- v0.52.2: la línea de flujos de cada cuenta se busca una vez por cuenta, no una vez por asiento
  maps as (
    select d.account_no, m.home_line, m.adjust_line, m.direct_line
    from (select distinct b.account_no from base b) d cross join lateral erp.cf_account_map(d.account_no) m),
  mb as (
    select b.*, m.home_line, m.adjust_line, m.direct_line from base b join maps m on m.account_no = b.account_no),
  -- a) facturas con bases de inversión o de financiación: la proporción de cada línea sobre la cuenta del tercero
  inv as (
    select i.id as invoice_id, i.entry_id, bp.gl_account_id as partner_acc
    from erp.invoices i join erp.business_partners bp on bp.id = i.partner_id
    where i.company_id = p_company and i.entry_id is not null),
  inv_acc as (
    select inv.invoice_id, inv.partner_acc, l.gl_account_id, -sum(l.debit - l.credit) as flow
    from inv join erp.journal_lines l on l.entry_id = inv.entry_id
    group by inv.invoice_id, inv.partner_acc, l.gl_account_id),
  inv_partner as (
    select invoice_id, flow from inv_acc where gl_account_id = partner_acc and flow <> 0),
  inv_group as (
    select a.invoice_id, m.home_line, m.direct_line, min(g.account_no) as account_no, sum(a.flow) as flow
    from inv_acc a join erp.gl_accounts g on g.id = a.gl_account_id
    cross join lateral erp.cf_account_map(g.account_no) m
    where a.gl_account_id <> a.partner_acc and g.account_no not like '57%' and substr(m.home_line, 2, 1) in ('B', 'C')
    group by a.invoice_id, m.home_line, m.direct_line
    having sum(a.flow) <> 0),
  ratio as (
    select g.invoice_id, g.home_line, g.direct_line, -g.flow / p.flow as r
    from inv_group g join inv_partner p on p.invoice_id = g.invoice_id),
  -- los asientos de cada factura: el suyo, sus anulaciones y sus pagos o cobros (lo aplicado, con el signo del asiento;
  -- en un pago que compensa una factura con su abono, el abono va al revés)
  docs as (
    select inv.invoice_id, inv.entry_id, inv.partner_acc, null::numeric as applied
    from inv where inv.invoice_id in (select invoice_id from ratio)
    union all
    select inv.invoice_id, r.id, inv.partner_acc, null
    from inv join erp.journal_entries r on r.reversal_of = inv.entry_id
    where inv.invoice_id in (select invoice_id from ratio)
    union all
    select inv.invoice_id, x.entry_id, inv.partner_acc, pa.amount * sign(pa.total)
    from inv
    join (select a.*, sum(a.amount) over (partition by a.payment_id) as total from erp.payment_applications a where a.unapplied_on is null) pa on pa.invoice_id = inv.invoice_id
    join erp.payments p on p.id = pa.payment_id and p.cancelled_on is null and pa.unapplied_on is null   -- 0103 · H-011
    cross join lateral (select p.entry_id union select p.cancel_entry_id
                        union select r.id from erp.journal_entries r where r.reversal_of = p.entry_id) x(entry_id)
    where inv.invoice_id in (select invoice_id from ratio) and x.entry_id is not null),
  part as (
    -- la parte de la cuenta del tercero que corresponde a la factura en ese asiento
    select d.invoice_id, mb.entry_id, mb.account_no, mb.name, mb.name_en, mb.home_line, mb.adjust_line, mb.direct_line,
           case when d.applied is null then mb.flow else sign(mb.flow) * d.applied end as flow
    from docs d join mb on mb.entry_id = d.entry_id and mb.acc_id = d.partner_acc),
  moved as (
    select p.entry_id, p.account_no, p.name, p.name_en, p.home_line as from_home, p.adjust_line as from_adjust,
           p.direct_line as from_direct, r.home_line, r.direct_line, round(p.flow * r.r, 2) as amount
    from part p join ratio r on r.invoice_id = p.invoice_id),
  -- b) asientos del impuesto sobre beneficios
  tax_entries as (select distinct mb.entry_id from mb where mb.account_no ~ '^63[038]')
  select mb.entry_id, mb.account_no, mb.name, mb.name_en, mb.flow,
         case when mb.account_no like '1%' and mb.entry_id in (select t.entry_id from tax_entries t) then 'IA4d' else mb.home_line end,
         case when mb.account_no like '1%' and mb.entry_id in (select t.entry_id from tax_entries t) then null else mb.adjust_line end,
         case when mb.account_no like '1%' and mb.entry_id in (select t.entry_id from tax_entries t) then 'DA6' else mb.direct_line end,
         left(mb.account_no, 1) in ('6', '7') and mb.home_line <> 'IA4d'
  from mb
  union all   -- lo que se lleva cada base…
  select m.entry_id, m.account_no, m.name, m.name_en, m.amount, m.home_line, null, m.direct_line, false from moved m where m.amount <> 0
  union all   -- …y lo que deja de estar en la cuenta del tercero
  select m.entry_id, m.account_no, m.name, m.name_en, -m.amount, m.from_home, m.from_adjust, m.from_direct, false from moved m where m.amount <> 0;
$function$;

CREATE OR REPLACE FUNCTION erp.audit_lines(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS TABLE(entry_id uuid, entry_no integer, posting_date date, k uuid, source text, account_no text, account_name text, debit numeric, credit numeric, tax_code text)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 20000
 SET search_path TO 'erp', 'public'
AS $function$
  with docs as (
    select i.entry_id as k, 1 as p, 'invoice' as s from erp.invoices i where i.company_id = p_company
    union all select s.entry_id, 2, 'settlement' from erp.tax_settlements s where s.company_id = p_company
    union all select p.entry_id, 3, 'pro_rata' from erp.pro_rata p where p.company_id = p_company
    -- v0.36.0: periodificaciones y deterioros (antes que los cobros: la insolvencia firme también lo es)
    union all select x, 4, 'accrual' from erp.accruals ac, unnest(array[ac.entry_id, ac.reversal_entry_id]) x where ac.company_id = p_company
    union all select x, 5, 'impairment' from erp.receivable_impairments ri, unnest(array[ri.entry_id, ri.end_entry_id]) x where ri.company_id = p_company
    union all select w.entry_id, 5, 'impairment' from erp.receivable_writeoffs w where w.company_id = p_company
    -- v0.37.0: provisiones · v0.36.0: existencias
    union all select pm.entry_id, 6, 'provision' from erp.provision_movements pm where pm.company_id = p_company
    union all select ic.entry_id, 7, 'inventory' from erp.inventory_counts ic where ic.company_id = p_company
    -- v0.41.0: Impuesto sobre Sociedades · v0.42.0: operaciones societarias
    union all select x, 8, 'corporate_tax' from erp.corporate_tax_returns ct, unnest(array[ct.current_entry_id, ct.deferred_entry_id]) x where ct.company_id = p_company
    union all select x, 9, 'equity' from erp.equity_operations eo, unnest(eo.entry_ids) x where eo.company_id = p_company
    -- v0.43.0: préstamos y arrendamiento financiero · v0.44.0: subvenciones
    union all select le.entry_id, 10, 'financing' from erp.loan_events le where le.company_id = p_company
    union all select ge.entry_id, 11, 'grant' from erp.grant_events ge where ge.company_id = p_company
    -- v0.38.0: nóminas y sus pagos
    union all select x, 12, 'payroll' from erp.payroll_runs pr, unnest(array[pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id]) x where pr.company_id = p_company
    union all select x, 13, 'payment' from erp.payments py, unnest(array[py.entry_id, py.cancel_entry_id]) x where py.cancelled_on is null and py.company_id = p_company and not py.linked
    union all select d.entry_id, 14, 'asset' from erp.asset_depreciations d where d.company_id = p_company
    union all select fa.disposal_entry_id, 14, 'asset' from erp.fixed_assets fa where fa.company_id = p_company
    union all select ae.entry_id, 14, 'asset' from erp.asset_events ae where ae.company_id = p_company
  ), src as (
    select d.k, (array_agg(d.s order by d.p))[1] as s from docs d where d.k is not null group by d.k
  )
  select e.id, e.entry_no, e.posting_date, coalesce(e.reversal_of, e.id),
         coalesce(src.s, case when (case when e.reversal_of is null then e.import_batch_id
                                         else (select o.import_batch_id from erp.journal_entries o where o.id = e.reversal_of) end)
                                   is not null then 'import' else 'manual' end),
         l.account_no, l.name, l.debit, l.credit, l.tax_code
  -- primero los asientos del ejercicio (por su índice) y después los apuntes de cada asiento (por su índice):
  -- v0.52.3 · así no se recorren los apuntes ni los asientos de toda la base, que crecen con las demás empresas
  from (select e.* from erp.journal_entries e
        where e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
          and e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
          and (p_to_date is null or e.posting_date <= p_to_date) and erp.can_report(p_company)
        offset 0) e
  left join src on src.k = coalesce(e.reversal_of, e.id)
  cross join lateral (
    select g.account_no, g.name, jl.debit, jl.credit, jl.tax_code
    from erp.journal_lines jl join erp.gl_accounts g on g.id = jl.gl_account_id
    where jl.entry_id = e.id
    offset 0) l
$function$;

CREATE OR REPLACE FUNCTION erp.audit_lines_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS SETOF erp.audit_line
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 20000
 SET search_path TO 'erp', 'public'
AS $function$
  with docs as (
    select i.entry_id as k, 1 as p, 'invoice' as s from erp.invoices i where i.company_id = p_company
    union all select s.entry_id, 2, 'settlement' from erp.tax_settlements s where s.company_id = p_company
    union all select p.entry_id, 3, 'pro_rata' from erp.pro_rata p where p.company_id = p_company
    -- v0.36.0: periodificaciones y deterioros (antes que los cobros: la insolvencia firme también lo es)
    union all select x, 4, 'accrual' from erp.accruals ac, unnest(array[ac.entry_id, ac.reversal_entry_id]) x where ac.company_id = p_company
    union all select x, 5, 'impairment' from erp.receivable_impairments ri, unnest(array[ri.entry_id, ri.end_entry_id]) x where ri.company_id = p_company
    union all select w.entry_id, 5, 'impairment' from erp.receivable_writeoffs w where w.company_id = p_company
    -- v0.37.0: provisiones · v0.36.0: existencias
    union all select pm.entry_id, 6, 'provision' from erp.provision_movements pm where pm.company_id = p_company
    union all select ic.entry_id, 7, 'inventory' from erp.inventory_counts ic where ic.company_id = p_company
    -- v0.41.0: Impuesto sobre Sociedades · v0.42.0: operaciones societarias
    union all select x, 8, 'corporate_tax' from erp.corporate_tax_returns ct, unnest(array[ct.current_entry_id, ct.deferred_entry_id]) x where ct.company_id = p_company
    union all select x, 9, 'equity' from erp.equity_operations eo, unnest(eo.entry_ids) x where eo.company_id = p_company
    -- v0.43.0: préstamos y arrendamiento financiero · v0.44.0: subvenciones
    union all select le.entry_id, 10, 'financing' from erp.loan_events le where le.company_id = p_company
    union all select ge.entry_id, 11, 'grant' from erp.grant_events ge where ge.company_id = p_company
    -- v0.38.0: nóminas y sus pagos
    union all select x, 12, 'payroll' from erp.payroll_runs pr, unnest(array[pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id]) x where pr.company_id = p_company
    union all select x, 13, 'payment' from erp.payments py, unnest(array[py.entry_id, py.cancel_entry_id]) x where py.cancelled_on is null and py.company_id = p_company and not py.linked
    union all select d.entry_id, 14, 'asset' from erp.asset_depreciations d where d.company_id = p_company
    union all select fa.disposal_entry_id, 14, 'asset' from erp.fixed_assets fa where fa.company_id = p_company
    union all select ae.entry_id, 14, 'asset' from erp.asset_events ae where ae.company_id = p_company
  ), src as (
    select d.k, (array_agg(d.s order by d.p))[1] as s from docs d where d.k is not null group by d.k
  )
, ents as (
    -- los asientos del ejercicio (por su índice), con su origen
    select e.id, e.entry_no, e.posting_date, coalesce(e.reversal_of, e.id) as k,
           coalesce(src.s, case when (case when e.reversal_of is null then e.import_batch_id
                                           else (select o.import_batch_id from erp.journal_entries o where o.id = e.reversal_of) end)
                                     is not null then 'import' else 'manual' end) as source
    from (select e.* from erp.journal_entries e
          where e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
            and e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
            and (p_to_date is null or e.posting_date <= p_to_date) and erp.can_report(p_company)
          offset 0) e
    left join src on src.k = coalesce(e.reversal_of, e.id)
  ), lines as (
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from erp.journal_lines l
    where l.company_id = p_company
      and l.gl_account_id in (select g.id from erp.gl_accounts g where g.company_id = p_company and g.account_no like '47%')
    union
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from erp.journal_lines l
    where l.company_id = p_company and l.tax_code is not null
    union
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from ents e cross join lateral (select jl.* from erp.journal_lines jl where jl.entry_id = e.id offset 0) l
    where e.source = 'manual'
  )
  select e.id, e.entry_no, e.posting_date, e.k, e.source, g.account_no, g.name, l.debit, l.credit, l.tax_code
  from lines l
  join ents e on e.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id;
$function$;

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
                          when 'advances_ledger' then g.account_no ~ '^(407|438)'   -- v0.62.0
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
end $function$;

CREATE OR REPLACE FUNCTION erp.invoice_entry_lines(p jsonb)
 RETURNS TABLE(line_no integer, gl_account_id uuid, account_no text, account_name text, debit numeric, credit numeric, tax_code text, tax_base numeric, line_role text, src_line integer, amount numeric, sign integer, description text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_company   uuid := (p->>'company_id')::uuid;
  v_type      text := p->>'invoice_type';
  v_kind      text := coalesce(p->>'document_kind', 'invoice');
  v_partner   erp.business_partners;
  v_pacc      erp.gl_accounts;
  v_work      jsonb := '[]'::jsonb;   -- líneas ya validadas (sin tablas temporales)
  v_total     numeric := 0;
  v_n         int := 0;
  v_signed    numeric;
  v_sign      int;
  r           record;
  t           record;
  a           erp.gl_accounts;
  s           erp.tax_setup;
  tc          erp.tax_codes;
  v_comp      erp.companies;
  v_wh_code   text := nullif(btrim(p->>'withholding_code'), '');
  v_wh        erp.withholding_codes;
  v_whs       erp.withholding_setup;
  v_base_total numeric := 0;
  v_wh_amt    numeric := 0;
  v_nd        boolean;              -- compras de un comerciante en recargo de equivalencia: nada es deducible
  v_re        numeric;
  v_side_acc  uuid;
  v_posting   date := coalesce(nullif(p->>'posting_date', ''), p->>'invoice_date')::date;
  v_pr        numeric;              -- prorrata provisional del año (null = deducción total)
  v_ded       numeric;
begin
  if v_type is null or v_type not in ('purchase', 'sale') then
    raise exception 'Invalid invoice type: %', v_type;
  end if;
  if v_kind not in ('invoice', 'credit_memo') then
    raise exception 'Invalid document kind: %', v_kind;
  end if;

  -- Tercero: proveedor/acreedor en compras, cliente/deudor en ventas
  select * into v_partner from erp.business_partners bp
  where bp.id = nullif(p->>'partner_id', '')::uuid and bp.company_id = v_company;
  if not found then
    raise exception 'Choose the partner of the invoice';
  end if;
  if v_type = 'purchase' and v_partner.partner_type not in ('vendor', 'creditor') then
    raise exception 'A received invoice needs a vendor (400) or creditor (410), not a %', v_partner.partner_type;
  end if;
  if v_type = 'sale' and v_partner.partner_type not in ('customer', 'debtor') then
    raise exception 'An issued invoice needs a customer (430) or debtor (440), not a %', v_partner.partner_type;
  end if;
  if v_partner.blocked then
    raise exception 'Partner % is blocked', v_partner.name;
  end if;
  select * into v_pacc from erp.gl_accounts g where g.id = v_partner.gl_account_id;
  if v_pacc.id is null then
    raise exception 'Partner % has no posting account', v_partner.name;
  end if;

  select * into v_comp from erp.companies c where c.id = v_company;
  v_nd := v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'purchase';

  -- Retención IRPF (opcional): debe existir y estar configurada en la empresa
  if v_wh_code is not null then
    select * into v_wh from erp.withholding_codes w where w.code = v_wh_code;
    if not found then
      raise exception 'Unknown withholding code %', v_wh_code;
    end if;
    select * into v_whs from erp.withholding_setup ws where ws.company_id = v_company and ws.withholding_code = v_wh_code;
    if not found or v_whs.blocked then
      raise exception 'Withholding % is not set up for this company (Taxes tab)', v_wh_code;
    end if;
  end if;

  if jsonb_array_length(coalesce(p->'lines', '[]'::jsonb)) = 0 then
    raise exception 'The invoice has no lines';
  end if;

  -- 0) Validar y resolver cada línea
  for r in
    select x.ord::int as n, btrim(x.l->>'account_no') as acc_no, x.l->>'amount' as amount_txt,
           x.l->>'tax_code' as code, nullif(btrim(x.l->>'description'), '') as descr,
           nullif(x.l->>'advance_invoice_id', '')::uuid as adv   -- 0103: la línea que descuenta un anticipo
    from jsonb_array_elements(p->'lines') with ordinality as x(l, ord)
  loop
    select * into a from erp.gl_accounts g where g.company_id = v_company and g.account_no = r.acc_no;
    if not found then
      raise exception 'Line %: account % does not exist', r.n, coalesce(r.acc_no, '');
    end if;
    if a.account_type <> 'posting' then
      raise exception 'Line %: account % is a heading account', r.n, a.account_no;
    end if;
    -- Regla contable: compras a grupos 2 (inmovilizado) o 6 (gastos); ventas al grupo 7 (ingresos)
    -- v0.42.0: también la 113 (gastos de constitución o de ampliación de capital, que van contra reservas: NRV 9.ª)
    -- v0.43.0: la cuota de un leasing (desde Financiación): 174 / 524 (principal) y 527 / 528 (intereses devengados)
    -- v0.62.0 · ANTICIPOS (H-007): la factura de anticipo va a la 438 (de clientes) o a la 407 (a proveedores), con su
    --   impuesto (el cobro anticipado devenga el IVA: art. 75.Dos LIVA); la factura final lo descuenta con una línea
    --   a esa misma cuenta, en negativo, que señala la factura de anticipo
    if erp.invoice_is_advance(p) then
      if a.account_no !~ (case v_type when 'sale' then '^438' else '^407' end) then
        raise exception 'Line %: an advance invoice goes to account % (advances)', r.n, case v_type when 'sale' then '438' else '407' end;
      end if;
    elsif r.adv is not null then
      perform erp.check_advance_line(v_company, v_type, v_partner.id, r.adv, a.account_no, r.code,
                                     coalesce(nullif(r.amount_txt, '')::numeric, 0), r.n);
    end if;
    if v_type = 'purchase' and a.account_no ~ '^(174|524|527|528)' and coalesce(current_setting('erp.loan_engine', true), '') <> 'on' then
      raise exception 'Line %: account % belongs to a finance lease: register the instalment invoice from Financing', r.n, a.account_no;
    end if;
    if v_type = 'purchase' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) not in ('2', '6') and a.account_no not like '113%'
       and not (a.account_no ~ '^(174|524|527|528)' and coalesce(current_setting('erp.loan_engine', true), '') = 'on') then
      raise exception 'Line %: account % is not valid in a received invoice (use group 6 or 2, or 113 for incorporation or capital increase costs)', r.n, a.account_no;
    end if;
    -- v0.35.0: la venta de un inmovilizado se factura a su cuenta (20x / 21x / 22x); la baja la hace el módulo
    if v_type = 'sale' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) <> '7' and left(a.account_no, 2) not in ('20', '21', '22') then
      raise exception 'Line %: account % is not valid in an issued invoice (use group 7, or the asset account to sell a fixed asset)', r.n, a.account_no;
    end if;
    if coalesce(nullif(r.amount_txt, '')::numeric, 0) <= 0 then
      raise exception 'Line %: the amount must be greater than zero', r.n;
    end if;

    select * into tc from erp.tax_codes c where c.code = r.code;
    if not found then
      raise exception 'Line %: choose a tax code', r.n;
    end if;
    select * into s from erp.tax_setup ts where ts.company_id = v_company and ts.tax_code = r.code;
    if not found or s.blocked then
      raise exception 'Line %: tax code % is not set up for this company (Taxes tab)', r.n, r.code;
    end if;

    -- Operaciones sin cuota: cada causa tiene sus condiciones (lo que comprobaría un inspector)
    if tc.rate_category in ('export', 'intra_eu') and v_type <> 'sale' then
      raise exception 'Line %: % (export / intra-EU supply) is only for issued invoices', r.n, r.code;
    end if;
    if tc.rate_category = 'intra_eu' and v_partner.tax_territory <> 'eu' then
      raise exception 'Line %: an intra-EU supply (%) needs a customer from another EU country', r.n, r.code;
    end if;
    if tc.rate_category = 'export' and v_comp.tax_territory = 'mainland' and v_partner.tax_territory = 'eu' then
      raise exception 'Line %: a sale of goods to another EU country is an intra-EU supply, not an export', r.n;
    end if;
    if tc.rate_category in ('export', 'not_subject') and v_partner.tax_territory = v_comp.tax_territory then
      raise exception 'Line %: % is only for partners outside the company tax territory (%)', r.n, r.code, v_comp.tax_territory;
    end if;

    -- Inversión del sujeto pasivo y adquisición intracomunitaria: solo en compras
    if tc.rate_category in ('reverse_charge', 'intra_eu_acquisition') and v_type <> 'purchase' then
      raise exception 'Line %: % (reverse charge) is only for received invoices', r.n, r.code;
    end if;
    if tc.rate_category = 'intra_eu_acquisition' and v_partner.tax_territory <> 'eu' then
      raise exception 'Line %: an intra-EU acquisition (%) needs a vendor from another EU country', r.n, r.code;
    end if;
    if tc.rate_category in ('reverse_charge', 'intra_eu_acquisition') and v_comp.vat_regime = 'equivalence_surcharge' then
      raise exception 'Line %: reverse charge is not available for a retailer under the equivalence surcharge in this lab', r.n;
    end if;
    -- Recargo de equivalencia: el minorista vende con el IVA incluido en el precio (no lo liquida)
    if tc.rate_category = 'retail_surcharge' and not (v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'sale') then
      raise exception 'Line %: % is only for sales of a retailer under the equivalence surcharge', r.n, r.code;
    end if;
    if v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'sale' and tc.rate_pct > 0 then
      raise exception 'Line %: a retailer under the equivalence surcharge records its sales with VAT included (code VAT_RE_INC)', r.n;
    end if;
    if v_type = 'sale' and v_partner.equivalence_surcharge and tc.equivalence_surcharge_pct is not null
       and s.surcharge_account_id is null then
      raise exception 'Line %: the equivalence surcharge account for % is not set up (Taxes: run the setup again)', r.n, r.code;
    end if;

    -- Regla del lado: reducen las cuentas 606/608/609 · 706/708/709 y todas las líneas de una rectificativa
    v_sign := case when v_kind = 'credit_memo'
                     or a.template_account in ('606', '608', '609', '706', '708', '709')
                     or r.adv is not null then -1 else 1 end;   -- 0103: descontar un anticipo también reduce

    v_work := v_work || jsonb_build_object(
      'n', r.n, 'gl_account_id', a.id, 'account_no', a.account_no, 'account_name', a.name,
      'amount', round(r.amount_txt::numeric, 2), 'tax_code', r.code, 'sign', v_sign, 'rate', tc.rate_pct,
      'description', r.descr,
      'cat', tc.rate_category, 're_pct', tc.equivalence_surcharge_pct, 'ttype', tc.tax_type,
      'in_acc', s.input_account_id, 'out_acc', s.output_account_id, 're_acc', s.surcharge_account_id);
  end loop;

  -- 1) Líneas de base: compras aumentan al DEBE · ventas aumentan al HABER
  for r in select * from jsonb_to_recordset(v_work)
             as w(n int, gl_account_id uuid, account_no text, account_name text, amount numeric,
                  tax_code text, sign int, description text) order by n
  loop
    v_n := v_n + 1;
    v_signed := r.sign * r.amount;
    v_total := v_total + v_signed;
    line_no := v_n; gl_account_id := r.gl_account_id; account_no := r.account_no; account_name := r.account_name;
    debit  := case when (v_type = 'purchase') = (v_signed > 0) then abs(v_signed) else 0 end;
    credit := case when (v_type = 'purchase') = (v_signed > 0) then 0 else abs(v_signed) end;
    tax_code := r.tax_code; tax_base := null; line_role := 'base';
    src_line := r.n; amount := r.amount; sign := r.sign; description := r.description;
    return next;
  end loop;

  v_base_total := v_total;   -- base imponible neta de la factura (con signo)

  -- 2) Cuotas: una por tipo, sobre la base neta de la factura, redondeada a céntimos
  for t in
    select w.tax_code as code, max(w.rate) as rate, max(w.re_pct) as re_pct, max(w.cat) as cat, max(w.ttype) as ttype,
           sum(w.sign * w.amount) as base,
           (array_agg(w.in_acc))[1] as in_acc, (array_agg(w.out_acc))[1] as out_acc, (array_agg(w.re_acc))[1] as re_acc,
           (array_agg(w.gl_account_id order by w.n))[1] as first_acc
    from jsonb_to_recordset(v_work) as w(n int, tax_code text, rate numeric, re_pct numeric, cat text, ttype text, sign int,
                                         amount numeric, in_acc uuid, out_acc uuid, re_acc uuid, gl_account_id uuid)
    group by w.tax_code order by w.tax_code
  loop
    v_signed := round(t.base * t.rate / 100, 2);
    src_line := null; amount := null; sign := null; description := null;
    tax_code := t.code; tax_base := t.base;

    if v_signed = 0 then
      -- tipo 0 % o sin cuota: no hay apunte, pero sí base para el libro registro
      line_no := null; gl_account_id := null; account_no := null; account_name := null;
      debit := 0; credit := 0; line_role := 'tax_exempt';
      return next;
      continue;
    end if;

    -- Prorrata: en las compras solo se deduce el porcentaje provisional del año; el resto es más coste
    v_pr := null;
    if v_type = 'purchase' and not v_nd then
      select pr.provisional_pct into v_pr from erp.pro_rata pr
      where pr.company_id = v_company and pr.tax_type = t.ttype and pr.year = extract(year from v_posting);
    end if;
    v_ded := case when v_pr is null then v_signed else round(v_signed * v_pr / 100, 2) end;

    if t.cat in ('reverse_charge', 'intra_eu_acquisition') then
      -- ISP / adquisición intracomunitaria: la EMPRESA se repercute y se soporta la cuota.
      -- 472 al Debe y 477 al Haber por el mismo importe; el proveedor no la cobra (no suma al total)
      if v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.in_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.in_acc;
        debit  := case when v_ded > 0 then v_ded else 0 end;
        credit := case when v_ded > 0 then 0 else -v_ded end;
        line_role := 'tax';
        return next;
      end if;
      if v_signed - v_ded <> 0 then   -- parte no deducible por la prorrata: a la cuenta de la compra
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.first_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.first_acc;
        debit  := case when v_signed - v_ded > 0 then v_signed - v_ded else 0 end;
        credit := case when v_signed - v_ded > 0 then 0 else v_ded - v_signed end;
        line_role := 'tax_nd';
        return next;
      end if;
      v_n := v_n + 1;
      line_no := v_n; gl_account_id := t.out_acc;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.out_acc;
      debit  := case when v_signed > 0 then 0 else -v_signed end;
      credit := case when v_signed > 0 then v_signed else 0 end;
      line_role := 'tax_rc';
      return next;
      continue;
    end if;

    v_total := v_total + v_signed;
    if v_pr is not null then
      -- Prorrata: 472 por la parte deducible y la cuenta de la compra por el resto
      if v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.in_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.in_acc;
        debit  := case when v_ded > 0 then v_ded else 0 end;
        credit := case when v_ded > 0 then 0 else -v_ded end;
        line_role := 'tax';
        return next;
      end if;
      if v_signed - v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.first_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.first_acc;
        debit  := case when v_signed - v_ded > 0 then v_signed - v_ded else 0 end;
        credit := case when v_signed - v_ded > 0 then 0 else v_ded - v_signed end;
        line_role := 'tax_nd';
        return next;
      end if;
    else
      -- Cuota normal (o no deducible: comerciante en recargo de equivalencia → mayor coste, a la cuenta de la compra)
      v_side_acc := case when v_nd then t.first_acc when v_type = 'purchase' then t.in_acc else t.out_acc end;
      v_n := v_n + 1;
      line_no := v_n; gl_account_id := v_side_acc;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = v_side_acc;
      debit  := case when (v_type = 'purchase') = (v_signed > 0) then abs(v_signed) else 0 end;
      credit := case when (v_type = 'purchase') = (v_signed > 0) then 0 else abs(v_signed) end;
      line_role := case when v_nd then 'tax_nd' else 'tax' end;
      return next;
    end if;

    -- Recargo de equivalencia: lo cobra el mayorista al minorista (477 recargo) y el minorista lo paga sin deducirlo
    if t.re_pct is not null and (v_nd or (v_type = 'sale' and v_partner.equivalence_surcharge)) then
      v_re := round(t.base * t.re_pct / 100, 2);
      if v_re <> 0 then
        v_total := v_total + v_re;
        v_side_acc := case when v_nd then t.first_acc else t.re_acc end;
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := v_side_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = v_side_acc;
        debit  := case when (v_type = 'purchase') = (v_re > 0) then abs(v_re) else 0 end;
        credit := case when (v_type = 'purchase') = (v_re > 0) then 0 else abs(v_re) end;
        line_role := case when v_nd then 'surcharge_nd' else 'surcharge' end;
        return next;
      end if;
    end if;
  end loop;

  -- 3) Retención IRPF sobre la base imponible (sin el impuesto):
  --    compras → 4751 al HABER (la empresa la retiene y la ingresa en Hacienda: modelos 111 / 115)
  --    ventas  → 473 al DEBE (el cliente nos la retiene: es un pago a cuenta de nuestro impuesto)
  if v_wh_code is not null then
    v_wh_amt := round(v_base_total * v_wh.rate_pct / 100, 2);
    if v_wh_amt <> 0 then
      v_n := v_n + 1;
      line_no := v_n;
      gl_account_id := case v_type when 'purchase' then v_whs.payable_account_id else v_whs.receivable_account_id end;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g
      where g.id = case v_type when 'purchase' then v_whs.payable_account_id else v_whs.receivable_account_id end;
      debit  := case when (v_type = 'purchase') = (v_wh_amt > 0) then 0 else abs(v_wh_amt) end;
      credit := case when (v_type = 'purchase') = (v_wh_amt > 0) then abs(v_wh_amt) else 0 end;
      tax_code := v_wh_code; tax_base := v_base_total; line_role := 'withholding';
      src_line := null; amount := null; sign := null; description := null;
      return next;
    end if;
  end if;

  -- 4) Tercero: lado contrario, por el total menos la retención (lo que realmente se paga o se cobra)
  if v_total = 0 then
    raise exception 'The invoice total is zero';
  end if;
  if v_kind = 'invoice' and v_total < 0 then
    raise exception 'The invoice total is negative: register it as a credit memo';
  end if;
  v_n := v_n + 1;
  line_no := v_n; gl_account_id := v_pacc.id; account_no := v_pacc.account_no; account_name := v_pacc.name;
  debit  := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then 0 else abs(v_total - v_wh_amt) end;
  credit := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then abs(v_total - v_wh_amt) else 0 end;
  tax_code := null; tax_base := null; line_role := 'partner';
  src_line := null; amount := null; sign := null; description := null;
  return next;
end $function$;

CREATE OR REPLACE FUNCTION erp.post_invoice(p jsonb)
 RETURNS TABLE(invoice_id uuid, invoice_no text, entry_no integer)
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  v_company   uuid := (p->>'company_id')::uuid;
  v_type      text := p->>'invoice_type';
  v_kind      text := coalesce(p->>'document_kind', 'invoice');
  v_date      date := (p->>'invoice_date')::date;
  v_posting   date := coalesce((p->>'posting_date')::date, (p->>'invoice_date')::date);
  v_ext       text := nullif(btrim(p->>'external_document_no'), '');
  v_desc      text := nullif(btrim(p->>'description'), '');
  v_corr      uuid := nullif(p->>'corrected_invoice_id', '')::uuid;
  v_corr_ref  text := nullif(btrim(p->>'corrected_reference'), '');
  v_partner   erp.business_partners;
  v_fy        erp.fiscal_years;
  v_entry     uuid;
  v_inv       uuid;
  v_no        text;
  v_seq       int;
  v_prefix    text;
  v_base      numeric;
  v_tax       numeric;
  v_entry_no  int;
  v_lines     jsonb;
  v_taxes     jsonb;
  c           erp.invoices;
  v_wh_code   text := nullif(btrim(p->>'withholding_code'), '');
  v_wh_base   numeric;
  v_wh_amt    numeric;
  v_surcharge numeric;
begin
  if not erp.can_write(v_company) then
    raise exception 'No permission to register invoices in this company';
  end if;
  if v_date is null then
    raise exception 'The invoice date is required';
  end if;
  if v_posting < v_date then
    raise exception 'The posting date cannot be earlier than the invoice date';
  end if;
  if v_type = 'purchase' and v_ext is null then
    raise exception 'Enter the vendor invoice number';
  end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;

  -- Rectificativa: debe identificar la factura que corrige (del mismo tercero y tipo)
  if v_kind = 'credit_memo' then
    if v_corr is null and v_corr_ref is null then
      raise exception 'A credit memo must identify the invoice it corrects';
    end if;
    if v_corr is not null then
      select * into c from erp.invoices where id = v_corr;
      if c.id is null or c.company_id <> v_company or c.partner_id <> v_partner.id
         or c.invoice_type <> v_type or c.document_kind <> 'invoice' then
        raise exception 'The corrected invoice must be an invoice of the same partner';
      end if;
    end if;
  end if;

  select * into v_fy from erp.fiscal_years
  where company_id = v_company and v_posting between starting_date and ending_date;
  if v_fy.id is null then
    raise exception 'No fiscal year for date %', v_posting;
  end if;

  -- Cálculo (valida líneas, cuentas, tipos y regla del lado)
  select jsonb_agg(to_jsonb(e)) into v_lines from erp.invoice_entry_lines(p) e;
  select e.tax_base, case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end
    into v_wh_base, v_wh_amt
  from jsonb_to_recordset(v_lines) as e(tax_base numeric, debit numeric, credit numeric, line_role text)
  where e.line_role = 'withholding';

  -- Numeración correlativa por serie y ejercicio (F/R ventas · C/CR compras), sin huecos
  v_prefix := case v_type || '/' || v_kind
                when 'sale/invoice' then 'F' when 'sale/credit_memo' then 'R'
                when 'purchase/invoice' then 'C' else 'CR' end;
  perform pg_advisory_xact_lock(hashtext('invoice/' || v_company || '/' || v_prefix || '/' || v_fy.year));
  select coalesce(max(split_part(i.invoice_no, '-', 3)::int), 0) + 1 into v_seq
  from erp.invoices i
  where i.company_id = v_company and i.invoice_type = v_type and i.invoice_no like v_prefix || '-' || v_fy.year || '-%';
  v_no := v_prefix || '-' || v_fy.year || '-' || lpad(v_seq::text, 4, '0');

  -- Asiento
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_posting,
          coalesce(v_desc, case v_kind when 'credit_memo' then 'Rectificativa ' else 'Factura ' end
                           || coalesce(v_ext, v_no) || ' · ' || v_partner.name),
          case v_type when 'sale' then v_no else v_ext end)
  returning id into v_entry;

  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id,
                                 tax_code, tax_base, description)
  select v_entry, v_company, e.line_no, e.gl_account_id, e.debit, e.credit, v_partner.id,
         case when e.line_role = 'tax' then e.tax_code end, e.tax_base, e.description
  from jsonb_to_recordset(v_lines) as e(line_no int, gl_account_id uuid, debit numeric, credit numeric,
                                        tax_code text, tax_base numeric, line_role text, description text)
  where e.line_role <> 'tax_exempt';

  v_entry_no := erp.post_entry(v_entry);

  -- Resumen por tipo de impuesto con signo (negativo si reduce: rectificativas, devoluciones…)
  --   tax_amount: cuota (en ISP, la autorrepercutida) · surcharge_amount: recargo de equivalencia · deductible: ¿se deduce?
  select jsonb_agg(jsonb_build_object('tax_code', x.tax_code, 'tax_base', x.tax_base, 'tax_amount', x.tax_amount,
           'surcharge_amount', x.surcharge, 'deductible', x.deductible, 'reverse_charge', x.rc,
           'deductible_amount', x.deductible_amount))
    into v_taxes
  from (
    select e.tax_code, max(e.tax_base) as tax_base,
           coalesce(sum(e.sgn) filter (where e.line_role in ('tax', 'tax_nd')), 0) as tax_amount,
           coalesce(sum(e.sgn) filter (where e.line_role in ('surcharge', 'surcharge_nd')), 0) as surcharge,
           coalesce(sum(e.sgn) filter (where e.line_role = 'tax'), 0) as deductible_amount,
           not bool_or(e.line_role in ('tax_nd', 'surcharge_nd')) as deductible,
           bool_or(e.line_role = 'tax_rc') as rc
    from (select e.*, case when (v_type = 'purchase') = (e.debit > 0) then e.debit + e.credit else -(e.debit + e.credit) end as sgn
          from jsonb_to_recordset(v_lines) as e(tax_code text, tax_base numeric, debit numeric, credit numeric, line_role text)
          where e.line_role in ('tax', 'tax_exempt', 'tax_nd', 'tax_rc', 'surcharge', 'surcharge_nd')) e
    group by e.tax_code) x;
  -- Total de la factura: lo que cobra el proveedor (en ISP la cuota no la cobra él)
  select sum(x.tax_base), sum(x.tax_amount) filter (where not x.reverse_charge), sum(x.surcharge_amount)
    into v_base, v_tax, v_surcharge
  from jsonb_to_recordset(v_taxes) as x(tax_base numeric, tax_amount numeric, surcharge_amount numeric, reverse_charge boolean);
  v_tax := coalesce(v_tax, 0); v_surcharge := coalesce(v_surcharge, 0);

  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, external_document_no,
                            partner_id, invoice_date, posting_date, description, corrected_invoice_id, corrected_reference,
                            total_base, total_tax, total_amount, entry_id,
                            withholding_code, withholding_base, withholding_amount, total_surcharge, is_advance)
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p))   -- 0103: factura de anticipo
  returning id into v_inv;

  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign,
                                 advance_invoice_id)
  select v_inv, v_company, e.src_line, e.gl_account_id, e.description, e.amount, e.tax_code, e.sign,
         nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid   -- 0103: la línea que descuenta un anticipo
  from jsonb_to_recordset(v_lines) as e(src_line int, gl_account_id uuid, description text, amount numeric,
                                        tax_code text, sign int, line_role text)
  where e.line_role = 'base';

  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, surcharge_amount, deductible,
                                     deductible_amount)
  select v_inv, v_company, x.tax_code, x.tax_base, x.tax_amount, x.surcharge_amount, x.deductible,
         case when v_type = 'purchase' then x.deductible_amount else 0 end
  from jsonb_to_recordset(v_taxes) as x(tax_code text, tax_base numeric, tax_amount numeric, surcharge_amount numeric,
                                        deductible boolean, deductible_amount numeric);
  perform set_config('erp.invoice_engine', 'off', true);

  return query select v_inv, v_no, v_entry_no;
exception
  when unique_violation then
    raise exception 'Invoice % of % is already registered', v_ext, v_partner.name;
end $function$;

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
  delete from erp.cash_transfers  where company_id = p_company;   -- v0.62.0 (apuntan a asientos)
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
end $function$;
