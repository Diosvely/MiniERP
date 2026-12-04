-- =====================================================================
-- 0105 · v0.62.2 · Tesorería III: la conciliación bancaria (ADR 0071)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (04-12-2026; diseño en el proyecto, diseno-v0.62.2.md, K1 a K5, y AF-51 «como mejor sea»).
--   EXTRACTOS DE PRÁCTICA (K1) · erp.bank_statements y sus líneas. Solo de práctica (ADR 0010): los fabrica el ERP
--           desde el Mayor de la 572 con diferencias escondidas (erp.generate_practice_statement, con semilla) o se
--           escriben a mano / con la plantilla CSV propia (erp.save_statement). Ningún formato de banco real.
--   EMPAREJAR · una o varias líneas del extracto con uno o varios apuntes de la 572 (erp.bank_matches): automático con
--           el mismo importe y fecha a ±3 días si el candidato es único en los dos lados (K2), o a mano si las sumas
--           coinciden; se deshace mientras la conciliación esté abierta.
--   REGISTRAR DESDE AQUÍ (K3) · erp.post_bank_line: una comisión, unos intereses (con su retención a la 473) u otro
--           gasto o ingreso del banco, con su asiento, ya emparejado. Los cobros y pagos de terceros van por su módulo.
--   ESTADO DE CONCILIACIÓN · erp.reconciliation_report: saldo del banco − lo del banco sin pareja + lo de la
--           contabilidad sin pareja = saldo de la 572. Se cierra solo si cuadra y no queda nada del banco sin
--           explicar; cerrada no se toca; se reabre con motivo y queda quién y cuándo (K4).
--   AUDITOR (K5) · bank_reconciliation: un banco con movimientos y más de dos meses sin conciliación cerrada.
--   AF-51 · el anticipo de una compra de inmovilizado va a la 239 (material) o la 209 (intangible), además de la 407;
--           el descuento, siempre a la misma subcuenta del anticipo (PGC, 5.ª parte).
--   SEG-34 · una factura de anticipo no descuenta otro anticipo (y no guarda advance_invoice_id).
-- Pruebas: fase 89 (nueva), fases 31, 66, 80 y 87. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------- AF-51 · las cuentas de anticipo ----------
create or replace function erp.advance_account_ok(p_type text, p_account text) returns boolean
language sql immutable as $$
  select case p_type when 'sale' then p_account ~ '^438' else p_account ~ '^(407|239|209)' end;
$$;
comment on function erp.advance_account_ok(text, text) is
  'Advance accounts: 438 for sales; 407, 239 (PP&E) or 209 (intangibles) for purchases (PGC, part 5).';

-- La línea que descuenta un anticipo: del mismo tercero y tipo, a la MISMA subcuenta, con su impuesto y sin pasarse
create or replace function erp.check_advance_line(p_company uuid, p_type text, p_partner uuid, p_invoice uuid,
                                                  p_account text, p_tax text, p_amount numeric, p_line int)
returns void language plpgsql stable set search_path = erp, public as $$
declare v erp.invoices; v_tax text; v_acc text; v_pending numeric;
begin
  select * into v from erp.invoices where id = p_invoice and company_id = p_company;
  if not found or not v.is_advance or v.document_kind <> 'invoice' then
    raise exception 'Line %: the invoice to deduct is not an advance invoice', p_line;
  end if;
  if v.partner_id <> p_partner or v.invoice_type <> p_type then
    raise exception 'Line %: the advance belongs to another partner', p_line;
  end if;
  select il.tax_code, g.account_no into v_tax, v_acc
  from erp.invoice_lines il join erp.gl_accounts g on g.id = il.gl_account_id
  where il.invoice_id = v.id order by il.line_no limit 1;
  if p_account is distinct from v_acc then
    raise exception 'Line %: an advance is deducted on account % (advances)', p_line, v_acc;
  end if;
  if v_tax is distinct from p_tax then
    raise exception 'Line %: the advance was invoiced with %, deduct it with the same tax code', p_line, v_tax;
  end if;
  v_pending := erp.advance_pending(v.id);
  if round(p_amount, 2) > v_pending + 0.005 then
    raise exception 'Line %: only % of that advance is left to deduct', p_line, v_pending;
  end if;
