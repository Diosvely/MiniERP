-- =====================================================================
-- 0144 · v1.8.0 · HOTEL III-a: TUROPERADORES, TARJETA VIRTUAL E INVERSIÓN DEL SUJETO PASIVO (ADR 0119)
-- ---------------------------------------------------------------------
-- Diseño «Hotel III-a» (25-12-2026). Todos los criterios, pendientes de validar por Diosvely.
--   · CONTRATOS DE CUPO (erp.allotment_contracts, erp.allotment_lines, erp.allotment_status): el hotel guarda cada noche unas
--     habitaciones a un cliente. Lo que no vende antes del plazo vuelve al hotel, y las reservas en firme (erp.on_the_books) lo dicen.
--   · FACTURA DEL MES (erp.monthly_settlement): una factura con las noches del mes de un cliente, y sus facturas periódicas.
--   · CUENTA DEL CLIENTE (erp.partner_statement): facturas, cobros, saldo y antigüedad a una fecha. Reutiliza erp.open_items y erp.aging.
--   · TARJETA VIRTUAL (erp.charge_virtual_card): la agencia cobra al cliente y paga al hotel el neto. El banco se queda su comisión (626).
--   · INVERSIÓN DEL SUJETO PASIVO (erp.proposed_tax_code): una compra a un proveedor de fuera de Canarias propone IGIC7_ISP.
--   · LA FICHA DEL HOTEL: uso del cupo, noches liberadas, periodo medio de cobro, saldo vencido y peso del prepago.
-- Ningún contrato crea asientos. Los crean la factura del mes y el cobro con la tarjeta.
-- Pruebas: fase 128. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.allotment_contracts (
  id            uuid primary key default gen_random_uuid(),
  company_id    uuid not null references erp.companies (id) on delete cascade,
  partner_id    uuid not null references erp.business_partners (id) on delete cascade,
  code          text not null check (length(btrim(code)) between 1 and 20),
  start_date    date not null,                                          -- la primera noche
  end_date      date not null,                                          -- la última noche
  rooms         int not null check (rooms > 0),                         -- habitaciones por noche
  release_days  int not null default 14 check (release_days between 0 and 365),
  note          text check (length(note) <= 200),
  created_by    uuid default auth.uid(),
  created_at    timestamptz not null default now(),
  unique (company_id, code),
  check (end_date >= start_date)
);
comment on table erp.allotment_contracts is 'Rooms kept every night for a customer (allotment); what is not sold is released before arrival';
create index if not exists allotment_contracts_company_idx on erp.allotment_contracts (company_id, start_date);
create index if not exists allotment_contracts_partner_idx on erp.allotment_contracts (partner_id);
create index if not exists allotment_contracts_user_idx on erp.allotment_contracts (created_by);

create table if not exists erp.allotment_lines (
  contract_id  uuid not null references erp.allotment_contracts (id) on delete cascade,
  company_id   uuid not null references erp.companies (id) on delete cascade,
  bundle_id    uuid not null references erp.bundles (id) on delete cascade,
  price        numeric(15, 2) not null check (price > 0),               -- neto, por habitación y noche, sin impuesto
  primary key (contract_id, bundle_id)
);
comment on table erp.allotment_lines is 'Net price per room and night for each board of an allotment contract';
create index if not exists allotment_lines_company_idx on erp.allotment_lines (company_id);
create index if not exists allotment_lines_bundle_idx on erp.allotment_lines (bundle_id);

do $$ declare t text; begin
  foreach t in array array['allotment_contracts', 'allotment_lines'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- Cómo se cobra cada estancia. Con tarjeta virtual, price es el NETO que paga la agencia; public_price, lo que paga el cliente
alter table erp.stays add column if not exists collect_model text not null default 'hotel' check (collect_model in ('hotel', 'virtual_card'));
alter table erp.stays add column if not exists public_price numeric(15, 2) check (public_price > 0);
alter table erp.stays add column if not exists commission_pct numeric(5, 2) check (commission_pct >= 0 and commission_pct < 100);
comment on column erp.stays.collect_model is 'hotel: the guest pays at the hotel · virtual_card: the agency collects and pays the net price with a virtual card';
comment on column erp.stays.public_price is 'Virtual card: price per room and night paid by the guest to the agency (price is the net one)';
comment on column erp.stays.commission_pct is 'Virtual card: commission kept by the agency, %';

-- ---------------------------------------------------------------------
-- 2) Contratos de cupo
--   p: { company_id, id (para cambiarlo), code, partner_id, start_date, end_date, rooms, release_days, note, lines: [{ bundle, price }] }
-- ---------------------------------------------------------------------
create or replace function erp.save_allotment_contract(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_id uuid := nullif(p->>'id', '')::uuid; v_code text := nullif(btrim(p->>'code'), '');
  v_partner erp.business_partners; v_from date := nullif(btrim(p->>'start_date'), '')::date; v_to date := nullif(btrim(p->>'end_date'), '')::date;
  v_rooms int := nullif(btrim(p->>'rooms'), '')::int; v_days int := coalesce(nullif(btrim(p->>'release_days'), '')::int, 14); x record; v_bundle uuid; v_other text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the allotments of this company'; end if;
  if v_id is not null and not exists (select 1 from erp.allotment_contracts c where c.id = v_id and c.company_id = v_company) then raise exception 'Unknown allotment contract'; end if;
  select * into v_partner from erp.business_partners b where b.id = nullif(p->>'partner_id', '')::uuid and b.company_id = v_company;
  if v_partner.id is null or v_partner.partner_type <> 'customer' then raise exception 'Choose the customer of the allotment'; end if;
  if v_from is null or v_to is null or v_to < v_from then raise exception 'Write the first and the last night of the allotment'; end if;
  if v_to - v_from > 730 then raise exception 'An allotment lasts two years at most'; end if;
  if v_rooms is null or v_rooms <= 0 then raise exception 'Write how many rooms are kept every night'; end if;
  if v_days not between 0 and 365 then raise exception 'The release days go from 0 to 365'; end if;
  if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write the net price of at least one board'; end if;
  perform pg_advisory_xact_lock(hashtext('allotments/' || v_company));
  -- las noches se cuentan por cliente: dos contratos suyos en las mismas fechas las contarían dos veces
  select c.code into v_other from erp.allotment_contracts c where c.company_id = v_company and c.partner_id = v_partner.id and c.id is distinct from v_id and c.start_date <= v_to and c.end_date >= v_from limit 1;
  if v_other is not null then raise exception 'That customer already has the allotment % on those dates', v_other; end if;
  if v_code is null then select 'C-' || lpad((count(*) + 1)::text, 3, '0') into v_code from erp.allotment_contracts c where c.company_id = v_company; end if;
  if exists (select 1 from erp.allotment_contracts c where c.company_id = v_company and c.code = v_code and c.id is distinct from v_id) then raise exception 'Allotment % already exists', v_code; end if;
  if v_id is null then
    insert into erp.allotment_contracts (company_id, partner_id, code, start_date, end_date, rooms, release_days, note)
    values (v_company, v_partner.id, v_code, v_from, v_to, v_rooms, v_days, nullif(btrim(p->>'note'), '')) returning id into v_id;
  else
    update erp.allotment_contracts set partner_id = v_partner.id, code = v_code, start_date = v_from, end_date = v_to, rooms = v_rooms, release_days = v_days, note = nullif(btrim(p->>'note'), '') where id = v_id;
    delete from erp.allotment_lines where contract_id = v_id;
  end if;
  for x in select btrim(l->>'bundle') as bundle, round(nullif(btrim(l->>'price'), '')::numeric, 2) as price from jsonb_array_elements(p->'lines') l loop
    select b.id into v_bundle from erp.bundles b where b.company_id = v_company and (b.code = upper(x.bundle) or b.id::text = x.bundle);
    if v_bundle is null then raise exception 'Choose the board of every price of the allotment'; end if;
    if x.price is null or x.price <= 0 then raise exception 'Write a net price over zero for every board'; end if;
    if exists (select 1 from erp.allotment_lines l where l.contract_id = v_id and l.bundle_id = v_bundle) then raise exception 'Each board goes only once in the allotment'; end if;
    insert into erp.allotment_lines (contract_id, company_id, bundle_id, price) values (v_id, v_company, v_bundle, x.price);
  end loop;
  return jsonb_build_object('id', v_id, 'code', v_code, 'nights', v_rooms * (v_to - v_from + 1));
end $$;

create or replace function erp.delete_allotment_contract(p_contract uuid)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare c erp.allotment_contracts;
begin
  select * into c from erp.allotment_contracts where id = p_contract;
  if c.id is null or not erp.can_write(c.company_id) then raise exception 'No permission to change the allotments of this company'; end if;
  delete from erp.allotment_lines where contract_id = c.id;
  delete from erp.allotment_contracts where id = c.id;
  return jsonb_build_object('code', c.code);
end $$;

-- El cupo de cada noche del mes, visto al empezar el día p_date (interna). Vendido: lo que el cliente había reservado antes y no había
-- anulado. Sin vender: guardado hasta que faltan release_days días para esa noche; desde ese día, liberado
create or replace function erp.allotment_days(p_company uuid, p_date date, p_month date)
returns table (contract_id uuid, day date, rooms int, sold int, extra int, released int, held int)
language sql stable security definer set search_path = erp, public as $$
  with m as (select date_trunc('month', p_month)::date as f, (date_trunc('month', p_month) + interval '1 month')::date - 1 as t),
  c as (select a.* from erp.allotment_contracts a, m where a.company_id = p_company and a.start_date <= m.t and a.end_date >= m.f),
  s as (select y.* from erp.stays y, m where y.company_id = p_company and y.status <> 'no_show' and y.check_in <= m.t and y.check_out > m.f
          and y.partner_id in (select c.partner_id from c) and coalesce(y.booked_on, y.check_in) < p_date and (y.cancelled_on is null or y.cancelled_on >= p_date)),
  d as (select c.id, c.rooms, c.release_days, g::date as day,
               (select coalesce(sum(s.rooms), 0)::int from s where s.partner_id = c.partner_id and s.check_in <= g::date and s.check_out > g::date) as taken
        from c, m, generate_series(greatest(c.start_date, m.f), least(c.end_date, m.t), interval '1 day') g)
  select d.id, d.day, d.rooms, least(d.taken, d.rooms), greatest(d.taken - d.rooms, 0),
         case when p_date >= d.day - d.release_days then greatest(d.rooms - d.taken, 0) else 0 end,
         case when p_date >= d.day - d.release_days then 0 else greatest(d.rooms - d.taken, 0) end
  from d;
$$;

create or replace function erp.allotment_status(p_company uuid, p_date date, p_month date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date := date_trunc('month', p_month)::date; v jsonb; v_tot jsonb; v_days jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null or p_month is null then raise exception 'Choose the date and the month'; end if;
  with d as (select * from erp.allotment_days(p_company, p_date, f)),
  k as (select d.contract_id, sum(d.rooms) as allotted, sum(d.sold) as sold, sum(d.extra) as extra, sum(d.released) as released, sum(d.held) as held from d group by 1),
  n as (select d.day, sum(d.rooms) as rooms, sum(d.sold) as sold, sum(d.released) as released, sum(d.held) as held from d group by 1)
  select (select jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'partner_id', c.partner_id, 'partner', b.name, 'start_date', c.start_date, 'end_date', c.end_date, 'rooms', c.rooms, 'release_days', c.release_days, 'note', c.note,
            'first_release', c.start_date - c.release_days, 'last_release', c.end_date - c.release_days,
            'allotted', k.allotted, 'sold', k.sold, 'extra', k.extra, 'released', k.released, 'held', k.held, 'use_pct', round(100.0 * k.sold / nullif(k.allotted, 0), 2),
            'lines', (select jsonb_agg(jsonb_build_object('bundle', u.code, 'name', u.name, 'name_en', u.name_en, 'price', l.price) order by u.code) from erp.allotment_lines l join erp.bundles u on u.id = l.bundle_id where l.contract_id = c.id)) order by c.start_date, c.code)
          from k join erp.allotment_contracts c on c.id = k.contract_id join erp.business_partners b on b.id = c.partner_id),
         (select jsonb_build_object('allotted', coalesce(sum(k.allotted), 0), 'sold', coalesce(sum(k.sold), 0), 'extra', coalesce(sum(k.extra), 0), 'released', coalesce(sum(k.released), 0), 'held', coalesce(sum(k.held), 0),
            'use_pct', round(100.0 * sum(k.sold) / nullif(sum(k.allotted), 0), 2)) from k),
         (select jsonb_agg(jsonb_build_object('day', n.day, 'rooms', n.rooms, 'sold', n.sold, 'released', n.released, 'held', n.held) order by n.day) from n)
    into v, v_tot, v_days;
  return jsonb_build_object('date', p_date, 'month', f, 'contracts', coalesce(v, '[]'), 'total', v_tot, 'days', coalesce(v_days, '[]'));
end $$;

-- La pantalla: el mes elegido y todos los contratos. Sin mes, el del contrato más reciente; sin fecha, el último día del mes
create or replace function erp.allotment_screen(p_company uuid, p_date date default null, p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  f := date_trunc('month', coalesce(p_month, (select max(c.start_date) from erp.allotment_contracts c where c.company_id = p_company), erp.flash_default_date(p_company), current_date))::date;
  return erp.allotment_status(p_company, coalesce(p_date, (f + interval '1 month')::date - 1), f)
    || jsonb_build_object('all', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'partner', b.name, 'start_date', c.start_date, 'end_date', c.end_date, 'rooms', c.rooms) order by c.start_date, c.code), '[]')
                                  from erp.allotment_contracts c join erp.business_partners b on b.id = c.partner_id where c.company_id = p_company));
end $$;