end $$;

-- ---------- Los extractos (K1) ----------
create table if not exists erp.bank_statements (
  id                 uuid primary key default gen_random_uuid(),
  company_id         uuid not null references erp.companies(id) on delete cascade,
  gl_account_id      uuid not null references erp.gl_accounts(id),
  period_from        date not null,
  period_to          date not null check (period_to >= period_from),
  opening_balance    numeric(15,2) not null,
  closing_balance    numeric(15,2) not null,
  source             text not null check (source in ('practice', 'manual')),
  seed               int,
  hidden_differences int,                       -- cuántas diferencias tiene escondidas (sin decir cuáles)
  status             text not null default 'open' check (status in ('open', 'closed')),
  closed_at          timestamptz, closed_by uuid,
  reopened_at        timestamptz, reopened_by uuid, reopen_reason text,
  created_by         uuid default auth.uid(),
  created_at         timestamptz not null default now()
);
comment on table erp.bank_statements is
  'Practice bank statements only (generated with a seed or typed by hand; never a real bank file: ADR 0010).';
create index if not exists bank_statements_account on erp.bank_statements (gl_account_id, period_to);
create index if not exists bank_statements_company on erp.bank_statements (company_id);

create table if not exists erp.bank_matches (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies(id) on delete cascade,
  statement_id uuid not null references erp.bank_statements(id) on delete cascade,
  auto         boolean not null default false,
  entry_id     uuid references erp.journal_entries(id),   -- el asiento registrado desde la conciliación (K3)
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now()
);
create index if not exists bank_matches_statement on erp.bank_matches (statement_id);
create index if not exists bank_matches_company on erp.bank_matches (company_id);
create index if not exists bank_matches_entry on erp.bank_matches (entry_id);

create table if not exists erp.bank_statement_lines (
  id            uuid primary key default gen_random_uuid(),
  company_id    uuid not null references erp.companies(id) on delete cascade,
  statement_id  uuid not null references erp.bank_statements(id) on delete cascade,
  line_no       int not null,
  booking_date  date not null,
  value_date    date,
  concept       text not null,
  amount        numeric(15,2) not null check (amount <> 0),   -- > 0 entra en el banco · < 0 sale
  reference     text,
  match_id      uuid references erp.bank_matches(id) on delete set null,
  unique (statement_id, line_no)
);
create index if not exists bank_statement_lines_match on erp.bank_statement_lines (match_id);
create index if not exists bank_statement_lines_company on erp.bank_statement_lines (company_id);

create table if not exists erp.bank_match_ledger (
  match_id        uuid not null references erp.bank_matches(id) on delete cascade,
  journal_line_id uuid not null unique references erp.journal_lines(id),   -- un apunte, una sola pareja
  company_id      uuid not null references erp.companies(id) on delete cascade,
  primary key (match_id, journal_line_id)
);
create index if not exists bank_match_ledger_company on erp.bank_match_ledger (company_id);

do $$
declare t text;
begin
  foreach t in array array['bank_statements', 'bank_matches', 'bank_statement_lines', 'bank_match_ledger'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('grant select on erp.%I to authenticated', t);   -- se escriben solo con las funciones de abajo
  end loop;
end $$;

-- El extracto abierto que se puede tocar (o error)
create or replace function erp.open_statement(p_statement uuid) returns erp.bank_statements
language plpgsql stable security definer set search_path = erp, public as $$
declare s erp.bank_statements;
begin
  select * into s from erp.bank_statements where id = p_statement;
  if not found or not erp.can_write(s.company_id) then raise exception 'Bank statement not found (or no permission)'; end if;
  if s.status = 'closed' then raise exception 'This reconciliation is closed: reopen it to change it'; end if;
  return s;
end $$;

-- Los apuntes de la 572 que entran en una conciliación: los del período y los de antes que quedaron sin pareja en
-- una conciliación anterior de la misma cuenta (tránsito). Sin la apertura ni el cierre del ejercicio.
create or replace function erp.statement_ledger(p_statement uuid)
returns table (journal_line_id uuid, posting_date date, entry_no int, description text, amount numeric, match_id uuid)
language sql stable security definer set search_path = erp, public as $$
  -- la pareja solo cuenta en su conciliación: una anterior, ya cerrada, sigue viendo el apunte como lo dejó
  select jl.id, e.posting_date, e.entry_no, coalesce(nullif(jl.description, ''), e.description),
         (jl.debit - jl.credit)::numeric, case when bm.statement_id = s.id then m.match_id end
  from erp.bank_statements s
  join erp.journal_lines jl on jl.gl_account_id = s.gl_account_id
  join erp.journal_entries e on e.id = jl.entry_id
  left join erp.bank_match_ledger m on m.journal_line_id = jl.id
  left join erp.bank_matches bm on bm.id = m.match_id
  where s.id = p_statement and erp.can_read(s.company_id)
    and e.status = 'posted' and e.entry_type not in ('closing', 'closing_pl')
    and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
    and e.posting_date <= s.period_to
    and (e.posting_date >= s.period_from
         or (m.match_id is null and exists (select 1 from erp.bank_statements p
                                            where p.gl_account_id = s.gl_account_id and p.id <> s.id
                                              and p.period_to < s.period_from and e.posting_date <= p.period_to
                                              and e.posting_date >= p.period_from))
         or bm.statement_id = s.id)
  order by e.posting_date, e.entry_no, jl.line_no;
$$;

-- El saldo de apertura de un extracto nuevo: el cierre del extracto anterior o, si no hay, el saldo de la 572
create or replace function erp.statement_opening(p_account uuid, p_from date) returns numeric
language sql stable security definer set search_path = erp, public as $$
  select coalesce((select s.closing_balance from erp.bank_statements s where s.gl_account_id = p_account and s.period_to < p_from
                   order by s.period_to desc limit 1),
                  erp.cash_balance(p_account, p_from - 1));
$$;

-- Ningún extracto se solapa con otro de la misma cuenta
create or replace function erp.check_statement_period(p_account uuid, p_from date, p_to date) returns void
language plpgsql stable security definer set search_path = erp, public as $$
begin
  if exists (select 1 from erp.bank_statements s where s.gl_account_id = p_account
             and daterange(s.period_from, s.period_to, '[]') && daterange(p_from, p_to, '[]')) then
    raise exception 'There is already a bank statement for this account in that period';
  end if;
end $$;

-- ---------- K1 · el extracto de práctica ----------
create or replace function erp.generate_practice_statement(p_company uuid, p_account_no text, p_from date, p_to date,
                                                           p_seed int default null)
returns uuid language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_acc   erp.gl_accounts;
  v_id    uuid;
  v_seed  int := coalesce(p_seed, 1 + floor(random() * 9999)::int);
  v_open  numeric;
  v_diff  int := 0;
  v_n     int := 0;
  r       record;
  v_skip  uuid[] := '{}';
  v_typo  uuid;
  v_amt   numeric;
  v_s     text;
  v_inv   record;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to change this company'; end if;
  select g.* into v_acc from erp.gl_accounts g join erp.cash_accounts ca on ca.gl_account_id = g.id
  where g.company_id = p_company and g.account_no = p_account_no and ca.kind = 'bank' and ca.active;
  if not found then raise exception 'Choose an open bank account (572-575)'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a valid period'; end if;
  perform erp.check_statement_period(v_acc.id, p_from, p_to);
  perform setseed(((v_seed % 10000) / 10000.0) - 0.5);
  v_open := erp.statement_opening(v_acc.id, p_from);

  insert into erp.bank_statements (company_id, gl_account_id, period_from, period_to, opening_balance, closing_balance,
                                   source, seed)
  values (p_company, v_acc.id, p_from, p_to, v_open, v_open, 'practice', v_seed) returning id into v_id;

  -- Los apuntes del período (cobros y pagos que el banco también tiene)
  create temp table if not exists pg_temp.gen (jl uuid, d date, amount numeric, descr text, carry boolean) on commit drop;
  delete from pg_temp.gen;
  insert into pg_temp.gen
  select jl.id, e.posting_date, (jl.debit - jl.credit), coalesce(nullif(jl.description, ''), e.description), false
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
  where jl.gl_account_id = v_acc.id and e.status = 'posted' and e.entry_type not in ('closing', 'closing_pl')
    and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
    and e.posting_date between p_from and p_to;
  -- y lo que quedó en tránsito en la conciliación anterior: llega al banco el primer día del período
  insert into pg_temp.gen
  select l.journal_line_id, p_from, l.amount, l.description, true from erp.statement_ledger(v_id) l
  where l.posting_date < p_from and l.match_id is null;

  -- 1 · Tránsito: el último pago de los 5 últimos días no ha llegado al banco
  select array_agg(jl) into v_skip from (
    select jl from pg_temp.gen where amount < 0 and d > p_to - 5 and not carry order by d desc, amount limit 1) x;
  v_skip := coalesce(v_skip, '{}');
  v_diff := v_diff + coalesce(array_length(v_skip, 1), 0);

  -- 2 · Error de transcripción en la contabilidad: el banco tiene el importe de verdad, con dos cifras seguidas
  --     cambiadas y más pequeño (2.140 apuntado, 2.104 en el banco: la diferencia, 36, es múltiplo de 9)
  for r in select * from pg_temp.gen where not (jl = any (v_skip)) and not carry and abs(amount) >= 100 order by random() loop
    v_s := floor(abs(r.amount))::bigint::text;
    for i in 2 .. length(v_s) - 1 loop
      if substr(v_s, i, 1) > substr(v_s, i + 1, 1) then
        v_typo := r.jl;
        v_amt := sign(r.amount) * ((left(v_s, i - 1) || substr(v_s, i + 1, 1) || substr(v_s, i, 1) || substr(v_s, i + 2))::numeric
                                   + (abs(r.amount) - floor(abs(r.amount))));
        exit;
      end if;
    end loop;
    if v_typo is not null then v_diff := v_diff + 1; exit; end if;
  end loop;

  -- Las líneas que el banco comparte con la contabilidad (fecha valor 0-2 días después)
  for r in select * from pg_temp.gen where not (jl = any (v_skip)) order by d, amount loop
    v_n := v_n + 1;
    insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount)
    values (p_company, v_id, v_n, r.d, r.d + floor(random() * 3)::int,
            left(case when r.amount > 0 then 'Abono · ' else 'Cargo · ' end || coalesce(r.descr, ''), 120),
            case when r.jl = v_typo then v_amt else r.amount end);
  end loop;

  -- 3 · Lo que el banco tiene y la contabilidad no: comisión, intereses y un cobro sin registrar
  v_n := v_n + 1;
  insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount)
  values (p_company, v_id, v_n, p_to, p_to, 'Comisión de mantenimiento', -(12 + floor(random() * 19))::numeric);
  v_n := v_n + 1;
  insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount)
  values (p_company, v_id, v_n, p_to, p_to, 'Liquidación de intereses (neto)', round((1 + random() * 4)::numeric, 2));
  v_diff := v_diff + 2;
  select o.invoice_id, o.pending, coalesce(o.external_document_no, o.invoice_no) as doc, o.partner_name into v_inv
  from erp.open_items(p_company, p_to) o
  where o.invoice_type = 'sale' and o.pending > 0.005 order by random() limit 1;
  if found then
    v_n := v_n + 1;
    insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount, reference)
    values (p_company, v_id, v_n, greatest(p_from, p_to - 2), greatest(p_from, p_to - 2),
            left('Transferencia recibida · ' || coalesce(v_inv.partner_name, ''), 120), v_inv.pending, v_inv.doc);
    v_diff := v_diff + 1;
  end if;

  -- Ordenadas por fecha
  with o as (select id, row_number() over (order by booking_date, line_no) + 100000 as n from erp.bank_statement_lines where statement_id = v_id)
  update erp.bank_statement_lines l set line_no = o.n from o where o.id = l.id;
  update erp.bank_statement_lines set line_no = line_no - 100000 where statement_id = v_id;
  update erp.bank_statements s set hidden_differences = v_diff,
         closing_balance = v_open + coalesce((select sum(amount) from erp.bank_statement_lines where statement_id = v_id), 0)
  where s.id = v_id;
  return v_id;