-- ---------------------------------------------------------------------
-- 3) La factura del mes de un cliente: sus noches y sus facturas periódicas
-- ---------------------------------------------------------------------
create or replace function erp.monthly_settlement_preview(p_company uuid, p_partner uuid, p_month date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date := date_trunc('month', p_month)::date; t date; b erp.business_partners; v_st jsonb; v_rec jsonb; v_later jsonb; v_base numeric; v_tax numeric; v_rb numeric; v_rt numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'Choose the month to invoice'; end if;
  select * into b from erp.business_partners x where x.id = p_partner and x.company_id = p_company and x.partner_type = 'customer';
  if b.id is null then raise exception 'Choose the customer to invoice'; end if;
  t := (f + interval '1 month')::date - 1;
  -- las que acaban en el mes (la que sale el día 1 del siguiente ha dormido su última noche en este); las de tarjeta virtual van aparte
  select jsonb_build_object('stays', count(*), 'nights', coalesce(sum(s.rooms * (s.check_out - s.check_in)), 0), 'base', coalesce(sum(s.rooms * (s.check_out - s.check_in) * s.price), 0),
           'off_contract', count(*) filter (where l.price is not null and l.price <> s.price)), coalesce(sum(s.rooms * (s.check_out - s.check_in) * s.price), 0)
    into v_st, v_base
  from erp.stays s left join erp.allotment_contracts c on c.company_id = p_company and c.partner_id = p_partner and s.check_in between c.start_date and c.end_date
  left join erp.allotment_lines l on l.contract_id = c.id and l.bundle_id = s.bundle_id
  where s.company_id = p_company and s.partner_id = p_partner and s.status in ('reserved', 'in_house') and s.collect_model = 'hotel' and s.check_out - 1 between f and t;
  select coalesce(sum(q.tax), 0) into v_tax from (select round(sum(s.rooms * (s.check_out - s.check_in) * s.price) * c.rate_pct / 100, 2) as tax from erp.stays s join erp.tax_codes c on c.code = s.tax_code
    where s.company_id = p_company and s.partner_id = p_partner and s.status in ('reserved', 'in_house') and s.collect_model = 'hotel' and s.check_out - 1 between f and t group by c.code, c.rate_pct) q;
  select jsonb_build_object('stays', count(*), 'nights', coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, f, t)), 0)) into v_later
  from erp.stays s where s.company_id = p_company and s.partner_id = p_partner and s.status in ('reserved', 'in_house') and s.collect_model = 'hotel' and s.check_in <= t and s.check_out - 1 > t;
  select coalesce(jsonb_agg(jsonb_build_object('description', r.description, 'amount', r.amount, 'date', d.invoice_date) order by d.invoice_date, r.description), '[]'), coalesce(sum(r.amount), 0), coalesce(sum(round(r.amount * c.rate_pct / 100, 2)), 0)
    into v_rec, v_rb, v_rt
  from erp.recurring_due(p_company, extract(year from f)::int, extract(month from f)::int) d join erp.recurring_invoices r on r.id = d.recurring_id join erp.tax_codes c on c.code = r.tax_code
  where r.partner_id = p_partner and d.invoice_id is null;
  return jsonb_build_object('partner', b.name, 'month', f, 'date', t, 'due_date', t + b.payment_days, 'payment_days', b.payment_days, 'stays', v_st, 'later', v_later, 'recurring', v_rec,
    'base', v_base + v_rb, 'tax', v_tax + v_rt, 'total', v_base + v_rb + v_tax + v_rt,
    'nothing', (v_st->>'stays')::int = 0 and jsonb_array_length(v_rec) = 0,
    'issued', (select coalesce(jsonb_agg(jsonb_build_object('invoice_no', i.invoice_no, 'date', i.invoice_date, 'total', i.total_amount) order by i.invoice_date, i.invoice_no), '[]') from erp.invoices i
               where i.company_id = p_company and i.partner_id = p_partner and i.invoice_type = 'sale' and i.invoice_date between f and t));
end $$;

-- Una factura periódica de un mes (interna): la usan erp.run_recurring y erp.monthly_settlement
create or replace function erp.recurring_issue(p_company uuid, p_recurring uuid, p_date date)
returns uuid language plpgsql security definer set search_path = erp, public set jit = off as $$
declare r erp.recurring_invoices; v_inv uuid;
begin
  select * into r from erp.recurring_invoices x where x.id = p_recurring and x.company_id = p_company;
  select q.invoice_id into v_inv from erp.post_invoice(jsonb_build_object('company_id', p_company, 'invoice_type', 'sale', 'document_kind', 'invoice', 'partner_id', r.partner_id,
    'invoice_date', p_date, 'description', r.description || ' · ' || to_char(p_date, 'MM/YYYY'), 'withholding_code', r.withholding_code,
    'lines', jsonb_build_array(jsonb_build_object('account_no', (select g.account_no from erp.gl_accounts g where g.id = r.gl_account_id), 'amount', r.amount, 'tax_code', r.tax_code)))) q;
  insert into erp.recurring_runs (company_id, recurring_id, year, month, invoice_id) values (p_company, r.id, extract(year from p_date)::int, extract(month from p_date)::int, v_inv);
  return v_inv;
end $$;

create or replace function erp.monthly_settlement(p_company uuid, p_partner uuid, p_month date)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare f date := date_trunc('month', p_month)::date; t date; x jsonb; r record; v_ids uuid[]; v_inv uuid[] := '{}';
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('recurring/' || p_company));
  x := erp.monthly_settlement_preview(p_company, p_partner, p_month);
  if (x->>'nothing')::boolean then raise exception 'There is nothing left to invoice to % in %', x->>'partner', to_char(f, 'MM/YYYY'); end if;
  t := (x->>'date')::date;
  perform erp.open_month_of(p_company, t);
  -- una factura por tipo de impuesto: lo normal es una sola
  for r in select s.tax_code, array_agg(s.id order by s.code) as ids from erp.stays s
           where s.company_id = p_company and s.partner_id = p_partner and s.status in ('reserved', 'in_house') and s.collect_model = 'hotel' and s.check_out - 1 between f and t group by s.tax_code order by 1 loop
    v_inv := v_inv || (erp.stay_checkout(jsonb_build_object('stay_ids', to_jsonb(r.ids), 'date', t, 'collect', false))->>'invoice_id')::uuid;
  end loop;
  for r in select d.recurring_id, d.invoice_date from erp.recurring_due(p_company, extract(year from f)::int, extract(month from f)::int) d join erp.recurring_invoices q on q.id = d.recurring_id
           where q.partner_id = p_partner and d.invoice_id is null order by d.invoice_date, d.recurring_id loop
    v_inv := v_inv || erp.recurring_issue(p_company, r.recurring_id, r.invoice_date);
  end loop;
  return (select jsonb_build_object('partner', x->>'partner', 'month', f, 'nights', x->'stays'->'nights', 'invoices', jsonb_agg(jsonb_build_object('id', i.id, 'invoice_no', i.invoice_no, 'date', i.invoice_date, 'due_date', i.due_date,
            'base', i.total_base, 'tax', i.total_tax, 'total', i.total_amount) order by i.invoice_no), 'base', sum(i.total_base), 'tax', sum(i.total_tax), 'total', sum(i.total_amount)) from erp.invoices i where i.id = any (v_inv));
end $$;

-- ---------------------------------------------------------------------
-- 4) La cuenta del cliente: extracto, saldo y antigüedad a una fecha (sirve a cualquier empresa)
-- ---------------------------------------------------------------------
-- Periodo medio de cobro: lo pendiente ÷ lo facturado en el mes y los dos anteriores × los días de esos tres meses
create or replace function erp.collection_days(p_pending numeric, p_invoiced numeric, p_days int)
returns numeric language sql immutable set search_path = erp, public as $$ select round(p_pending * p_days / nullif(p_invoiced, 0), 1) $$;

create or replace function erp.partners_collection(p_company uuid, p_partners uuid[], p_date date)
returns jsonb language sql stable security definer set search_path = erp, public as $$
  with w as (select (date_trunc('month', p_date) - interval '2 months')::date as f),
  o as (select coalesce(sum(i.pending) filter (where i.pending > 0), 0) as pending from erp.open_items(p_company, p_date) i where i.invoice_type = 'sale' and i.partner_id = any (p_partners)),
  s as (select coalesce(sum(i.total_amount), 0) as invoiced from erp.invoices i, w where i.company_id = p_company and i.invoice_type = 'sale' and i.document_kind in ('invoice', 'credit_memo') and i.partner_id = any (p_partners) and i.posting_date between w.f and p_date)
  select jsonb_build_object('from', w.f, 'days', p_date - w.f + 1, 'pending', o.pending, 'invoiced', s.invoiced, 'dso', erp.collection_days(o.pending, s.invoiced, p_date - w.f + 1)) from w, o, s;
$$;

create or replace function erp.partner_statement(p_company uuid, p_partner uuid, p_date date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare b erp.business_partners; d date := coalesce(p_date, current_date); v_type text; v_sign int; v_lines jsonb; v_open jsonb; v_total numeric; a record;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select * into b from erp.business_partners x where x.id = p_partner and x.company_id = p_company;
  if b.id is null then raise exception 'Choose the customer of the statement'; end if;
  v_type := case when b.partner_type in ('vendor', 'creditor') then 'purchase' else 'sale' end; v_sign := case v_type when 'sale' then 1 else -1 end;
  with o as (select * from erp.open_items(p_company, d) i where i.partner_id = p_partner),
  m as (
    select o.posting_date as at, 1 as ord, o.invoice_no as ref, 'invoice' as kind, o.external_document_no as ext, o.due_date as due, o.amount_due as up, 0::numeric as down from o
    union all
    select i.posting_date, 2, i.invoice_no, 'credit', i.external_document_no, null, 0, -(i.total_amount - i.withholding_amount - i.retention_amount) from erp.invoices i
    where i.company_id = p_company and i.partner_id = p_partner and i.document_kind = 'credit_memo' and i.corrected_invoice_id is not null and i.posting_date <= d
    union all
    -- cada cobro con las facturas que paga: el parcial se reconoce porque su factura sigue abierta
    select p.payment_date, 3, string_agg(i.invoice_no, ', ' order by i.invoice_no), 'payment', null, null, 0, sum(ap.amount)
    from erp.payments p join erp.payment_applications ap on ap.payment_id = p.id join erp.invoices i on i.id = ap.invoice_id
    where p.company_id = p_company and p.partner_id = p_partner and p.payment_date <= d and (ap.unapplied_on is null or ap.unapplied_on > d)
      and (p.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = p.cancel_entry_id) > d)
    group by p.id, p.payment_date),
  z as (select m.*, sum(m.up - m.down) over (order by m.at, m.ord, m.ref rows unbounded preceding) as balance from m)
  select (select jsonb_agg(jsonb_build_object('date', z.at, 'kind', z.kind, 'ref', z.ref, 'external', z.ext, 'due_date', z.due, 'charge', z.up, 'payment', z.down, 'balance', z.balance) order by z.at, z.ord, z.ref) from z),
         (select coalesce(sum(z.up - z.down), 0) from z),
         (select jsonb_agg(jsonb_build_object('invoice_no', coalesce(o.external_document_no, o.invoice_no), 'invoice_date', o.invoice_date, 'due_date', o.due_date, 'amount', o.amount_due + o.credited, 'paid', o.paid, 'pending', o.pending, 'days_overdue', coalesce(o.days_overdue, 0)) order by o.due_date, o.invoice_no) from o where o.pending <> 0)
    into v_lines, v_total, v_open;
  select * into a from erp.aging(p_company, v_type, d) g where g.partner_id = p_partner;
  return jsonb_build_object('partner_id', b.id, 'partner', b.name, 'type', v_type, 'date', d, 'payment_days', b.payment_days, 'lines', coalesce(v_lines, '[]'), 'open', coalesce(v_open, '[]'), 'balance', v_total,
    'aging', jsonb_build_object('not_due', coalesce(a.not_due, 0), 'd1_30', coalesce(a.d1_30, 0), 'd31_60', coalesce(a.d31_60, 0), 'd61_90', coalesce(a.d61_90, 0), 'd90_plus', coalesce(a.d90_plus, 0)),
    'overdue', coalesce(a.total - a.not_due, 0), 'account_balance', coalesce(a.account_balance, 0),
    'collection', case when v_type = 'sale' then erp.partners_collection(p_company, array[b.id], d) end);
end $$;

-- ---------------------------------------------------------------------
-- 5) La tarjeta virtual de una agencia que cobra por adelantado
-- ---------------------------------------------------------------------
-- La misma estancia con los dos modelos (función pura; Vitest comprueba lo mismo en src/allotments.js):
--   en el hotel, el cliente paga el precio entero y la agencia factura su comisión (623); con tarjeta, la agencia paga el neto y el banco cobra (626)
create or replace function erp.prepaid_compare(p_nights int, p_price numeric, p_commission_pct numeric, p_tax_pct numeric, p_fee_pct numeric)
returns jsonb language sql immutable set search_path = erp, public as $$
  with a as (select round(p_nights * p_price, 2) as sale, round(p_price * (1 - p_commission_pct / 100), 2) as net_price),
  b as (select a.*, round(p_nights * a.net_price, 2) as net, round(a.sale * p_commission_pct / 100, 2) as commission, round(a.sale * p_tax_pct / 100, 2) as sale_tax from a),
  c as (select b.*, round(b.net * p_tax_pct / 100, 2) as net_tax from b),
  d as (select c.*, round((c.net + c.net_tax) * p_fee_pct / 100, 2) as fee from c)
  select jsonb_build_object('nights', p_nights, 'price', p_price, 'net_price', d.net_price, 'commission_pct', p_commission_pct, 'fee_pct', p_fee_pct, 'tax_pct', p_tax_pct,
    'hotel', jsonb_build_object('revenue', d.sale, 'commission', d.commission, 'fee', 0, 'result', d.sale - d.commission, 'tax', d.sale_tax, 'invoice', d.sale + d.sale_tax, 'bank', d.sale + d.sale_tax - d.commission),
    'virtual_card', jsonb_build_object('revenue', d.net, 'commission', 0, 'fee', d.fee, 'result', d.net - d.fee, 'tax', d.net_tax, 'invoice', d.net + d.net_tax, 'bank', d.net + d.net_tax - d.fee)) from d;
$$;

create or replace function erp.virtual_card_preview(p_stay uuid, p_fee_pct numeric default 1.5)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare s erp.stays; v_paid boolean;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_read(s.company_id) then raise exception 'Unknown stay'; end if;
  if s.collect_model <> 'virtual_card' then raise exception 'Stay % is not paid with a virtual card', s.code; end if;
  if p_fee_pct is null or p_fee_pct < 0 or p_fee_pct >= 100 then raise exception 'The bank fee goes from 0 to less than 100 %%'; end if;
  v_paid := s.invoice_id is not null and coalesce((select o.pending from erp.open_items(s.company_id, '9999-12-31') o where o.invoice_id = s.invoice_id), 0) <= 0;
  return erp.prepaid_compare(s.rooms * (s.check_out - s.check_in), coalesce(s.public_price, s.price), coalesce(s.commission_pct, 0), (select c.rate_pct from erp.tax_codes c where c.code = s.tax_code), p_fee_pct)
    || jsonb_build_object('stay_id', s.id, 'code', s.code, 'partner', (select b.name from erp.business_partners b where b.id = s.partner_id), 'check_in', s.check_in, 'check_out', s.check_out, 'status', s.status, 'charged', v_paid);
end $$;

create or replace function erp.charge_virtual_card(p_stay uuid, p_date date default null, p_fee_pct numeric default 1.5, p_bank_account text default null)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare s erp.stays; v_date date; v_inv uuid; v_no text; v_total numeric; v_fee numeric; v_bank uuid; v_client uuid; v_fy erp.fiscal_years; v_entry uuid; v_entry_no int; v_pay uuid; v_desc text;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_write(s.company_id) then raise exception 'No permission to register stays in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || s.company_id));
  select * into s from erp.stays where id = p_stay;
  if s.collect_model <> 'virtual_card' then raise exception 'Stay % is not paid with a virtual card', s.code; end if;
  if s.status in ('cancelled', 'no_show') then raise exception 'Stay % did not take place: there is nothing to charge', s.code; end if;
  if p_fee_pct is null or p_fee_pct < 0 or p_fee_pct >= 100 then raise exception 'The bank fee goes from 0 to less than 100 %%'; end if;
  v_date := coalesce(p_date, s.check_out);
  if v_date < s.check_out then raise exception 'The virtual card is charged from the check-out on (%)', to_char(s.check_out, 'DD/MM/YYYY'); end if;
  v_fy := erp.open_year_of(s.company_id, v_date);
  v_inv := coalesce(s.invoice_id, (erp.stay_checkout(jsonb_build_object('stay_id', s.id, 'date', v_date, 'collect', false))->>'invoice_id')::uuid);
  select o.pending, o.invoice_no into v_total, v_no from erp.open_items(s.company_id, '9999-12-31') o where o.invoice_id = v_inv;
  if coalesce(v_total, 0) <= 0 then raise exception 'The invoice of stay % is already collected', s.code; end if;
  v_fee := round(v_total * p_fee_pct / 100, 2);
  select g.id into v_bank from erp.gl_accounts g where g.company_id = s.company_id and g.account_type = 'posting' and g.account_no = erp.bank_account_of(s.company_id, p_bank_account);
  if v_bank is null or (select left(g.account_no, 3) from erp.gl_accounts g where g.id = v_bank) <> '572' then raise exception 'Choose the bank account (572)'; end if;
  select b.gl_account_id into v_client from erp.business_partners b where b.id = s.partner_id;
  v_desc := 'Cobro con tarjeta virtual de la factura ' || v_no || ' · ' || s.code;
  -- el banco abona el neto y se queda su comisión; la factura queda cobrada entera
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no) values (s.company_id, v_fy.id, v_date, v_desc, v_no) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values (v_entry, s.company_id, 1, v_bank, v_total - v_fee, 0, 'Abono del banco');
  if v_fee > 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values (v_entry, s.company_id, 2, erp.adjust_account(s.company_id, '626', 'Servicios bancarios (comisiones de tarjeta)'), v_fee, 0, 'Comisión del banco');
  end if;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values (v_entry, s.company_id, case when v_fee > 0 then 3 else 2 end, v_client, 0, v_total, s.partner_id, 'La agencia paga la factura ' || v_no);
  v_entry_no := erp.post_entry(v_entry);
  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
  values (s.company_id, 'collection', s.partner_id, v_date, v_bank, v_total - v_fee, v_desc, v_entry) returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount) values (v_pay, v_inv, s.company_id, v_total);
  return jsonb_build_object('stay_id', s.id, 'code', s.code, 'invoice_id', v_inv, 'invoice_no', v_no, 'total', v_total, 'fee', v_fee, 'bank', v_total - v_fee, 'entry_no', v_entry_no);
end $$;

-- ---------------------------------------------------------------------
-- 6) Inversión del sujeto pasivo: el código que se propone en una compra
-- ---------------------------------------------------------------------
-- Una empresa canaria que contrata un servicio a un proveedor de fuera de Canarias se autorrepercute el IGIC. Solo propone: decide la persona
create or replace function erp.proposed_tax_code(p_company uuid, p_partner uuid, p_type text)
returns text language sql stable security definer set search_path = erp, public as $$
  select ts.tax_code from erp.companies c join erp.business_partners b on b.company_id = c.id and b.id = p_partner
  join erp.tax_setup ts on ts.company_id = c.id and ts.tax_code = 'IGIC7_ISP' and not ts.blocked
  where c.id = p_company and erp.can_read(c.id) and p_type = 'purchase' and c.tax_territory = 'canary_islands' and b.tax_territory <> 'canary_islands' and b.partner_type in ('vendor', 'creditor');
$$;

-- ---------------------------------------------------------------------
-- 7) Lo que ya existía y ahora sabe de cupos y de tarjetas
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.run_recurring(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare x record; v_inv uuid; i erp.invoices; v_n int := 0; v_done int := 0; v_base numeric := 0; v_tax numeric := 0; v_wh numeric := 0; v_total numeric := 0; v_first text; v_last text;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  perform erp.open_month_of(p_company, make_date(p_year, p_month, 1));
  perform pg_advisory_xact_lock(hashtext('recurring/' || p_company));
  for x in select d.*, b.name from erp.recurring_due(p_company, p_year, p_month) d join erp.recurring_invoices q on q.id = d.recurring_id
             join erp.business_partners b on b.id = q.partner_id order by d.invoice_date, b.name, d.recurring_id loop
    if x.invoice_id is not null then v_done := v_done + 1; continue; end if;
    v_inv := erp.recurring_issue(p_company, x.recurring_id, x.invoice_date);   -- v1.8.0: la misma función que la factura del mes de un cliente
    select * into i from erp.invoices where id = v_inv;
    v_n := v_n + 1; v_base := v_base + i.total_base; v_tax := v_tax + i.total_tax; v_wh := v_wh + i.withholding_amount; v_total := v_total + i.total_amount - i.withholding_amount;
    v_first := coalesce(v_first, i.invoice_no); v_last := i.invoice_no;
  end loop;
  return jsonb_build_object('invoices', v_n, 'already', v_done, 'base', v_base, 'tax', v_tax, 'withholding', v_wh, 'to_collect', v_total, 'first', v_first, 'last', v_last);
end $function$;

CREATE OR REPLACE FUNCTION erp.save_stay(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_in date := nullif(btrim(p->>'check_in'), '')::date;
  v_out date := nullif(btrim(p->>'check_out'), '')::date;
  v_rooms int := coalesce(nullif(btrim(p->>'rooms'), '')::int, 1);
  v_price numeric := round(nullif(btrim(p->>'price'), '')::numeric, 2);
  v_dep numeric := round(coalesce(nullif(btrim(p->>'deposit'), '')::numeric, 0), 2);
  v_dep_date date := nullif(btrim(p->>'deposit_date'), '')::date;
  v_seg text := coalesce(nullif(btrim(p->>'segment'), ''), 'direct');
  v_code text := nullif(btrim(p->>'code'), '');
  v_booked date := nullif(btrim(p->>'booked_on'), '')::date;   -- v1.7.0: el día en que se hizo la reserva
  v_model text := coalesce(nullif(btrim(p->>'collect_model'), ''), 'hotel');   -- v1.8.0: 'virtual_card' = la agencia cobra y paga el neto
  v_comm numeric := round(nullif(btrim(p->>'commission_pct'), '')::numeric, 2); v_public numeric;
  v_tax text := upper(nullif(btrim(p->>'tax_code'), ''));
  v_bundle erp.bundles; v_partner erp.business_partners; v_fy erp.fiscal_years; v_tt text;
  v_entry uuid; v_id uuid; v_no int; v_dep_inv uuid; v_dep_total numeric := v_dep; v_dep_acc uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register stays in this company'; end if;
  if v_in is null or v_out is null then raise exception 'Write the check-in and check-out dates'; end if;
  if v_out <= v_in then raise exception 'Check-out must be after check-in (at least one night)'; end if;
  if v_rooms <= 0 then raise exception 'The stay needs at least one room'; end if;
  if v_price is null or v_price <= 0 then raise exception 'Write the price per room and night (without tax)'; end if;
  if v_model not in ('hotel', 'virtual_card') then raise exception 'Invalid collection model: %', v_model; end if;
  if v_model = 'virtual_card' then
    if v_comm is null or v_comm < 0 or v_comm >= 100 then raise exception 'Write the commission of the agency (from 0 to less than 100 %%)'; end if;
    if v_dep > 0 then raise exception 'With a virtual card there is no deposit: the agency pays at check-out'; end if;
    v_public := v_price; v_price := round(v_price * (1 - v_comm / 100), 2);   -- la estancia guarda el neto: es lo que gana el hotel
  end if;
  if v_seg not in ('tour_operator', 'direct', 'online_agency', 'other') then raise exception 'Invalid segment: %', v_seg; end if;
  select * into v_bundle from erp.bundles where company_id = v_company
    and (code = upper(btrim(p->>'bundle')) or id::text = btrim(p->>'bundle'));
  if v_bundle.id is null then raise exception 'Choose the board of the stay (a bundle)'; end if;
  select * into v_partner from erp.business_partners where id = nullif(p->>'partner_id', '')::uuid and company_id = v_company;
  if v_partner.id is null or v_partner.partner_type not in ('customer', 'both') then raise exception 'Choose the customer of the stay'; end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  v_tax := coalesce(v_tax, case v_tt when 'IGIC' then 'IGIC7' else 'IVA10' end);
  if not exists (select 1 from erp.tax_codes t where t.code = v_tax and t.tax_type = v_tt) then raise exception 'Choose a % rate', v_tt; end if;
  if v_dep < 0 then raise exception 'The deposit cannot be negative'; end if;
  if v_dep >= v_rooms * (v_out - v_in) * v_price then raise exception 'The deposit must be less than the stay'; end if;
  if v_dep_date is not null and v_dep_date > v_in then raise exception 'The deposit is collected before check-in'; end if;
  v_booked := coalesce(v_booked, least(v_dep_date, current_date, v_in));
  if v_booked > v_in then raise exception 'The booking date cannot be after check-in'; end if;
  if v_booked > v_dep_date then raise exception 'The booking date cannot be after the deposit'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || v_company));
  if v_code is null then
    select 'E-' || lpad((count(*) + 1)::text, 4, '0') into v_code from erp.stays where company_id = v_company;
  end if;
  if exists (select 1 from erp.stays where company_id = v_company and code = v_code) then raise exception 'Stay % already exists', v_code; end if;
  if v_dep > 0 and v_dep_date is not null then
    -- 0133 · AF-138: el cobro anticipado devenga el IGIC (como en el ADR 0069): factura de anticipo, 438 + 477, y su cobro
    v_fy := erp.open_year_of(v_company, v_dep_date);
    v_dep_acc := erp.adjust_account(v_company, '438', 'Anticipos de clientes');
    select x.invoice_id, x.entry_no into v_dep_inv, v_no from erp.post_invoice(jsonb_build_object('company_id', v_company, 'invoice_type', 'sale',
      'document_kind', 'invoice', 'is_advance', true, 'partner_id', v_partner.id, 'invoice_date', v_dep_date,
      'description', 'Depósito de la reserva ' || v_code || ' · ' || v_partner.name,
      'lines', jsonb_build_array(jsonb_build_object('account_no',
        (select g.account_no from erp.gl_accounts g where g.id = v_dep_acc),
        'amount', v_dep, 'tax_code', v_tax, 'description', 'Depósito de la reserva (anticipo)')))) x;
    select iv.entry_id, iv.total_amount into v_entry, v_dep_total from erp.invoices iv where iv.id = v_dep_inv;
    perform erp.post_payment(jsonb_build_object('company_id', v_company, 'payment_type', 'collection', 'partner_id', v_partner.id,
      'payment_date', v_dep_date, 'cash_account_no', erp.bank_account_of(v_company, p->>'bank_account_no'),
      'applications', jsonb_build_array(jsonb_build_object('invoice_id', v_dep_inv, 'amount', v_dep_total))));
  end if;
  insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, rooms, price, tax_code, deposit,
                         deposit_date, deposit_entry_id, deposit_invoice_id, note, booked_on, collect_model, public_price, commission_pct)
  values (v_company, v_code, v_seg, v_bundle.id, v_partner.id, v_in, v_out, v_rooms, v_price, v_tax, v_dep, v_dep_date, v_entry, v_dep_inv,
          nullif(btrim(p->>'note'), ''), v_booked, v_model, v_public, case when v_model = 'virtual_card' then v_comm end)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code, 'nights', v_rooms * (v_out - v_in), 'amount', v_rooms * (v_out - v_in) * v_price,
    'deposit', v_dep, 'deposit_collected', case when v_dep_inv is null then 0 else v_dep_total end, 'entry_no', v_no);
end $function$;