end $$;

-- ---------- K1 · el extracto escrito a mano o con la plantilla CSV propia ----------
--   p: {company_id, account_no, period_from, period_to, opening_balance?, closing_balance?,
--       lines: [{booking_date, value_date?, concept, amount, reference?}]}
create or replace function erp.save_statement(p jsonb) returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_acc  erp.gl_accounts;
  v_from date := (p->>'period_from')::date;
  v_to   date := (p->>'period_to')::date;
  v_open numeric;
  v_id   uuid;
  l      jsonb;
  v_n    int := 0;
  v_sum  numeric := 0;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to change this company'; end if;
  select g.* into v_acc from erp.gl_accounts g join erp.cash_accounts ca on ca.gl_account_id = g.id
  where g.company_id = v_company and g.account_no = p->>'account_no' and ca.kind = 'bank' and ca.active;
  if not found then raise exception 'Choose an open bank account (572-575)'; end if;
  if v_from is null or v_to is null or v_to < v_from then raise exception 'Choose a valid period'; end if;
  if jsonb_array_length(coalesce(p->'lines', '[]')) = 0 then raise exception 'The statement has no lines'; end if;
  perform erp.check_statement_period(v_acc.id, v_from, v_to);
  v_open := coalesce(nullif(p->>'opening_balance', '')::numeric, erp.statement_opening(v_acc.id, v_from));
  insert into erp.bank_statements (company_id, gl_account_id, period_from, period_to, opening_balance, closing_balance, source)
  values (v_company, v_acc.id, v_from, v_to, v_open, v_open, 'manual') returning id into v_id;
  for l in select x from jsonb_array_elements(p->'lines') with ordinality t(x, i) order by (x->>'booking_date')::date, i loop
    v_n := v_n + 1;
    if nullif(l->>'booking_date', '') is null or (l->>'booking_date')::date not between v_from and v_to then
      raise exception 'Statement line %: the date must be within the period', v_n;
    end if;
    if coalesce(nullif(l->>'amount', '')::numeric, 0) = 0 then raise exception 'Statement line %: the amount cannot be zero', v_n; end if;
    insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount, reference)
    values (v_company, v_id, v_n, (l->>'booking_date')::date, nullif(l->>'value_date', '')::date,
            left(coalesce(nullif(btrim(l->>'concept'), ''), '—'), 120), round((l->>'amount')::numeric, 2), nullif(l->>'reference', ''));
    v_sum := v_sum + round((l->>'amount')::numeric, 2);
  end loop;
  if nullif(p->>'closing_balance', '') is not null and round((p->>'closing_balance')::numeric, 2) <> v_open + v_sum then
    raise exception 'The closing balance does not match: opening % plus the lines gives %', v_open, v_open + v_sum;
  end if;
  update erp.bank_statements set closing_balance = v_open + v_sum where id = v_id;
  return v_id;