CREATE OR REPLACE FUNCTION erp.stay_checkout(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_ids uuid[]; v_company uuid; v_partner uuid; v_tax text; v_date date; v_collect boolean := coalesce((p->>'collect')::boolean, true);
  s record; a record; b record; x jsonb; v_lines jsonb := '[]'::jsonb; v_inv uuid; v_inv_no text; v_total numeric; v_dep numeric;
  v_entry uuid; v_pay uuid; v_fy erp.fiscal_years; v_partner_acc uuid; v_dep_acc uuid; v_desc text;
  v_codes text; v_old numeric;
begin
  v_ids := case when jsonb_typeof(p->'stay_ids') = 'array' then (select array_agg(value::uuid) from jsonb_array_elements_text(p->'stay_ids'))
                else array[nullif(p->>'stay_id', '')::uuid] end;
  if v_ids is null or array_length(v_ids, 1) is null or v_ids[1] is null then raise exception 'Choose the stay to invoice'; end if;
  select min(company_id::text)::uuid into v_company from erp.stays where id = any (v_ids);
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to invoice stays in this company'; end if;
  if (select count(distinct company_id) from erp.stays where id = any (v_ids)) > 1
     or (select count(distinct partner_id) from erp.stays where id = any (v_ids)) > 1
     or (select count(distinct tax_code) from erp.stays where id = any (v_ids)) > 1 then
    raise exception 'One invoice: the stays must be of the same customer and tax rate';
  end if;
  if (select count(*) from erp.stays where id = any (v_ids)) <> array_length(v_ids, 1) then raise exception 'Unknown stay'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || v_company));
  for s in select * from erp.stays where id = any (v_ids) loop
    if s.status = 'invoiced' then raise exception 'Stay % is already invoiced', s.code; end if;
    if s.status = 'no_show' then raise exception 'Stay % was a no-show: there is nothing to invoice', s.code; end if;
    if s.status = 'cancelled' then raise exception 'Stay % is cancelled', s.code; end if;
    if s.collect_model = 'virtual_card' and v_collect then raise exception 'Stay % is paid with a virtual card: charge the card instead', s.code; end if;   -- v1.8.0
  end loop;
  select partner_id, tax_code, max(check_out), string_agg(code, ', ' order by code) into v_partner, v_tax, v_date, v_codes
  from erp.stays where id = any (v_ids) group by partner_id, tax_code;
  v_date := coalesce(nullif(btrim(p->>'date'), '')::date, v_date);
  if exists (select 1 from erp.stays where id = any (v_ids) and v_date < check_out - 1) then
    raise exception 'The check-out invoice goes from the last night on: % has nights after %', v_codes, to_char(v_date, 'DD/MM/YYYY');
  end if;
  v_fy := erp.open_year_of(v_company, v_date);

  -- 1. Se revierte lo devengado en meses anteriores (la factura lleva la estancia entera)
  for a in select ac.* from erp.stay_accruals ac where ac.stay_id = any (v_ids) and ac.reversal_entry_id is null order by ac.year, ac.month loop
    perform erp.adjust_reverse(a.entry_id, v_date, 'Salida facturada: se revierte el devengo');
    update erp.stay_accruals set reversal_entry_id = (select reversed_by from erp.journal_entries where id = a.entry_id) where id = a.id;
  end loop;

  -- 2. Las líneas: una por parte de cada paquete, sobre el total de ese paquete (un solo redondeo)
  for b in select st.bundle_id, sum(st.rooms * (st.check_out - st.check_in)) as nights, sum(st.rooms * (st.check_out - st.check_in) * st.price) as amount
           from erp.stays st where st.id = any (v_ids) group by st.bundle_id order by 1 loop
    for x in select * from jsonb_array_elements(erp.bundle_split(b.bundle_id, b.amount)) loop
      if (x->>'amount')::numeric <> 0 then
        v_lines := v_lines || jsonb_build_object('account_no', x->>'account_no', 'amount', (x->>'amount')::numeric, 'tax_code', v_tax,
          'description', (x->>'name') || ' · ' || b.nights || ' noches');
      end if;
    end loop;
  end loop;
  -- 0133 · AF-138: los depósitos se descuentan en la factura, con su IGIC ya declarado al cobrarlos: el que tiene su factura de
  -- anticipo la señala; el de la apertura (cobrado el año anterior) va directo contra la 438
  v_dep_acc := erp.adjust_account(v_company, '438', 'Anticipos de clientes');
  for s in select * from erp.stays st where st.id = any (v_ids) and st.deposit > 0 and (st.deposit_invoice_id is not null or st.deposit_entry_id is null) order by st.code loop
    v_lines := v_lines || (jsonb_build_object('account_no', (select g.account_no from erp.gl_accounts g where g.id = v_dep_acc), 'amount', s.deposit,
      'tax_code', v_tax, 'description', 'Depósito de la reserva ' || s.code || ', ya facturado')
      || case when s.deposit_invoice_id is null then '{}'::jsonb else jsonb_build_object('advance_invoice_id', s.deposit_invoice_id) end);
  end loop;
  v_desc := 'Estancia ' || v_codes;
  perform set_config('erp.stay_engine', 'on', true);
  select invoice_id, invoice_no into v_inv, v_inv_no from erp.post_invoice(jsonb_build_object('company_id', v_company, 'invoice_type', 'sale',
    'document_kind', 'invoice', 'partner_id', v_partner, 'invoice_date', v_date, 'description', v_desc, 'lines', v_lines));
  perform set_config('erp.stay_engine', 'off', true);
  select total_amount into v_total from erp.invoices where id = v_inv;

  -- 3. Los depósitos registrados antes de la v0.94.0 (sin factura de anticipo) se aplican como cobro: 438 D / 430 H
  select coalesce(sum(deposit), 0), coalesce(sum(deposit) filter (where deposit_invoice_id is null and deposit_entry_id is not null), 0)
    into v_dep, v_old from erp.stays where id = any (v_ids);
  if v_old > v_total then raise exception 'The deposits (%) are more than the invoice (%)', v_old, v_total; end if;
  if v_old > 0 then
    select gl_account_id into v_partner_acc from erp.business_partners where id = v_partner;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_company, v_fy.id, v_date, 'Depósito aplicado en la factura ' || v_inv_no, v_inv_no) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
      (v_entry, v_company, 1, v_dep_acc, v_old, 0, v_partner, 'Depósito de la reserva'),
      (v_entry, v_company, 2, v_partner_acc, 0, v_old, v_partner, 'Se descuenta de la factura ' || v_inv_no);
    perform erp.post_entry(v_entry);
    insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
    values (v_company, 'collection', v_partner, v_date, v_dep_acc, v_old, 'Depósito aplicado (438)', v_entry) returning id into v_pay;
    insert into erp.payment_applications (payment_id, invoice_id, company_id, amount) values (v_pay, v_inv, v_company, v_old);
  end if;

  -- 4. Lo que falta se cobra al salir (el turoperador paga a su plazo)
  if v_collect and v_total - v_old > 0 then
    perform erp.post_payment(jsonb_build_object('company_id', v_company, 'payment_type', 'collection', 'partner_id', v_partner,
      'payment_date', v_date, 'cash_account_no', erp.bank_account_of(v_company, p->>'bank_account_no'),
      'applications', jsonb_build_array(jsonb_build_object('invoice_id', v_inv, 'amount', v_total - v_old))));
  end if;
  update erp.stays set status = 'invoiced', invoice_id = v_inv, applied_payment_id = v_pay where id = any (v_ids);
  return jsonb_build_object('invoice_id', v_inv, 'invoice_no', v_inv_no, 'total', v_total, 'deposit', v_dep,
    'collected', case when v_collect then v_total - v_old else 0 end, 'lines', v_lines);
end $function$;

CREATE OR REPLACE FUNCTION erp.stay_nights(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date; v_facts erp.business_facts;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select * into v_facts from erp.business_facts where company_id = p_company and year = p_year and month = p_month;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_to - v_from + 1, 'rooms', v_facts.rooms,
    'available', coalesce(v_facts.available_nights, v_facts.rooms * (v_to - v_from + 1)),
    'stays', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'segment', s.segment, 'bundle', b.code,
                 'bundle_name', b.name, 'bundle_name_en', b.name_en, 'partner', bp.name, 'check_in', s.check_in, 'check_out', s.check_out,
                 'rooms', s.rooms, 'price', s.price, 'nights', s.rooms * (s.check_out - s.check_in),
                 'nights_month', s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to),
                 'amount', s.rooms * (s.check_out - s.check_in) * s.price, 'deposit', s.deposit, 'status', s.status,
                 'booked_on', s.booked_on, 'cancelled_on', s.cancelled_on, 'cancellation', s.cancellation,   -- v1.7.0
                 'collect_model', s.collect_model, 'public_price', s.public_price, 'commission_pct', s.commission_pct,   -- v1.8.0
                 'invoice_no', i.invoice_no, 'invoice_date', i.invoice_date,
                 'accrued', (select a.amount from erp.stay_accruals a where a.stay_id = s.id and a.year = p_year and a.month = p_month),
                 'accrual_reversed', (select a.reversal_entry_id is not null from erp.stay_accruals a where a.stay_id = s.id and a.year = p_year and a.month = p_month))
                 order by s.check_in, s.code)
               from erp.stays s join erp.bundles b on b.id = s.bundle_id join erp.business_partners bp on bp.id = s.partner_id
               left join erp.invoices i on i.id = s.invoice_id
               where s.company_id = p_company and s.check_in <= v_to and (s.check_out > v_from
                 or (s.invoice_id is not null and i.invoice_date between v_from and v_to))), '[]'::jsonb),
    'by_segment', coalesce((select jsonb_agg(jsonb_build_object('segment', x.segment, 'nights', x.nights, 'amount', x.amount) order by x.segment)
               from (select s.segment, sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)) as nights,
                            sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to) * s.price) as amount
                     from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled')
                       and erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to) > 0 group by s.segment) x), '[]'::jsonb),
    'occupied', (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0) from erp.stays s
                 where s.company_id = p_company and s.status not in ('no_show', 'cancelled')),
    'no_shows', (select jsonb_build_object('count', count(*), 'retained', coalesce(sum(s.deposit), 0)) from erp.stays s
                 where s.company_id = p_company and s.status = 'no_show' and s.check_in between v_from and v_to),
    'cancelled', (select jsonb_build_object('count', count(*), 'nights', coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0),   -- v1.7.0
                   'retained', coalesce(sum(s.deposit) filter (where s.cancellation = 'retained'), 0), 'refunded', coalesce(sum(s.deposit) filter (where s.cancellation = 'refunded'), 0)) from erp.stays s
                 where s.company_id = p_company and s.status = 'cancelled' and s.check_in <= v_to and s.check_out > v_from),
    -- v1.7.0: las reservas que aún no han llegado, sea cual sea el mes: desde aquí se anulan
    'upcoming', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'segment', s.segment, 'partner', bp.name, 'check_in', s.check_in, 'check_out', s.check_out, 'rooms', s.rooms,
                   'nights', s.rooms * (s.check_out - s.check_in), 'amount', s.rooms * (s.check_out - s.check_in) * s.price, 'deposit', s.deposit, 'booked_on', s.booked_on, 'collect_model', s.collect_model) order by s.check_in, s.code)
                 from erp.stays s join erp.business_partners bp on bp.id = s.partner_id where s.company_id = p_company and s.status = 'reserved'), '[]'::jsonb),
    'deposits_balance', (select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                 join erp.gl_accounts g on g.id = l.gl_account_id
                 where j.company_id = p_company and j.status = 'posted' and j.posting_date <= v_to and j.entry_type in ('normal', 'opening')
                   and g.account_no like '438%' and j.fiscal_year_id = (select id from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date)),
    'accrued_balance', (select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                 join erp.gl_accounts g on g.id = l.gl_account_id
                 where j.company_id = p_company and j.status = 'posted' and j.posting_date <= v_to and j.entry_type in ('normal', 'opening')
                   and g.account_no like '4309%' and j.fiscal_year_id = (select id from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date)),
    'month_end_done', exists (select 1 from erp.stay_accruals a where a.company_id = p_company and a.year = p_year and a.month = p_month));
end $function$;

CREATE OR REPLACE FUNCTION erp.on_the_books(p_company uuid, p_cut date, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date := date_trunc('month', p_month)::date; t date; v_days int; v_av numeric; v_plan numeric; v_seg jsonb; v_tot jsonb; v_days_j jsonb; v_open boolean; v_fc numeric; v_al jsonb; v_held numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_cut is null or p_month is null then raise exception 'Choose the cut-off date and the month'; end if;
  if p_cut > f then raise exception 'The cut-off date goes before the first arrivals of the month (%)', to_char(f, 'DD/MM/YYYY'); end if;
  t := (f + interval '1 month')::date - 1; v_days := f - p_cut;
  select coalesce(b.available_nights, b.rooms * (t - f + 1)) into v_av from erp.business_facts b where b.company_id = p_company and b.year = extract(year from f) and b.month = extract(month from f);
  -- sin la ficha de ese mes, las habitaciones de la última que haya
  if v_av is null then select b.rooms * (t - f + 1) into v_av from erp.business_facts b where b.company_id = p_company and b.rooms > 0 order by b.year desc, b.month desc limit 1; end if;
  v_plan := erp.plan_nights(p_company, extract(year from f)::int, extract(month from f)::int);
  with s as (
    select y.segment, y.check_in, y.price, y.rooms * erp.stay_nights_in(y.check_in, y.check_out, f, t) as n, y.status, y.booked_on, y.cancelled_on, y.bundle_id,
           coalesce(y.booked_on, y.check_in) < p_cut and (y.cancelled_on is null or y.cancelled_on >= p_cut) as firm,
           coalesce(y.booked_on, y.check_in) between p_cut - 7 and p_cut - 1 and (y.cancelled_on is null or y.cancelled_on >= p_cut) as pace
    from erp.stays y where y.company_id = p_company and y.status <> 'no_show' and y.check_in <= t and y.check_out > f),
  sh as (select b.id, coalesce(sum(y.standalone_price) filter (where q.role = 'rooms') / nullif(sum(y.standalone_price), 0), 1) as share
         from erp.bundles b join erp.bundle_parts y on y.bundle_id = b.id left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = y.account_id
         left join erp.departments q on q.id = ad.department_id where b.company_id = p_company group by b.id),
  g as (select s.segment, coalesce(sum(s.n) filter (where s.status <> 'cancelled'), 0) as final, coalesce(sum(s.n) filter (where s.firm), 0) as firm, coalesce(sum(s.n) filter (where s.pace), 0) as pace,
               coalesce(sum(s.n * s.price * coalesce(sh.share, 1)) filter (where s.firm), 0) as rooms_revenue, coalesce(sum(s.n * s.price) filter (where s.firm), 0) as revenue
        from s left join sh on sh.id = s.bundle_id group by s.segment),
  x as (select g.*, c.pct, c.days_before, erp.booking_forecast(g.firm, c.pct) as forecast from g left join lateral erp.booking_curve_at(p_company, g.segment, v_days) c on true),
  d as (select s.check_in, s.segment, sum(s.n) as n, sum(s.n) filter (where s.pace) as pace from s where s.firm and s.n > 0 group by 1, 2),
  a as (select greatest(d.check_in, f) as day, sum(d.n) as n, coalesce(sum(d.pace), 0) as pace, jsonb_object_agg(d.segment, d.n) as segs from d group by 1)
  select (select jsonb_agg(jsonb_build_object('segment', x.segment, 'final', x.final, 'firm', x.firm, 'pace', x.pace, 'pct', x.pct, 'curve_days', x.days_before, 'forecast', x.forecast,
            'share', round(100 * x.firm / nullif(x.final, 0), 2)) order by array_position(array['tour_operator', 'direct', 'online_agency', 'other'], x.segment)) from x),
         (select jsonb_build_object('final', coalesce(sum(x.final), 0), 'firm', coalesce(sum(x.firm), 0), 'pace', coalesce(sum(x.pace), 0), 'forecast', coalesce(sum(x.forecast), 0),
            'rooms_revenue', round(coalesce(sum(x.rooms_revenue), 0), 2), 'revenue', round(coalesce(sum(x.revenue), 0), 2), 'adr', round(sum(x.rooms_revenue) / nullif(sum(x.firm), 0), 2)) from x),
         (select jsonb_agg(jsonb_build_object('day', a.day, 'nights', a.n, 'pace', a.pace, 'segments', a.segs) order by a.day) from a),
         (select coalesce(bool_or(s.status in ('reserved', 'in_house')), true) from s)
    into v_seg, v_tot, v_days_j, v_open;
  v_fc := (v_tot->>'forecast')::numeric;
  -- v1.8.0 · el cupo de los turoperadores: lo que se les guarda no está libre; lo liberado, sí (ADR 0119)
  select jsonb_build_object('allotted', sum(x.rooms), 'sold', sum(x.sold), 'released', sum(x.released), 'held', sum(x.held)), coalesce(sum(x.held), 0) into v_al, v_held from erp.allotment_days(p_company, p_cut, f) x;
  return jsonb_build_object('cut', p_cut, 'month', f, 'month_end', t, 'days_before', v_days, 'available', v_av, 'segments', coalesce(v_seg, '[]'), 'arrivals', coalesce(v_days_j, '[]'), 'open', v_open,
    'allotment', case when (v_al->>'allotted')::numeric > 0 then v_al end, 'free', v_av - (v_tot->>'firm')::numeric - v_held,
    'total', v_tot || jsonb_build_object('firm_pct', round(100 * (v_tot->>'firm')::numeric / nullif(v_av, 0), 2), 'pace_pct', round(100 * (v_tot->>'pace')::numeric / nullif(v_av, 0), 2),
      'forecast_pct', round(100 * v_fc / nullif(v_av, 0), 2), 'final_pct', round(100 * (v_tot->>'final')::numeric / nullif(v_av, 0), 2)),
    'plan', v_plan, 'ratio', round(100 * v_fc / nullif(v_plan, 0), 2), 'light', erp.flash_light('up', round(100 * v_fc / nullif(v_plan, 0), 2)),
    'no_curve', (select coalesce(jsonb_agg(y->>'segment'), '[]') from jsonb_array_elements(coalesce(v_seg, '[]')) y where y->>'pct' is null));
end $function$;

CREATE OR REPLACE FUNCTION erp.hotel_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_days int; v_facts erp.business_facts; v_av numeric; v_occ numeric; d jsonb; t jsonb;
  v_rooms_rev numeric := 0; v_fb_rev numeric := 0; v_fb_cost numeric := 0; v_staff numeric := 0; v_comm numeric := 0;
  v_rev numeric; v_gop numeric; v_rooms_cost numeric; v_undist numeric; v_ru numeric; v_rs numeric; v_rr numeric; v_ds numeric; v_dr numeric; v_norm numeric;   -- v1.6.0
  v_as numeric; v_an numeric; v_lead numeric; v_cn numeric; v_cut date; o jsonb;   -- v1.7.0
  v_tos uuid[]; w jsonb; ag record; v_al jsonb; v_pn numeric; v_ota numeric;   -- v1.8.0
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1;
  select * into v_facts from erp.business_facts where company_id = p_company and year = p_year and month = p_month;
  v_av := coalesce(v_facts.available_nights, v_facts.rooms * v_days);
  v_occ := coalesce(v_facts.occupied_nights, (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0)
             from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled')));
  d := erp.departmental_pl(p_company, p_year, p_month); t := d->'totals';
  v_rev := (t->>'operating_revenue')::numeric; v_gop := (t->>'gop')::numeric;
  select coalesce(sum((x->>'revenue')::numeric) filter (where x->>'role' = 'rooms'), 0),
         coalesce(sum((x->>'revenue')::numeric) filter (where x->>'role' = 'food_beverage'), 0)
    into v_rooms_rev, v_fb_rev from jsonb_array_elements(d->'departments') x;
  -- coste de lo vendido en alimentos y bebidas: compras y variación de existencias (60 y 61) del departamento
  select coalesce(sum((l->>'cost')::numeric), 0) into v_fb_cost from jsonb_array_elements(d->'departments') x,
    jsonb_array_elements(x->'lines') l where x->>'role' = 'food_beverage' and l->>'account_no' ~ '^6[01]';
  -- personal: sueldos, indemnizaciones y Seguridad Social de la empresa (640 a 644; las comidas de personal, 649, no)
  select coalesce(sum((l->>'cost')::numeric), 0) into v_staff from jsonb_array_elements(d->'departments') x,
    jsonb_array_elements(x->'lines') l where l->>'account_no' ~ '^64[0-4]';
  select coalesce(sum((l->>'cost')::numeric), 0) into v_comm from jsonb_array_elements(d->'departments') x,
    jsonb_array_elements(x->'lines') l where x->>'role' = 'rooms' and l->>'account_no' ~ '^623';
  -- v1.6.0 · los costes de Habitaciones y los no distribuidos; el escandallo de los paquetes con comida; la norma de pisos (ADR 0117)
  select coalesce(sum((x->>'costs')::numeric) filter (where x->>'role' = 'rooms'), 0) into v_rooms_cost from jsonb_array_elements(d->'departments') x;
  v_undist := -(t->>'undistributed')::numeric;
  select sum((q.v->>'units')::numeric), sum((q.v->>'standard')::numeric), sum((q.v->>'real')::numeric), sum((q.v->>'drink_standard')::numeric), sum((q.v->>'drink_real')::numeric) into v_ru, v_rs, v_rr, v_ds, v_dr
  from (select erp.recipe_variance(p_company, v_from, r.id) as v from erp.recipes r where r.company_id = p_company and r.bundle_id is not null and r.service_unit = 'person_day') q where (q.v->>'units')::numeric > 0;
  select n.units_per_hour into v_norm from erp.productivity_norms n where n.company_id = p_company and n.product_id is null and lower(n.post) in ('pisos', 'housekeeping') order by n.post desc limit 1;
  -- v1.7.0 · las reservas: estancia media y antelación (de lo que llega en el mes), anulaciones y lo que se veía el día 15 del mes anterior (ADR 0118)
  select sum(s.rooms), sum(s.rooms * (s.check_out - s.check_in)), sum(s.rooms * (s.check_in - s.booked_on)) into v_as, v_an, v_lead
  from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled') and s.check_in between v_from and v_to;
  select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0) into v_cn from erp.stays s where s.company_id = p_company and s.status = 'cancelled';
  v_cut := (v_from - interval '1 month')::date + 14; o := erp.on_the_books(p_company, v_cut, v_from);
  if (o->'total'->>'firm')::numeric = 0 then o := null; end if;
  -- v1.8.0 · los turoperadores (cupo, periodo medio de cobro y saldo vencido) y el peso del prepago en la agencia online (ADR 0119)
  select array_agg(distinct q.id) into v_tos from (select s.partner_id as id from erp.stays s where s.company_id = p_company and s.segment = 'tour_operator' union select c.partner_id from erp.allotment_contracts c where c.company_id = p_company) q;
  if v_tos is not null then
    w := erp.partners_collection(p_company, v_tos, v_to);
    select coalesce(sum(g.total - g.not_due), 0) as overdue, coalesce(sum(g.not_due), 0) as not_due, coalesce(sum(g.d1_30), 0) as d1, coalesce(sum(g.d31_60), 0) as d2, coalesce(sum(g.d61_90), 0) as d3, coalesce(sum(g.d90_plus), 0) as d4 into ag
    from erp.aging(p_company, 'sale', v_to) g where g.partner_id = any (v_tos);
  end if;
  select jsonb_build_object('allotted', sum(x.rooms), 'sold', sum(x.sold), 'released', sum(x.released)) into v_al from erp.allotment_days(p_company, v_to, v_from) x;
  select sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)) filter (where s.collect_model = 'virtual_card'), sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)) into v_pn, v_ota
  from erp.stays s where s.company_id = p_company and s.segment = 'online_agency' and s.status not in ('no_show', 'cancelled') and s.check_in <= v_to and s.check_out > v_from;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_days, 'template', 'hotel', 'counted', true,
    'facts', jsonb_build_object('rooms', v_facts.rooms, 'available', v_av, 'occupied', v_occ, 'revenue', v_rev, 'gop', v_gop,
                                'rooms_revenue', v_rooms_rev, 'fb_revenue', v_fb_rev, 'housekeeping_hours', v_facts.housekeeping_hours),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'occupancy', 'unit', 'pct', 'value', case when v_av > 0 then round(v_occ / v_av * 100, 2) end,
        'parts', jsonb_build_object('occupied', v_occ, 'available', v_av)),
      jsonb_build_object('code', 'adr', 'unit', 'eur', 'value', case when v_occ > 0 then round(v_rooms_rev / v_occ, 2) end,
        'parts', jsonb_build_object('rooms_revenue', v_rooms_rev, 'occupied', v_occ)),
      jsonb_build_object('code', 'revpar', 'unit', 'eur', 'value', case when v_av > 0 then round(v_rooms_rev / v_av, 2) end,
        'parts', jsonb_build_object('rooms_revenue', v_rooms_rev, 'available', v_av)),
      jsonb_build_object('code', 'goppar', 'unit', 'eur', 'value', case when v_av > 0 then round(v_gop / v_av, 2) end,
        'parts', jsonb_build_object('gop', v_gop, 'available', v_av)),
      jsonb_build_object('code', 'gop_margin', 'unit', 'pct', 'value', case when v_rev > 0 then round(v_gop / v_rev * 100, 2) end,
        'parts', jsonb_build_object('gop', v_gop, 'revenue', v_rev)),
      jsonb_build_object('code', 'fb_cost', 'unit', 'pct', 'value', case when v_fb_rev > 0 then round(v_fb_cost / v_fb_rev * 100, 2) end,
        'parts', jsonb_build_object('fb_cost', v_fb_cost, 'fb_revenue', v_fb_rev)),
      jsonb_build_object('code', 'staff_cost', 'unit', 'pct', 'value', case when v_rev > 0 then round(v_staff / v_rev * 100, 2) end,
        'parts', jsonb_build_object('staff', v_staff, 'revenue', v_rev)),
      jsonb_build_object('code', 'commissions', 'unit', 'pct', 'value', case when v_rooms_rev > 0 then round(v_comm / v_rooms_rev * 100, 2) end,
        'parts', jsonb_build_object('commissions', v_comm, 'rooms_revenue', v_rooms_rev)),
      jsonb_build_object('code', 'trevpar', 'unit', 'eur', 'value', case when v_av > 0 then round(v_rev / v_av, 2) end,
        'parts', jsonb_build_object('revenue', v_rev, 'available', v_av)),
      jsonb_build_object('code', 'cpor', 'unit', 'eur', 'value', case when v_occ > 0 then round(v_rooms_cost / v_occ, 2) end,
        'parts', jsonb_build_object('rooms_cost', v_rooms_cost, 'occupied', v_occ, 'commissions', v_comm)),
      jsonb_build_object('code', 'full_room_cost', 'unit', 'eur', 'value', case when v_occ > 0 then round((v_rooms_cost + v_undist) / v_occ, 2) end,
        'parts', jsonb_build_object('cpor', case when v_occ > 0 then round(v_rooms_cost / v_occ, 2) end, 'undistributed_room', case when v_occ > 0 then round(v_undist / v_occ, 2) end, 'undistributed', v_undist, 'occupied', v_occ)),
      jsonb_build_object('code', 'guest_cost', 'unit', 'eur', 'value', round(v_rr / v_ru, 2),
        'parts', jsonb_build_object('standard', round(v_rs / v_ru, 2), 'real', v_rr, 'units', v_ru)),
      jsonb_build_object('code', 'drink_cost', 'unit', 'eur', 'value', round(v_dr / v_ru, 2),
        'parts', jsonb_build_object('standard', round(v_ds / v_ru, 2), 'drink', v_dr, 'food', v_rr - v_dr, 'units', v_ru)),
      jsonb_build_object('code', 'rooms_hour', 'unit', 'count', 'value', round(v_occ / v_facts.housekeeping_hours, 2),
        'parts', jsonb_build_object('occupied', v_occ, 'hours', v_facts.housekeeping_hours, 'norm', v_norm, 'norm_hours', round(v_occ / v_norm, 2))),
      jsonb_build_object('code', 'avg_stay', 'unit', 'count', 'value', round(v_an / v_as, 2), 'parts', jsonb_build_object('nights', v_an, 'stays', v_as)),
      jsonb_build_object('code', 'lead_time', 'unit', 'days', 'value', round(v_lead / v_as, 1), 'parts', jsonb_build_object('stays', v_as, 'lead_days', v_lead)),
      jsonb_build_object('code', 'cancel_rate', 'unit', 'pct', 'value', round(100 * v_cn / nullif(v_occ + v_cn, 0), 2), 'parts', jsonb_build_object('cancelled', v_cn, 'occupied', v_occ)),
      jsonb_build_object('code', 'books_occupancy', 'unit', 'pct', 'value', o->'total'->'firm_pct', 'parts', jsonb_build_object('cut', v_cut, 'firm', o->'total'->'firm', 'available', v_av)),
      jsonb_build_object('code', 'forecast_occupancy', 'unit', 'pct', 'value', o->'total'->'forecast_pct', 'parts', jsonb_build_object('cut', v_cut, 'forecast', o->'total'->'forecast', 'available', v_av)))
    || case when v_al->>'allotted' is null then '[]'::jsonb else jsonb_build_array(
      jsonb_build_object('code', 'allotment_use', 'unit', 'pct', 'value', round(100 * (v_al->>'sold')::numeric / nullif((v_al->>'allotted')::numeric, 0), 2), 'parts', jsonb_build_object('sold', v_al->'sold', 'allotted', v_al->'allotted')),
      jsonb_build_object('code', 'released_nights', 'unit', 'count', 'value', v_al->'released', 'parts', jsonb_build_object('allotted', v_al->'allotted', 'sold', v_al->'sold'))) end
    || case when v_tos is null then '[]'::jsonb else jsonb_build_array(
      jsonb_build_object('code', 'operator_dso', 'unit', 'days', 'value', w->'dso', 'parts', jsonb_build_object('pending', w->'pending', 'invoiced', w->'invoiced', 'period_days', w->'days')),
      jsonb_build_object('code', 'operator_overdue', 'unit', 'eur', 'value', ag.overdue, 'parts', jsonb_build_object('d1_30', ag.d1, 'd31_60', ag.d2, 'd61_90', ag.d3, 'd90_plus', ag.d4, 'not_due', ag.not_due))) end
    || case when coalesce(v_ota, 0) = 0 then '[]'::jsonb else jsonb_build_array(
      jsonb_build_object('code', 'prepaid_share', 'unit', 'pct', 'value', round(100 * coalesce(v_pn, 0) / v_ota, 2), 'parts', jsonb_build_object('prepaid', coalesce(v_pn, 0), 'at_hotel', v_ota - coalesce(v_pn, 0), 'agency_nights', v_ota))) end);