end $$;

create or replace function erp.delete_statement(p_statement uuid) returns void
language plpgsql security definer set search_path = erp, public as $$
declare s erp.bank_statements;
begin
  s := erp.open_statement(p_statement);
  if exists (select 1 from erp.bank_statements x where x.gl_account_id = s.gl_account_id and x.period_from > s.period_to) then
    raise exception 'Delete the later bank statements of this account first';
  end if;
  delete from erp.bank_statements where id = s.id;   -- sus líneas y parejas, en cascada (los asientos se quedan)
end $$;

-- ---------- Emparejar ----------
create or replace function erp.match_lines(p_statement uuid, p_lines uuid[], p_journal_lines uuid[], p_auto boolean default false)
returns uuid language plpgsql security definer set search_path = erp, public set jit = off as $$
declare s erp.bank_statements; v_id uuid; v_bank numeric; v_books numeric; v_n int;
begin
  s := erp.open_statement(p_statement);
  -- Una línea del extracto con uno o varios apuntes; o, sin extracto, apuntes que se anulan entre sí (un cobro mal
  -- apuntado y su contraasiento: el banco nunca los vio)
  if coalesce(array_length(p_journal_lines, 1), 0) = 0
     or (coalesce(array_length(p_lines, 1), 0) = 0 and array_length(p_journal_lines, 1) < 2) then
    raise exception 'Choose at least one statement line and one ledger line';
  end if;
  p_lines := coalesce(p_lines, '{}');
  select count(*), coalesce(sum(amount), 0) into v_n, v_bank from erp.bank_statement_lines
  where statement_id = s.id and id = any (p_lines) and match_id is null;
  if v_n <> coalesce(array_length(p_lines, 1), 0) then raise exception 'Some statement lines are already matched or are not in this statement'; end if;
  select count(*), coalesce(sum(l.amount), 0) into v_n, v_books from erp.statement_ledger(s.id) l
  where l.journal_line_id = any (p_journal_lines) and l.match_id is null;
  if v_n <> array_length(p_journal_lines, 1) then raise exception 'Some ledger lines are already matched or are not in this reconciliation'; end if;
  if v_bank <> v_books then
    raise exception 'The amounts do not match: bank % and books %', v_bank, v_books;
  end if;
  insert into erp.bank_matches (company_id, statement_id, auto) values (s.company_id, s.id, p_auto) returning id into v_id;
  update erp.bank_statement_lines set match_id = v_id where id = any (p_lines);
  insert into erp.bank_match_ledger (match_id, journal_line_id, company_id)
  select v_id, x, s.company_id from unnest(p_journal_lines) x;
  return v_id;