end $function$;

-- ---------------------------------------------------------------------
-- 8) El caso Hotel Cardón Azul
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.hotel_case_cardon(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare c text; v uuid; v_entry uuid; dir_p uuid; x record;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  -- La nómina va como asiento resumen y la amortización como asiento del mes: modo guiado
  update erp.companies set control_mode = 'guided' where id = e;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57000001:Caja', '57200001:Banco', '21100001:Construcciones (edificio del hotel)',
    '21500001:Instalaciones y mobiliario del hotel', '28110001:Amortización acumulada de construcciones',
    '28150001:Amortización acumulada de instalaciones y mobiliario', '17000001:Préstamo a largo plazo',
    '10000001:Capital social', '11300001:Reservas voluntarias', '70500001:Prestación de servicios · alojamiento',
    '70500002:Prestación de servicios · restauración', '62300001:Comisiones de agencias online',
    '62900001:Lavandería', '60200001:Amenities de habitaciones', '62900002:Menaje y lencería de restauración',
    '62900003:Asesoría y gastos de oficina', '62700001:Invitaciones a clientes', '62700002:Publicidad',
    '62200001:Materiales de mantenimiento', '62800001:Energía', '62500001:Primas de seguros', '63100001:Tributos locales',
    '64000001:Sueldos · Habitaciones', '64000002:Sueldos · Alimentos y bebidas', '64000003:Sueldos · Administración',
    '64000004:Sueldos · Comercial', '64000005:Sueldos · Mantenimiento',
    '64200001:Seguridad Social · Habitaciones', '64200002:Seguridad Social · Alimentos y bebidas',
    '64200003:Seguridad Social · Administración', '64200004:Seguridad Social · Comercial', '64200005:Seguridad Social · Mantenimiento',
    '64900001:Comidas de personal · Habitaciones', '64900002:Comidas de personal · Alimentos y bebidas',
    '64900003:Comidas de personal · Administración', '64900004:Comidas de personal · Comercial',
    '64900005:Comidas de personal · Mantenimiento', '46500001:Remuneraciones pendientes de pago',
    '47600001:Organismos de la Seguridad Social, acreedores', '68100001:Amortización del inmovilizado material',
    '66230001:Intereses de deudas con entidades de crédito'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;

  -- 2. Departamentos (y cada subcuenta al suyo), paquetes y la cocina como familia de mercancía
  perform erp.setup_hotel_departments(e);
  perform erp.adjust_account(e, '759', 'Ingresos por servicios diversos (no-show)');
  perform erp.adjust_account(e, '438', 'Anticipos de clientes');
  perform erp.save_goods_family(jsonb_build_object('company_id', e, 'code', 'COC', 'name', 'Cocina y bar', 'name_en', 'Kitchen and bar',
    'target_margin', 70, 'tax_code', 'IGIC7', 'payment_days', 30, 'sort', 10, 'stock_account_no', '30000001',
    'purchase_account_no', '60000001', 'sales_account_no', '70500002', 'variation_account_no', '61000001'));
  for x in select * from (values ('70500001', 'HAB'), ('62300001', 'HAB'), ('62900001', 'HAB'), ('60200001', 'HAB'),
      ('64000001', 'HAB'), ('64200001', 'HAB'), ('64900001', 'HAB'),
      ('70500002', 'AYB'), ('60000001', 'AYB'), ('61000001', 'AYB'), ('62900002', 'AYB'), ('64000002', 'AYB'), ('64200002', 'AYB'), ('64900002', 'AYB'),
      ('62900003', 'ADM'), ('64000003', 'ADM'), ('64200003', 'ADM'), ('64900003', 'ADM'),
      ('62700001', 'COM'), ('62700002', 'COM'), ('64000004', 'COM'), ('64200004', 'COM'), ('64900004', 'COM'),
      ('62200001', 'MAN'), ('64000005', 'MAN'), ('64200005', 'MAN'), ('64900005', 'MAN'),
      ('62800001', 'ENE'),
      ('68100001', 'BAJ'), ('62500001', 'BAJ'), ('63100001', 'BAJ'), ('66230001', 'BAJ'), ('75900001', 'BAJ')) t(acc, dept) loop
    perform erp.assign_account_department(jsonb_build_object('company_id', e, 'account_no', x.acc, 'department', x.dept));
  end loop;
  perform erp.save_bundle(jsonb_build_object('company_id', e, 'code', 'TI', 'name', 'Todo incluido', 'name_en', 'All inclusive',
    'parts', '[{"name": "Alojamiento", "name_en": "Room", "account_no": "70500001", "price": 130},
               {"name": "Comida y bebida (2 × 50)", "name_en": "Food and drink (2 × 50)", "account_no": "70500002", "price": 100}]'::jsonb));
  perform erp.save_bundle(jsonb_build_object('company_id', e, 'code', 'AD', 'name', 'Alojamiento y desayuno', 'name_en', 'Bed and breakfast',
    'parts', '[{"name": "Alojamiento", "name_en": "Room", "account_no": "70500001", "price": 130},
               {"name": "Desayuno (2 × 15)", "name_en": "Breakfast (2 × 15)", "account_no": "70500002", "price": 30}]'::jsonb));
  perform erp.save_bundle(jsonb_build_object('company_id', e, 'code', 'SA', 'name', 'Solo alojamiento', 'name_en', 'Room only',
    'parts', '[{"name": "Alojamiento", "name_en": "Room", "account_no": "70500001", "price": 130}]'::jsonb));
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'template', 'hotel', 'rooms', 100));

  -- Los terceros (todos ficticios)
  select partner_id into v from erp.create_partner(e, 'customer', 'Turoperador Ficticio Europa Sur SL', 'B38221008');
  update erp.business_partners set payment_days = 60 where id = v;
  select partner_id into dir_p from erp.create_partner(e, 'customer', 'Clientes directos (ficticios)');
  perform erp.create_partner(e, 'customer', 'Clientes de la agencia online (ficticios)');
  perform erp.create_partner(e, 'creditor', 'Agencia Online Ficticia de Reservas SL', 'B38221016', 'mainland');   -- v1.8.0: es de fuera de Canarias, así que su comisión va con inversión del sujeto pasivo
  select partner_id into v from erp.create_partner(e, 'vendor', 'Alimentación Ficticia del Sur SL', 'B38221024');
  update erp.business_partners set payment_days = 30 where id = v;
  perform erp.create_partner(e, 'creditor', 'Servicios Hoteleros Ficticios SL', 'B38221032');
  perform erp.create_partner(e, 'creditor', 'Energía Ficticia del Sur SL', 'B38221040');
  perform erp.create_partner(e, 'creditor', 'Seguros Ficticios Canarios SA', 'A38221057');

  -- 1. El balance de apertura (01-01-2026): los depósitos de enero ya cobrados están en la 438
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  select v_entry, e, x2.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x2.acc), x2.d, x2.c,
         case when x2.acc = '43800001' then dir_p end
  from (values (1, '21100001', 4000000::numeric, 0::numeric), (2, '21500001', 1800000, 0), (3, '28110001', 0, 600000),
               (4, '28150001', 0, 720000), (5, '30000001', 8000, 0), (6, '57200001', 300000, 0), (7, '43800001', 0, 20000),
               (8, '17000001', 0, 1600000), (9, '10000001', 0, 1500000), (10, '11300001', 0, 1668000)) x2(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  perform erp.retail_case_mark(e, 1, 0);

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.hotel_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'cardon_azul', p_mode, 2)
  on conflict (company_id) do update set case_key = excluded.case_key, next_month = 2, mode = excluded.mode, updated_at = now();
end $function$;