end $$;

-- K2 · automático: mismo importe y fecha a ±3 días, con un único candidato en los dos lados
create or replace function erp.auto_match(p_statement uuid) returns int
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare s erp.bank_statements; r record; v_n int := 0;
begin
  s := erp.open_statement(p_statement);
  for r in
    with b as (select id, booking_date, amount from erp.bank_statement_lines where statement_id = s.id and match_id is null),
    k as (select journal_line_id, posting_date, amount from erp.statement_ledger(s.id) where match_id is null),
    c as (select b.id as bl, k.journal_line_id as jl from b join k on k.amount = b.amount and abs(k.posting_date - b.booking_date) <= 3)
    select c.bl, c.jl from c
    where (select count(*) from c c2 where c2.bl = c.bl) = 1 and (select count(*) from c c3 where c3.jl = c.jl) = 1
  loop
    perform erp.match_lines(s.id, array[r.bl], array[r.jl], true);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function erp.unmatch(p_match uuid) returns void
language plpgsql security definer set search_path = erp, public as $$
declare m erp.bank_matches;
begin
  select * into m from erp.bank_matches where id = p_match;
  if not found then raise exception 'Match not found (or no permission)'; end if;
  perform erp.open_statement(m.statement_id);
  if m.entry_id is not null then
    raise exception 'This line was posted from the reconciliation: reverse its entry in the journal instead';
  end if;
  update erp.bank_statement_lines set match_id = null where match_id = m.id;
  delete from erp.bank_matches where id = m.id;
end $$;