CREATE OR REPLACE FUNCTION erp.hotel_case_month(e uuid, m integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  k jsonb := erp.hotel_case_data(); nn jsonb; nx jsonb; v_from date; v_to date; v_days int; v_next date;
  n_to int; n_ota int; n_dir int; n_tot int; v_dir_next int;
  to_p uuid; dir_p uuid; ota_p uuid; agency uuid; food uuid; services uuid; power uuid; insurer uuid;
  d date; v_mk int; r record; v_bar numeric; v_bar_day numeric; v_day int := 0; v_fb numeric; v_cons numeric;
  v_lines jsonb; v_cons_lines jsonb; v_pct numeric; f uuid; i int; v_gross numeric; v_ss numeric; v_gt numeric := 0; v_st numeric := 0;
  v_irpf numeric; v_ssw numeric; v_due numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_from := make_date(2026, m, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1; v_next := v_to + 1;
  nn := erp.hotel_case_nights(2026, m);
  n_to := (nn->>'tour_operator')::int; n_ota := (nn->>'online_agency')::int; n_dir := (nn->>'direct')::int; n_tot := (nn->>'total')::int;
  nx := erp.hotel_case_nights(extract(year from v_next)::int, extract(month from v_next)::int);
  v_dir_next := (nx->>'direct')::int - case when m = 1 then 2 else 0 end;   -- en febrero, 2 noches son de la estancia que cruza el mes
  select id into to_p     from erp.business_partners where company_id = e and vat_registration_no = 'B38221008';
  select id into agency   from erp.business_partners where company_id = e and vat_registration_no = 'B38221016';
  select id into food     from erp.business_partners where company_id = e and vat_registration_no = 'B38221024';
  select id into services from erp.business_partners where company_id = e and vat_registration_no = 'B38221032';
  select id into power    from erp.business_partners where company_id = e and vat_registration_no = 'B38221040';
  select id into insurer  from erp.business_partners where company_id = e and vat_registration_no = 'A38221057';
  select id into dir_p    from erp.business_partners where company_id = e and name = 'Clientes directos (ficticios)';
  select id into ota_p    from erp.business_partners where company_id = e and name = 'Clientes de la agencia online (ficticios)';
  select coalesce(max(j.entry_no), 0) into v_mk from erp.journal_entries j join erp.fiscal_years fy on fy.id = j.fiscal_year_id
  where fy.company_id = e and fy.year = 2026;

  -- Las estancias del mes (bloques de habitaciones). Las directas que ocupan todo el mes se reservaron el mes anterior.
  if m = 1 then
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'TO-2601-1', 'segment', 'tour_operator', 'bundle', 'TI',
      'partner_id', to_p, 'check_in', '2026-01-01', 'check_out', '2026-02-01', 'rooms', 40, 'price', 180));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'OTA-2601-1', 'segment', 'online_agency', 'bundle', 'SA',
      'partner_id', ota_p, 'check_in', '2026-01-01', 'check_out', '2026-02-01', 'rooms', 15, 'price', 130));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-1', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-01', 'check_out', '2026-01-29', 'rooms', 30, 'price', 140, 'deposit', 15000));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-2', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-29', 'check_out', '2026-02-01', 'rooms', 29, 'price', 140, 'deposit', 4748));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-3', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-29', 'check_out', '2026-02-03', 'rooms', 1, 'price', 140,
      'note', 'Estancia que cruza el mes: 3 noches en enero y 2 en febrero'));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NS-2601-1', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-10', 'check_out', '2026-01-13', 'rooms', 1, 'price', 140, 'deposit', 126));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NS-2601-2', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-20', 'check_out', '2026-01-23', 'rooms', 1, 'price', 140, 'deposit', 126));
  else
    perform erp.hotel_case_blocks(e, v_from, v_days, 'tour_operator', 'TO', to_p, 'TI', (k->>'price_to')::numeric, n_to, true);
    perform erp.hotel_case_blocks(e, v_from, v_days, 'online_agency', 'OTA', ota_p, 'SA', (k->>'price_ota')::numeric, n_ota, true);
    perform erp.hotel_case_blocks(e, v_from, v_days, 'direct', 'DIR', dir_p, 'AD', (k->>'price_direct')::numeric,
      n_dir - case when m = 2 then 2 else 0 end, false);
  end if;

  for d in select g::date from generate_series(v_from, v_to, interval '1 day') g loop
    -- lo que vence hoy: el cobro del turoperador (60 días) y el pago de la cocina (30 días)
    for r in select i2.id, i2.partner_id, i2.invoice_type, i2.total_amount from erp.invoices i2
             where i2.company_id = e and i2.document_kind = 'invoice' and i2.due_date = d and i2.partner_id in (to_p, food)
               and not exists (select 1 from erp.payment_applications a where a.invoice_id = i2.id and a.unapplied_on is null)
             order by i2.invoice_no loop
      perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', case r.invoice_type when 'sale' then 'collection' else 'payment' end,
        'partner_id', r.partner_id, 'payment_date', d, 'cash_account_no', '57200001',
        'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount',
          case when r.partner_id = to_p and d = date '2026-09-29' then least(200000, r.total_amount) else r.total_amount end))));   -- v1.8.0
      v_mk := erp.retail_case_mark(e, case r.invoice_type when 'sale' then 4 else 13 end, v_mk);
    end loop;
    -- v1.8.0: el turoperador paga julio corto (200.000 el 29-09). Se le reclama y el resto llega el 15-10
    if d = date '2026-10-15' then
      for r in select o.invoice_id as id, o.pending from erp.open_items(e, d) o where o.partner_id = to_p and o.invoice_type = 'sale' and o.pending > 0 and o.due_date < d order by o.invoice_no loop
        perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'collection', 'partner_id', to_p, 'payment_date', d, 'cash_account_no', '57200001',
          'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount', r.pending))));
        v_mk := erp.retail_case_mark(e, 4, v_mk);
      end loop;
    end if;
    -- 7. Enero: dos clientes no se presentan
    for r in select s.id from erp.stays s where s.company_id = e and s.code like 'NS-%' and s.check_in = d and s.status = 'reserved' loop
      perform erp.stay_no_show(r.id, d);
      v_mk := erp.retail_case_mark(e, 7, v_mk);
    end loop;
    -- 3. El día 15 entran los depósitos de las reservas directas del mes siguiente
    if extract(day from d) = 15 then
      perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-' || to_char(v_next, 'YYMM') || '-1', 'segment', 'direct',
        'bundle', 'AD', 'partner_id', dir_p, 'check_in', v_next, 'check_out', (v_next + interval '1 month')::date,
        'rooms', v_dir_next / (nx->>'days')::int, 'price', (k->>'price_direct')::numeric,
        'deposit', (k->>'deposits_next')::numeric, 'deposit_date', d, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, 3, v_mk);
    end if;
    -- 5 y 6. Las salidas de los clientes directos y de la agencia online (pagan al salir); las que salen el día 1 del mes
    -- siguiente se facturan el último día
    for r in select s.id, s.segment from erp.stays s where s.company_id = e and s.partner_id in (dir_p, ota_p) and s.status in ('reserved', 'in_house')
               and (s.check_out = d or (d = v_to and s.check_out = v_next)) order by s.code loop
      perform erp.stay_checkout(jsonb_build_object('stay_id', r.id, 'date', d, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, case when r.segment = 'direct' then 5 else 6 end, v_mk);
    end loop;
    -- 9. La caja del bar y del restaurante (con tarjeta; el último día se lleva el redondeo)
    v_day := v_day + 1;
    v_bar := round((k->>'bar')::numeric * n_tot / (k->>'base_nights')::numeric, 2);
    v_bar_day := case when v_day = v_days then v_bar - round(v_bar / v_days, 2) * (v_days - 1) else round(v_bar / v_days, 2) end;
    -- v1.7.0: en julio, el día 14 cobra 1.250,00 y el 15, 663,40 (con IGIC). Lo vendido hasta el 14 y el total del mes no cambian
    if m = 7 then v_bar_day := case when v_day <= 12 then 513.30 when v_day = 13 then 514.28 when v_day = 14 then 1168.22 when v_day = 15 then 620 when v_day <= 30 then 556.44 else 556.01 end; end if;
    perform erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', d, 'tickets', 60,
      'lines', jsonb_build_array(jsonb_build_object('family', 'COC', 'base', v_bar_day)),
      'cash', 0, 'card', v_bar_day + round(v_bar_day * 0.07, 2), 'card_fee_pct', 0, 'bank_account_no', '57200001', 'cash_account_no', '57000001'));
    v_mk := erp.retail_case_mark(e, 9, v_mk);
    -- 15. El 20 del mes siguiente al trimestre: modelos 420 y 111
    if extract(day from d) = 20 and m in (4, 7, 10) then
      v_due := erp.case_balance(e, '4750', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 420 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      v_due := erp.case_balance(e, '4751', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 111 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4751', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      v_mk := erp.retail_case_mark(e, 15, v_mk);
    end if;
  end loop;

  -- 4. El turoperador: una factura al mes con todas sus estancias (cobra a 60 días)
  if exists (select 1 from erp.stays s where s.company_id = e and s.partner_id = to_p and s.status in ('reserved', 'in_house') and s.check_out <= v_next) then
    perform erp.monthly_settlement(e, to_p, v_from);   -- v1.8.0
    v_mk := erp.retail_case_mark(e, 4, v_mk);
  end if;
  -- 8. Lo dormido y no facturado (la estancia que cruza enero)
  perform erp.stay_month_end(e, 2026, m);
  v_mk := erp.retail_case_mark(e, 8, v_mk);
  -- 6. La comisión de la agencia online (18 % de lo vendido por ella en el mes)
  f := erp.case_invoice(e, 'purchase', agency, v_to, 'COM-' || to_char(v_to, 'MM'), 'Comisión de la agencia online',
         jsonb_build_array(jsonb_build_object('account_no', '62300001',
           'amount', round(n_ota * (k->>'price_ota')::numeric * (k->>'ota_fee_pct')::numeric / 100, 2), 'tax_code', coalesce(erp.proposed_tax_code(e, agency, 'purchase'), 'IGIC7'))));   -- v1.8.0: la agencia es de fuera, IGIC7_ISP
  perform erp.case_payment(e, 'payment', agency, v_to, f);
  v_mk := erp.retail_case_mark(e, 6, v_mk);
  -- 10. Servicios, energía, seguros y tributos
  f := erp.case_invoice(e, 'purchase', services, v_to, 'SER-' || to_char(v_to, 'MM'), 'Lavandería, amenities, menaje, administración, publicidad y materiales',
         jsonb_build_array(jsonb_build_object('account_no', '62900001', 'amount', 6000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '60200001', 'amount', n_tot, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62900002', 'amount', 2000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62900003', 'amount', 4000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62700002', 'amount', 6000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62200001', 'amount', 5000, 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', services, v_to, f);
  f := erp.case_invoice(e, 'purchase', power, v_to, 'ENE-' || to_char(v_to, 'MM'), 'Energía del hotel',
         '[{"account_no": "62800001", "amount": 22000, "tax_code": "IGIC3"}]');
  perform erp.case_payment(e, 'payment', power, v_to, f);
  f := erp.case_invoice(e, 'purchase', insurer, v_to, 'SEG-' || to_char(v_to, 'MM'), 'Seguro del hotel',
         '[{"account_no": "62500001", "amount": 2000, "tax_code": "IGIC_E"}]');
  perform erp.case_payment(e, 'payment', insurer, v_to, f);
  perform erp.case_entry(e, v_to, 'Tributos locales de ' || to_char(v_to, 'MM/YYYY'), '[["63100001", 1000, 0], ["57200001", 0, 1000]]');
  v_mk := erp.retail_case_mark(e, 10, v_mk);
  -- 11. La nómina, por departamentos (el coste de personal incluye la Seguridad Social de la empresa: el 24 %)
  v_lines := '[]'::jsonb;
  for i in 1..5 loop
    v_ss := round((k->'personal'->>(i - 1))::numeric * 0.24, 2); v_gross := (k->'personal'->>(i - 1))::numeric - v_ss;
    v_gt := v_gt + v_gross; v_st := v_st + v_ss;
    v_lines := v_lines || jsonb_build_array(jsonb_build_array('6400000' || i, v_gross, 0), jsonb_build_array('6420000' || i, v_ss, 0));
  end loop;
  v_irpf := round(v_gt * 0.15, 2); v_ssw := round(v_gt * 0.0635, 2);
  v_lines := v_lines || jsonb_build_array(jsonb_build_array('4751', 0, v_irpf), jsonb_build_array('47600001', 0, v_st + v_ssw),
                                          jsonb_build_array('46500001', 0, v_gt - v_irpf - v_ssw));
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' por departamentos (asiento resumen)', v_lines);
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_gt - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_gt - v_irpf - v_ssw)));
  if m > 1 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_st + v_ssw, 0), jsonb_build_array('57200001', 0, v_st + v_ssw)));
  end if;
  v_mk := erp.retail_case_mark(e, 11, v_mk);
  -- 12. El consumo interno de cocina (en «hasta el cierre», el de diciembre lo haces tú)
  v_cons_lines := '[]'::jsonb; v_cons := 0;
  for i in 1..5 loop
    v_cons_lines := v_cons_lines || jsonb_build_object('department', k->'dept'->>(i - 1), 'kind', 'staff_meals',
      'amount', (k->>'meal')::numeric * (k->'staff'->>(i - 1))::int * v_days);
    v_cons := v_cons + (k->>'meal')::numeric * (k->'staff'->>(i - 1))::int * v_days;
  end loop;
  v_cons_lines := v_cons_lines || jsonb_build_object('department', 'COM', 'kind', 'invitations', 'amount', (k->>'invitations')::numeric);
  v_cons := v_cons + (k->>'invitations')::numeric;
  if m < 12 or p_mode = 'full' then
    perform erp.post_internal_consumption(jsonb_build_object('company_id', e, 'date', v_to, 'source_account_no', '60000001', 'lines', v_cons_lines));
    v_mk := erp.retail_case_mark(e, case when m = 12 then 17 else 12 end, v_mk);
  end if;
  -- 13. La compra de cocina del mes: el coste de lo vendido (30 %; 36 % en julio) + el consumo interno (las existencias
  -- no varían). Se paga a 30 días.
  select coalesce(sum(l.credit - l.debit), 0) into v_fb from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to and g.account_no = '70500002';
  v_pct := (k->'fb_cost_pct'->>(m - 1))::numeric;
  f := erp.case_invoice(e, 'purchase', food, v_to, 'COC-' || to_char(v_to, 'MM'), 'Compras de cocina y bar',
         jsonb_build_array(jsonb_build_object('account_no', '60000001', 'amount', round(v_fb * v_pct / 100, 2) + v_cons, 'tax_code', 'IGIC3')));
  perform erp.post_goods_count(e, 2026, m, '[{"family": "COC", "final_value": 8000}]');
  v_mk := erp.retail_case_mark(e, case when m = 7 then 16 else 13 end, v_mk);
  -- 14. Amortización e intereses (por debajo del GOP)
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'), '[["68100001", 40000, 0], ["28110001", 0, 10000], ["28150001", 0, 30000]]');
  perform erp.case_entry(e, v_to, 'Intereses del préstamo de ' || to_char(v_to, 'MM/YYYY'), '[["66230001", 8000, 0], ["57200001", 0, 8000]]');
  v_mk := erp.retail_case_mark(e, 14, v_mk);
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- en «hasta el cierre», el IGIC del 4.º trimestre también es tuyo
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $function$;