-- ---------- K3 · registrar desde la conciliación lo que el banco tiene y la contabilidad no ----------
--   Un cargo (< 0): cuenta D / 572 H (comisiones: 626). Un abono (> 0): 572 D (+ 473 D la retención) / cuenta H
--   (intereses: 769). Ni otra cuenta 57, ni clientes, proveedores o anticipos (eso va por sus módulos).
create or replace function erp.post_bank_line(p_line uuid, p_account_no text, p_withholding_pct numeric default 0,
                                              p_description text default null)
returns int language plpgsql security definer set search_path = erp, public set jit = off as $$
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
  if v_acc.account_no ~ '^(57|43|40|41|438|407|46|47)' then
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
end $$;

-- ---------- El estado de conciliación ----------
create or replace function erp.reconciliation_report(p_statement uuid) returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
declare s erp.bank_statements; v_books numeric; v_bank_open numeric; v_bank_in numeric; v_bank_out numeric;
        v_led_in numeric; v_led_out numeric; v_prev numeric; v_n_bank int; v_n_led int; v_adj numeric;
begin
  select * into s from erp.bank_statements where id = p_statement;
  if not found or not erp.can_read(s.company_id) then raise exception 'Bank statement not found (or no permission)'; end if;
  v_books := erp.cash_balance(s.gl_account_id, s.period_to);
  select coalesce(sum(amount) filter (where amount > 0), 0), coalesce(sum(amount) filter (where amount < 0), 0), count(*)
    into v_bank_in, v_bank_out, v_n_bank
  from erp.bank_statement_lines where statement_id = s.id and match_id is null;
  select coalesce(sum(amount) filter (where amount > 0), 0), coalesce(sum(amount) filter (where amount < 0), 0), count(*)
    into v_led_in, v_led_out, v_n_led
  from erp.statement_ledger(s.id) where match_id is null;
  v_prev := (select x.closing_balance from erp.bank_statements x where x.gl_account_id = s.gl_account_id and x.period_to < s.period_from
             order by x.period_to desc limit 1);
  v_adj := s.closing_balance - v_bank_in - v_bank_out + v_led_in + v_led_out;
  return jsonb_build_object(
    'bank_closing', s.closing_balance, 'bank_opening', s.opening_balance, 'previous_closing', v_prev,
    'opening_ok', v_prev is null or v_prev = s.opening_balance,
    'ledger_in_pending', v_led_in, 'ledger_out_pending', v_led_out,
    'bank_in_pending', v_bank_in, 'bank_out_pending', v_bank_out,
    'bank_unmatched', v_n_bank, 'ledger_unmatched', v_n_led,
    'adjusted', v_adj, 'books', v_books, 'difference', v_books - v_adj,
    'balanced', abs(v_books - v_adj) < 0.005,
    'can_close', abs(v_books - v_adj) < 0.005 and v_n_bank = 0 and s.status = 'open',
    'status', s.status, 'hidden_differences', s.hidden_differences);
end $$;

-- K4 · cerrar (si cuadra y no queda nada del banco sin explicar) y reabrir con motivo
create or replace function erp.close_reconciliation(p_statement uuid) returns void
language plpgsql security definer set search_path = erp, public as $$
declare s erp.bank_statements; r jsonb;
begin
  s := erp.open_statement(p_statement);
  r := erp.reconciliation_report(s.id);
  if (r->>'bank_unmatched')::int > 0 then
    raise exception 'There are % statement lines without a match: register or match them first', r->>'bank_unmatched';
  end if;
  if not (r->>'balanced')::boolean then
    raise exception 'The reconciliation does not balance: difference of %', r->>'difference';
  end if;
  update erp.bank_statements set status = 'closed', closed_at = now(), closed_by = auth.uid() where id = s.id;
end $$;

create or replace function erp.reopen_reconciliation(p_statement uuid, p_reason text) returns void
language plpgsql security definer set search_path = erp, public as $$
declare s erp.bank_statements;
begin
  select * into s from erp.bank_statements where id = p_statement;
  if not found or not erp.can_write(s.company_id) then raise exception 'Bank statement not found (or no permission)'; end if;
  if s.status <> 'closed' then raise exception 'This reconciliation is not closed'; end if;
  if btrim(coalesce(p_reason, '')) = '' then raise exception 'Write why you reopen it'; end if;
  update erp.bank_statements set status = 'open', reopened_at = now(), reopened_by = auth.uid(), reopen_reason = btrim(p_reason)
  where id = s.id;
end $$;

-- ---------- K5 · comprobación del auditor ----------
insert into erp.audit_checks (code, sort, area, severity, title, title_en, why, why_en, fix, fix_en, screen, concept) values
('bank_reconciliation', 68, 'ledger', 'warning',
 'Bancos sin conciliar',
 'Unreconciled banks',
 'Cada cuenta en banco con movimientos se concilia con su extracto al menos cada dos meses: así las comisiones y los intereses llegan a la PyG del mes que toca y un error se ve a tiempo.',
 'Each bank account with movements is reconciled with its statement at least every two months: so fees and interest reach the right month and an error is seen in time.',
 'Concilia el banco en Tesorería → Conciliación (con un extracto de práctica) y ciérrala cuando cuadre.',
 'Reconcile the bank in Treasury → Reconciliation (with a practice statement) and close it when it balances.',
 'treasury', 'openItem')
on conflict (code) do update set sort = excluded.sort, area = excluded.area, severity = excluded.severity,
  title = excluded.title, title_en = excluded.title_en, why = excluded.why, why_en = excluded.why_en,
  fix = excluded.fix, fix_en = excluded.fix_en, screen = excluded.screen, concept = excluded.concept;

-- ---------- Funciones que cambian ----------
-- AF-51 y SEG-34: las cuentas de anticipo y una factura de anticipo que no descuenta otro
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
      -- 0105 · AF-51: el anticipo de una compra de inmovilizado va a la 239 (material) o la 209 (intangible)
      if not erp.advance_account_ok(v_type, a.account_no) then
        raise exception 'Line %: an advance invoice goes to account % (advances)', r.n, case v_type when 'sale' then '438' else '407/239/209' end;
      end if;
      -- 0105 · SEG-34: una factura de anticipo no descuenta otro anticipo
      if r.adv is not null then
        raise exception 'Line %: an advance invoice cannot deduct another advance', r.n;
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
end $function$
;

-- SEG-34: la factura de anticipo no guarda advance_invoice_id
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
         case when erp.invoice_is_advance(p) then null   -- 0105 · SEG-34: la factura de anticipo no descuenta nada
              else nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid end   -- 0103: la línea que descuenta un anticipo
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
end $function$
;

-- AF-51 (la 239 y la 209 en los anticipos) y K5 (bancos sin conciliar)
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

-- El borrado de una empresa, con los extractos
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

revoke all on function erp.advance_account_ok(text, text), erp.open_statement(uuid), erp.statement_ledger(uuid),
  erp.statement_opening(uuid, date), erp.check_statement_period(uuid, date, date),
  erp.generate_practice_statement(uuid, text, date, date, int), erp.save_statement(jsonb), erp.delete_statement(uuid),
  erp.match_lines(uuid, uuid[], uuid[], boolean), erp.auto_match(uuid), erp.unmatch(uuid),
  erp.post_bank_line(uuid, text, numeric, text), erp.reconciliation_report(uuid), erp.close_reconciliation(uuid),
  erp.reopen_reconciliation(uuid, text) from public, anon;
grant execute on function erp.advance_account_ok(text, text), erp.statement_ledger(uuid),
  erp.generate_practice_statement(uuid, text, date, date, int), erp.save_statement(jsonb), erp.delete_statement(uuid),
  erp.match_lines(uuid, uuid[], uuid[], boolean), erp.auto_match(uuid), erp.unmatch(uuid),
  erp.post_bank_line(uuid, text, numeric, text), erp.reconciliation_report(uuid), erp.close_reconciliation(uuid),
  erp.reopen_reconciliation(uuid, text) to authenticated;