CREATE OR REPLACE FUNCTION erp.hotel_case_bookings(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m int; f date; v_cut date; b record; r record; c int; v_cohorts int; v_len int; v_off int; v_rooms int; v_in date; v_out date; v_seg text; v_total int; v_need int; v_bucket int; v_full int; v_rem int; v_deps numeric; v_nights numeric; v_acc numeric; v_n int;
begin
  insert into erp.booking_curves (company_id, segment, days_before, pct) values (e, 'tour_operator', 16, 100), (e, 'direct', 16, 70), (e, 'online_agency', 16, 40),
    (e, 'tour_operator', 0, 100), (e, 'direct', 0, 100), (e, 'online_agency', 0, 100) on conflict do nothing;
  insert into erp.stay_policies (company_id) values (e) on conflict do nothing;
  create temp table if not exists tmp_bookings (id serial, src uuid, segment text, rooms int, check_in date, check_out date, k int, bucket int, booked date, deposit numeric) on commit drop;
  for m in 1..12 loop
    f := make_date(2026, m, 1); v_cut := (f - interval '1 month')::date + 14;
    -- ya partido (o el mes no está): nada que hacer
    continue when not exists (select 1 from erp.stays s where s.company_id = e and s.check_in = f and s.status = 'invoiced' and s.code ~ ('^(TO|OTA|DIR)-' || to_char(f, 'YYMM') || '-1$') and s.check_out - s.check_in > 7);
    delete from tmp_bookings where true;
    for b in select s.* from erp.stays s where s.company_id = e and s.check_in = f and s.status = 'invoiced' and s.code ~ ('^(TO|OTA|DIR)-' || to_char(f, 'YYMM') || '-[12]$') order by s.code loop
      v_cohorts := least(b.rooms, case b.segment when 'direct' then 3 else 2 end); v_len := case b.segment when 'tour_operator' then 7 when 'direct' then 6 else 4 end;
      for c in 0..v_cohorts - 1 loop
        v_rooms := b.rooms / v_cohorts + case when c < b.rooms % v_cohorts then 1 else 0 end; v_off := c * case b.segment when 'tour_operator' then 3 else 2 end;
        v_in := b.check_in;
        while v_in < b.check_out loop
          v_out := least(b.check_out, v_in + case when v_in = b.check_in and v_off > 0 then v_off else v_len end);
          insert into tmp_bookings (src, segment, rooms, check_in, check_out) values (b.id, b.segment, v_rooms, v_in, v_out);
          v_in := v_out;
        end loop;
      end loop;
    end loop;
    -- el orden en que se reservó: antes lo que llega antes, mezclado para que no sea una regla exacta
    update tmp_bookings set k = (check_in - f) + (id * 7) % 20 where true;
    foreach v_seg in array array['tour_operator', 'direct', 'online_agency'] loop
      select sum(t.rooms * (t.check_out - t.check_in)) into v_total from tmp_bookings t where t.segment = v_seg;
      -- 1 = reservado antes de la última semana; 2 = en la última semana (el ritmo); lo que queda, después de la fecha de corte
      for v_bucket in 1..2 loop
        v_need := case v_seg when 'tour_operator' then case v_bucket when 1 then v_total else 0 end
                    when 'direct' then case v_bucket when 1 then round(v_total * 0.70) - round(v_total * 60 / 897.0) else round(v_total * 60 / 897.0) end
                    else case v_bucket when 1 then round(v_total * 0.40) - round(v_total * 45 / 449.0) else round(v_total * 45 / 449.0) end end;
        for r in select t.* from tmp_bookings t where t.segment = v_seg and t.bucket is null order by t.k, t.id loop
          exit when v_need = 0;
          v_n := r.check_out - r.check_in;
          if r.rooms * v_n <= v_need then
            update tmp_bookings set bucket = v_bucket where id = r.id; v_need := v_need - r.rooms * v_n;
          else
            -- la fila que cruza el corte se parte: primero habitaciones enteras; las noches que falten, de una habitación
            v_full := v_need / v_n; v_rem := v_need % v_n;
            if v_full > 0 then insert into tmp_bookings (src, segment, rooms, check_in, check_out, k, bucket) values (r.src, v_seg, v_full, r.check_in, r.check_out, r.k, v_bucket); end if;
            if v_rem > 0 then
              insert into tmp_bookings (src, segment, rooms, check_in, check_out, k, bucket) values (r.src, v_seg, 1, r.check_in, r.check_in + v_rem, r.k, v_bucket);
              insert into tmp_bookings (src, segment, rooms, check_in, check_out, k) values (r.src, v_seg, 1, r.check_in + v_rem, r.check_out, r.k);
            end if;
            v_full := r.rooms - v_full - case when v_rem > 0 then 1 else 0 end;
            if v_full > 0 then update tmp_bookings set rooms = v_full where id = r.id; else delete from tmp_bookings where id = r.id; end if;
            v_need := 0;
          end if;
        end loop;
      end loop;
    end loop;
    update tmp_bookings set booked = case when bucket = 1 then least(v_cut - 8, check_in - case segment when 'tour_operator' then 110 + k % 20 when 'direct' then 45 + k % 30 else 25 + k % 15 end)
      when bucket = 2 then v_cut - 7 + id % 7 else greatest(v_cut, check_in - case segment when 'direct' then 4 + k % 10 else 1 + k % 8 end) end, deposit = 0 where true;
    -- el depósito del bloque, entre las directas que ya estaban reservadas cuando se cobró
    for b in select s.id, s.deposit from erp.stays s where s.id in (select t.src from tmp_bookings t) and s.deposit > 0 loop
      select sum(t.rooms * (t.check_out - t.check_in)), max(t.id) into v_nights, v_n from tmp_bookings t where t.src = b.id and t.bucket is not null;
      update tmp_bookings t set deposit = round(b.deposit * t.rooms * (t.check_out - t.check_in) / v_nights, 2) where t.src = b.id and t.bucket is not null;
      select sum(t.deposit) into v_acc from tmp_bookings t where t.src = b.id;
      update tmp_bookings t set deposit = t.deposit + b.deposit - v_acc where t.id = v_n;
    end loop;
    -- la primera fila de cada bloque conserva su código; las demás llevan un número detrás
    for r in select t.*, row_number() over (partition by t.src order by (t.deposit > 0) desc, t.check_in, t.id) as pos from tmp_bookings t order by t.src, pos desc loop
      if r.pos = 1 then
        update erp.stays set rooms = r.rooms, check_in = r.check_in, check_out = r.check_out, booked_on = r.booked, deposit = r.deposit where id = r.src;
      else
        insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, rooms, price, tax_code, deposit, deposit_date, deposit_entry_id, deposit_invoice_id, status, invoice_id, applied_payment_id, booked_on, created_by)
        select s.company_id, s.code || '/' || lpad(r.pos::text, 2, '0'), s.segment, s.bundle_id, s.partner_id, r.check_in, r.check_out, r.rooms, s.price, s.tax_code, r.deposit,
               case when r.deposit > 0 then s.deposit_date end, case when r.deposit > 0 then s.deposit_entry_id end, case when r.deposit > 0 then s.deposit_invoice_id end, s.status, s.invoice_id, s.applied_payment_id, r.booked, s.created_by
        from erp.stays s where s.id = r.src;
      end if;
    end loop;
  end loop;
  -- las que no se parten (los que no se presentaron, la que cruza enero y las de fin de enero)
  update erp.stays set booked_on = check_in - 20 where company_id = e and code in ('NS-2601-1', 'NS-2601-2', 'DIR-2601-2', 'DIR-2601-3') and (booked_on is null or booked_on = check_in);
  update erp.stays set booked_on = least(coalesce(deposit_date, check_in), check_in) where company_id = e and booked_on is null;
  -- v1.8.0 · el contrato de cupo de julio (ningún asiento)
  if not exists (select 1 from erp.allotment_contracts c where c.company_id = e) then
    insert into erp.allotment_contracts (company_id, partner_id, code, start_date, end_date, rooms, release_days, note)
    select e, bp.id, 'CUPO-2607', date '2026-07-01', date '2026-07-31', 45, 14, 'Contrato de verano (ficticio)' from erp.business_partners bp where bp.company_id = e and bp.partner_type = 'customer' and bp.vat_registration_no = 'B38221008';
    insert into erp.allotment_lines (contract_id, company_id, bundle_id, price)
    select c.id, e, u.id, 180 from erp.allotment_contracts c join erp.bundles u on u.company_id = e and u.code = 'TI' where c.company_id = e and c.code = 'CUPO-2607' on conflict do nothing;
  end if;
end $function$;

-- La estancia en prepago es un paso aparte: crea asientos y suma 10 noches a julio, y las cifras de siempre no cambian sin ella
create or replace function erp.hotel_prepaid_state(p_company uuid)
returns text language sql stable security definer set search_path = erp, public as $$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.stays s where s.company_id = c.id and s.code = 'VIR-2607-1') then 'done' else 'pending' end
  from erp.companies c where c.id = p_company and erp.can_read(c.id);
$$;

create or replace function erp.hotel_prepaid_case(p_company uuid)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_agency uuid; v_acc uuid; v_dept uuid; r record; v_set jsonb := '[]'; x jsonb; v_stay uuid; v_old numeric; v_new numeric;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  if erp.hotel_prepaid_state(p_company) is null then raise exception 'This step is only for the hotel case, once it is fully loaded'; end if;
  if erp.hotel_prepaid_state(p_company) = 'done' then raise exception 'The prepaid stay is already in this company'; end if;
  perform erp.open_month_of(p_company, date '2026-07-28');
  -- el IGIC de julio ya está liquidado: se deshacen el tercer trimestre y los siguientes, y al acabar se vuelven a liquidar
  for r in select s.id, s.year, s.quarter, s.final_result, s.register_difference, s.outcome from erp.tax_settlements s
           where s.company_id = p_company and s.tax_type = 'IGIC' and s.status = 'posted' and (s.year, s.quarter) >= (2026, 3) order by s.year desc, s.quarter desc loop
    if r.year = 2026 and r.quarter = 3 then v_old := r.final_result; end if;
    v_set := jsonb_build_array(jsonb_build_object('y', r.year, 'q', r.quarter, 'refund', r.outcome = 'refund', 'accept', r.register_difference <> 0)) || v_set;
    perform erp.cancel_tax_settlement(r.id);
  end loop;
  select b.id into v_agency from erp.business_partners b where b.company_id = p_company and b.partner_type = 'customer' and b.vat_registration_no = 'B38221016';
  if v_agency is null then select q.partner_id into v_agency from erp.create_partner(p_company, 'customer', 'Agencia Online Ficticia de Reservas SL', 'B38221016', 'mainland') q; end if;
  v_stay := (erp.save_stay(jsonb_build_object('company_id', p_company, 'code', 'VIR-2607-1', 'segment', 'online_agency', 'bundle', 'SA', 'partner_id', v_agency, 'check_in', '2026-07-18', 'check_out', '2026-07-28',
    'rooms', 1, 'price', 130, 'booked_on', '2026-06-22', 'collect_model', 'virtual_card', 'commission_pct', 18, 'note', 'La agencia cobró al cliente y paga con tarjeta virtual'))->>'id')::uuid;
  x := erp.charge_virtual_card(v_stay, date '2026-07-28', 1.5, '57200001');
  v_acc := erp.adjust_account(p_company, '626', 'Servicios bancarios (comisiones de tarjeta)');
  select d.id into v_dept from erp.departments d where d.company_id = p_company and d.code = 'ADM';
  insert into erp.account_departments (company_id, gl_account_id, department_id) select p_company, v_acc, v_dept where v_dept is not null on conflict do nothing;
  for r in select (q->>'y')::int as y, (q->>'q')::int as q, (q->>'refund')::boolean as refund, (q->>'accept')::boolean as accept from jsonb_array_elements(v_set) q loop
    select p.final_result into v_new from erp.post_tax_settlement(p_company, 'IGIC', r.y, r.q, r.refund, r.accept) p;
    -- lo que el modelo del tercer trimestre pide de más se paga el mismo 20 de octubre
    if r.y = 2026 and r.q = 3 and v_new > v_old then
      perform erp.case_entry(p_company, date '2026-10-20', 'Pago del modelo 420 · 3T: IGIC de la estancia en prepago', jsonb_build_array(jsonb_build_array('4750', v_new - v_old, 0), jsonb_build_array('57200001', 0, v_new - v_old)));
    end if;
  end loop;
  return x;
end $$;

update erp.case_steps set
  why = '1.240 noches a 180 netos, todo incluido. El precio se reparte por precios independientes: alojamiento 130/230 (126.156,52) y comida 100/230 (97.043,48). Cobra a 60 días. La de julio la paga corta: 200.000 el 29 de septiembre y, tras reclamarle, los 30.349,60 que faltan el 15 de octubre.',
  why_en = '1,240 nights at 180 net, all inclusive. The price is split by standalone prices: room 130/230 (126,156.52) and food 100/230 (97,043.48). It pays at 60 days. The July invoice is paid short: 200,000 on 29 September and, after a reminder, the missing 30,349.60 on 15 October.'
where case_key = 'cardon_azul' and n = 4;
update erp.case_steps set entry = '572 a 430 · 623 a 410 · 472 a 477',
  why = 'El cliente de la agencia paga en el hotel al salir (465 noches a 130). La agencia factura su comisión del 18 % cada mes: 10.881,00 a la 623. Como la agencia es de fuera de Canarias, su factura no trae IGIC: el hotel lo apunta dos veces, a pagar (477) y a deducir (472). Suma cero, pero sale en el modelo 420.',
  why_en = 'The agency guest pays at the hotel at check-out (465 nights at 130). The agency invoices its 18 % fee every month: 10,881.00 to 623. As the agency is outside the Canary Islands, its invoice carries no IGIC: the hotel records it twice, as output (477) and as input (472). It adds up to zero, but it shows in form 420.'
where case_key = 'cardon_azul' and n = 6;

-- ---------------------------------------------------------------------
-- 9) Permisos y casos ya cargados
-- ---------------------------------------------------------------------
revoke all on function erp.allotment_days(uuid, date, date), erp.recurring_issue(uuid, uuid, date), erp.partners_collection(uuid, uuid[], date), erp.hotel_case_bookings(uuid) from public, anon, authenticated;
revoke all on function erp.save_allotment_contract(jsonb), erp.delete_allotment_contract(uuid), erp.allotment_status(uuid, date, date), erp.allotment_screen(uuid, date, date), erp.monthly_settlement_preview(uuid, uuid, date),
  erp.monthly_settlement(uuid, uuid, date), erp.collection_days(numeric, numeric, int), erp.partner_statement(uuid, uuid, date), erp.prepaid_compare(int, numeric, numeric, numeric, numeric), erp.virtual_card_preview(uuid, numeric),
  erp.charge_virtual_card(uuid, date, numeric, text), erp.proposed_tax_code(uuid, uuid, text), erp.hotel_prepaid_state(uuid), erp.hotel_prepaid_case(uuid) from public, anon;
grant execute on function erp.save_allotment_contract(jsonb), erp.delete_allotment_contract(uuid), erp.allotment_status(uuid, date, date), erp.allotment_screen(uuid, date, date), erp.monthly_settlement_preview(uuid, uuid, date),
  erp.monthly_settlement(uuid, uuid, date), erp.collection_days(numeric, numeric, int), erp.partner_statement(uuid, uuid, date), erp.prepaid_compare(int, numeric, numeric, numeric, numeric), erp.virtual_card_preview(uuid, numeric),
  erp.charge_virtual_card(uuid, date, numeric, text), erp.proposed_tax_code(uuid, uuid, text), erp.hotel_prepaid_state(uuid), erp.hotel_prepaid_case(uuid) to authenticated;

-- Los hoteles del caso que ya están cargados reciben el contrato de cupo. Sus asientos no se tocan: la comisión con inversión del sujeto
-- pasivo y el pago corto de julio salen al crear el caso de nuevo
do $$ declare c record; begin
  for c in select x.id, x.name, (select u.user_id from erp.company_users u where u.company_id = x.id and u.role = 'admin' order by u.user_id limit 1) as admin
           from erp.companies x where x.case_key = 'cardon_azul' order by x.id loop
    begin
      perform set_config('request.jwt.claim.sub', coalesce(c.admin::text, ''), true);
      perform erp.flash_case_fill(c.id);
    exception when others then raise warning 'Cupo de %: %', c.name, sqlerrm; end;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
end $$;
