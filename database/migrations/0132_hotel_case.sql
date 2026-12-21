-- =====================================================================
-- 0132 · v0.93.0 · CASO 2 DE 5: un hotel (ADR 0104)
-- ---------------------------------------------------------------------
-- Diseño v0.93.0 (21-12-2026). Cuatro piezas que sirven a cualquier empresa, no solo al hotel:
--   H1 · Estancias (erp.stays, erp.save_stay, erp.stay_nights, erp.stay_month_end, erp.stay_checkout, erp.stay_no_show):
--        noches, depósito, salida y no-show. Sirve también a un alquiler vacacional, una residencia o un parking.
--          · el depósito cobrado antes de llegar va a la 438 y se aplica en la factura de salida;
--          · al cierre de mes, lo dormido y no facturado se devenga: 4309 D / 705 H (sin impuesto). Al facturar la salida,
--            ese devengo se revierte con un contraasiento y la factura lleva la estancia entera;
--          · si el cliente no se presenta, el depósito retenido es una indemnización: 438 D / 759 H, sin impuesto.
--   H2 · Paquetes con precios independientes (erp.bundles, erp.bundle_parts, erp.bundle_split): el precio se reparte en
--        proporción al precio de venta independiente de cada parte, con un solo redondeo (el resto, a la última parte).
--        La factura de un paquete lleva una línea por parte. Sirve también a una tienda online o a software con
--        mantenimiento.
--   H3 · Departamentos (erp.departments, erp.account_departments, erp.post_internal_consumption, erp.departmental_pl):
--        al estilo del manual internacional de los hoteles, simplificado. Cada subcuenta de los grupos 6 y 7 se asigna a un
--        departamento (operativo, no distribuido o por debajo del GOP), sin tocar los apuntes. El consumo interno de cocina
--        (comidas de personal a la 649 de cada departamento e invitaciones a la 627) sale de la 600 al coste. La cuenta por
--        departamentos cuadra con la PyG: la suma de todo es el resultado del periodo.
--   H4 · Ficha del sector, plantilla de hotel (erp.hotel_kpis, desde erp.sector_kpis): ocupación, precio medio, ingreso
--        por habitación disponible, GOP por habitación disponible, GOP sobre ingresos, coste de alimentos y bebidas,
--        personal sobre ingresos y comisiones sobre alojamiento.
-- Criterios del planificador, todos PENDIENTES DE VALIDAR por Diosvely (ADR 0104): devengo por noche (4309/705), depósito
-- a la 438 sin impuesto, no-show a la 759 sin impuesto, reparto por precios independientes, 705 con una subcuenta para
-- alojamiento y otra para restauración, comisiones a la 623, comidas de personal a la 649 e invitaciones a la 627,
-- IGIC al 7 % al facturar, habitaciones fuera de servicio como disponibles.
-- El caso «Hotel Cardón Azul, S. L. (ficticio)»: 4 estrellas, 100 habitaciones, Tenerife Sur, año 2026 (erp.hotel_case_cardon).
-- También (Control): AF-134 (el modelo 347 no lleva los resúmenes de tiques), AF-135 (art. 17.3 de la Ley 7/1996).
-- Pruebas: fase 116 (nueva) y fase 115 (AF-134). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
-- H2 · Los paquetes y sus partes (con el precio de venta independiente de cada una)
create table if not exists erp.bundles (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  code        text not null check (code ~ '^[0-9A-Z]{1,8}$'),
  name        text not null check (length(btrim(name)) between 1 and 60),
  name_en     text check (length(name_en) <= 60),
  created_at  timestamptz not null default now(),
  unique (company_id, code)
);
comment on table erp.bundles is 'Bundles sold for one price (all inclusive, bed and breakfast…): the price is split by standalone selling prices';

create table if not exists erp.bundle_parts (
  id               uuid primary key default gen_random_uuid(),
  bundle_id        uuid not null references erp.bundles (id) on delete cascade,
  company_id       uuid not null references erp.companies (id) on delete cascade,
  sort             int not null,
  name             text not null check (length(btrim(name)) between 1 and 60),
  name_en          text check (length(name_en) <= 60),
  account_id       uuid not null references erp.gl_accounts (id) on delete cascade,
  standalone_price numeric(15, 2) not null check (standalone_price >= 0),
  unique (bundle_id, sort)
);
comment on table erp.bundle_parts is 'Parts of a bundle: revenue account and standalone selling price (the base of the split)';

-- H1 · Las estancias (una reserva de una o varias habitaciones, del día de entrada al de salida)
create table if not exists erp.stays (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies (id) on delete cascade,
  code             text not null check (length(btrim(code)) between 1 and 20),
  segment          text not null check (segment in ('tour_operator', 'direct', 'online_agency', 'other')),
  bundle_id        uuid not null references erp.bundles (id),
  partner_id       uuid not null references erp.business_partners (id),
  check_in         date not null,
  check_out        date not null,
  rooms            int not null default 1 check (rooms > 0),
  price            numeric(15, 2) not null check (price > 0),        -- por habitación y noche, sin impuesto
  tax_code         text not null references erp.tax_codes (code),
  deposit          numeric(15, 2) not null default 0 check (deposit >= 0),
  deposit_date     date,                                              -- null: el depósito ya estaba en la 438 (apertura)
  deposit_entry_id uuid references erp.journal_entries (id) on delete cascade,
  status           text not null default 'reserved' check (status in ('reserved', 'in_house', 'invoiced', 'no_show', 'cancelled')),
  invoice_id       uuid references erp.invoices (id) on delete cascade,
  applied_payment_id uuid references erp.payments (id) on delete cascade,   -- el depósito aplicado en la factura
  no_show_entry_id uuid references erp.journal_entries (id) on delete cascade,
  note             text check (length(note) <= 200),
  created_by       uuid default auth.uid(),
  created_at       timestamptz not null default now(),
  unique (company_id, code),
  check (check_out > check_in)
);
comment on table erp.stays is 'Stays (one or more rooms from check-in to check-out): nights, deposit (438), check-out invoice and no-show (759)';

-- El devengo de cada mes de una estancia dormida y no facturada (4309 / 705) y su reversión al facturar
create table if not exists erp.stay_accruals (
  id                uuid primary key default gen_random_uuid(),
  stay_id           uuid not null references erp.stays (id) on delete cascade,
  company_id        uuid not null references erp.companies (id) on delete cascade,
  year              int not null,
  month             int not null check (month between 1 and 12),
  nights            int not null check (nights > 0),
  amount            numeric(15, 2) not null check (amount > 0),
  entry_id          uuid not null references erp.journal_entries (id) on delete cascade,
  reversal_entry_id uuid references erp.journal_entries (id) on delete cascade,
  created_at        timestamptz not null default now(),
  unique (stay_id, year, month)
);
comment on table erp.stay_accruals is 'Month-end accrual of nights slept and not yet invoiced (4309 / 705), reversed when the stay is invoiced';

-- H3 · Los departamentos y la subcuenta que va a cada uno
create table if not exists erp.departments (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  code        text not null check (code ~ '^[0-9A-Z]{1,8}$'),
  name        text not null check (length(btrim(name)) between 1 and 60),
  name_en     text check (length(name_en) <= 60),
  kind        text not null check (kind in ('operating', 'undistributed', 'below_gop')),
  role        text check (role in ('rooms', 'food_beverage')),   -- para los indicadores del hotel
  sort        int not null default 0,
  unique (company_id, code)
);
comment on table erp.departments is 'Departments (simplified hotel style): operating, undistributed and below the gross operating profit (GOP)';

create table if not exists erp.account_departments (
  company_id    uuid not null references erp.companies (id) on delete cascade,
  gl_account_id uuid not null references erp.gl_accounts (id) on delete cascade,
  department_id uuid not null references erp.departments (id) on delete cascade,
  primary key (company_id, gl_account_id)
);
comment on table erp.account_departments is 'Posting account (groups 6 and 7) → department. The journal lines are not touched';

-- El consumo interno de cocina: comidas de personal (649) e invitaciones (627), al coste
create table if not exists erp.internal_consumptions (
  id                uuid primary key default gen_random_uuid(),
  company_id        uuid not null references erp.companies (id) on delete cascade,
  consumption_date  date not null,
  source_account_id uuid not null references erp.gl_accounts (id) on delete cascade,
  total             numeric(15, 2) not null check (total > 0),
  entry_id          uuid not null references erp.journal_entries (id) on delete cascade,
  created_by        uuid default auth.uid(),
  created_at        timestamptz not null default now()
);
create table if not exists erp.internal_consumption_lines (
  consumption_id uuid not null references erp.internal_consumptions (id) on delete cascade,
  company_id     uuid not null references erp.companies (id) on delete cascade,
  line_no        int not null,
  department_id  uuid not null references erp.departments (id) on delete cascade,
  kind           text not null check (kind in ('staff_meals', 'invitations')),
  account_id     uuid not null references erp.gl_accounts (id) on delete cascade,
  amount         numeric(15, 2) not null check (amount > 0),
  primary key (consumption_id, line_no)
);
comment on table erp.internal_consumptions is 'Internal consumption from the kitchen at cost: staff meals (649, by department) and guest invitations (627)';

-- H4 · Los datos del negocio también sirven al hotel: habitaciones y noches
alter table erp.business_facts add column if not exists rooms int check (rooms > 0);
alter table erp.business_facts add column if not exists available_nights int check (available_nights >= 0);
alter table erp.business_facts add column if not exists occupied_nights int check (occupied_nights >= 0);
do $$ declare c text; begin
  select conname into c from pg_constraint where conrelid = 'erp.business_facts'::regclass and contype = 'c'
    and pg_get_constraintdef(oid) like '%template%' and pg_get_constraintdef(oid) not like '%hotel%';
  if c is not null then
    execute format('alter table erp.business_facts drop constraint %I', c);
    alter table erp.business_facts add constraint business_facts_template_check check (template in ('retail', 'hotel'));
  end if;
end $$;
comment on column erp.business_facts.rooms is 'Hotel: rooms (available nights = rooms × days unless written)';

create index if not exists bundles_company_idx on erp.bundles (company_id);
create index if not exists bundle_parts_company_idx on erp.bundle_parts (company_id);
create index if not exists bundle_parts_account_idx on erp.bundle_parts (account_id);
create index if not exists stays_company_idx on erp.stays (company_id, check_in);
create index if not exists stays_bundle_idx on erp.stays (bundle_id);
create index if not exists stays_partner_idx on erp.stays (partner_id);
create index if not exists stays_tax_idx on erp.stays (tax_code);
create index if not exists stays_deposit_entry_idx on erp.stays (deposit_entry_id);
create index if not exists stays_invoice_idx on erp.stays (invoice_id);
create index if not exists stays_payment_idx on erp.stays (applied_payment_id);
create index if not exists stays_no_show_idx on erp.stays (no_show_entry_id);
create index if not exists stay_accruals_company_idx on erp.stay_accruals (company_id, year, month);
create index if not exists stay_accruals_entry_idx on erp.stay_accruals (entry_id);
create index if not exists stay_accruals_reversal_idx on erp.stay_accruals (reversal_entry_id);
create index if not exists departments_company_idx on erp.departments (company_id, sort);
create index if not exists account_departments_dept_idx on erp.account_departments (department_id);
create index if not exists account_departments_account_idx on erp.account_departments (gl_account_id);
create index if not exists internal_consumptions_company_idx on erp.internal_consumptions (company_id, consumption_date);
create index if not exists internal_consumptions_entry_idx on erp.internal_consumptions (entry_id);
create index if not exists internal_consumptions_source_idx on erp.internal_consumptions (source_account_id);
create index if not exists internal_consumption_lines_company_idx on erp.internal_consumption_lines (company_id);
create index if not exists internal_consumption_lines_dept_idx on erp.internal_consumption_lines (department_id);
create index if not exists internal_consumption_lines_account_idx on erp.internal_consumption_lines (account_id);

do $$ declare t text; begin
  foreach t in array array['bundles', 'bundle_parts', 'stays', 'stay_accruals', 'departments', 'account_departments',
                           'internal_consumptions', 'internal_consumption_lines'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) El cálculo (funciones puras; Vitest comprueba lo mismo en src/hotel.js)
-- ---------------------------------------------------------------------
-- Noches de una estancia dentro de un periodo [desde, hasta]: la noche del día d se duerme si entrada <= d < salida
create or replace function erp.stay_nights_in(p_in date, p_out date, p_from date, p_to date)
returns int language sql immutable as $$ select greatest(0, least(p_out, p_to + 1) - greatest(p_in, p_from)) $$;

-- Reparto de un importe por precios de venta independientes: cada parte, su proporción al céntimo; la última, el resto
-- (un solo redondeo por parte y el total cuadra siempre)
create or replace function erp.bundle_split_amounts(p_prices numeric[], p_amount numeric)
returns numeric[] language plpgsql immutable as $$
declare v_sum numeric := 0; v_out numeric[] := array[]::numeric[]; v_acc numeric := 0; i int; n int := coalesce(array_length(p_prices, 1), 0);
begin
  if n = 0 then raise exception 'The bundle has no parts'; end if;
  for i in 1..n loop
    if p_prices[i] is null or p_prices[i] < 0 then raise exception 'Standalone prices cannot be negative'; end if;
    v_sum := v_sum + p_prices[i];
  end loop;
  if v_sum <= 0 then raise exception 'The standalone prices of the bundle add up to zero: write the price of each part'; end if;
  for i in 1..n - 1 loop
    v_out := v_out || round(p_amount * p_prices[i] / v_sum, 2);
    v_acc := v_acc + round(p_amount * p_prices[i] / v_sum, 2);
  end loop;
  return v_out || (round(p_amount, 2) - v_acc);
end $$;

-- Noches de un mes de un hotel con la ocupación y su reparto por segmento (la regla del caso, §3.2 del diseño)
create or replace function erp.hotel_month_nights(p_rooms int, p_days int, p_occupancy_pct numeric,
                                                  p_share_to numeric, p_share_ota numeric)
returns jsonb language sql immutable as $$
  with n as (select round(p_rooms * p_days * p_occupancy_pct / 100)::int as total)
  select jsonb_build_object('available', p_rooms * p_days, 'total', n.total,
    'tour_operator', round(n.total * p_share_to)::int, 'online_agency', round(n.total * p_share_ota)::int,
    'direct', n.total - round(n.total * p_share_to)::int - round(n.total * p_share_ota)::int)
  from n;
$$;

revoke all on function erp.stay_nights_in(date, date, date, date), erp.bundle_split_amounts(numeric[], numeric),
  erp.hotel_month_nights(int, int, numeric, numeric, numeric) from public, anon;
grant execute on function erp.stay_nights_in(date, date, date, date), erp.bundle_split_amounts(numeric[], numeric),
  erp.hotel_month_nights(int, int, numeric, numeric, numeric) to authenticated;

-- ---------------------------------------------------------------------
-- 3) H2 · Paquetes
--   p: { company_id, code, name, name_en, parts: [{ name, name_en, account_no, price }] }
-- ---------------------------------------------------------------------
create or replace function erp.save_bundle(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_name text := btrim(p->>'name');
  v_id uuid; x record; v_sum numeric := 0; v_n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Bundle code: up to 8 letters or digits'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the bundle'; end if;
  if jsonb_typeof(p->'parts') <> 'array' or jsonb_array_length(p->'parts') = 0 then raise exception 'Write at least one part of the bundle'; end if;
  for x in select l from jsonb_array_elements(p->'parts') l loop
    if nullif(btrim(x.l->>'name'), '') is null then raise exception 'Name every part of the bundle'; end if;
    if nullif(btrim(x.l->>'price'), '') is null or (x.l->>'price')::numeric < 0 then
      raise exception 'Write the standalone price of every part (zero or more)';
    end if;
    if nullif(btrim(x.l->>'account_no'), '') is null or btrim(x.l->>'account_no') !~ '^7' then
      raise exception 'Every part needs its revenue account (group 7)';
    end if;
    v_sum := v_sum + (x.l->>'price')::numeric;
  end loop;
  if v_sum <= 0 then raise exception 'The standalone prices of the bundle add up to zero: write the price of each part'; end if;
  insert into erp.bundles (company_id, code, name, name_en) values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''))
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en
  returning id into v_id;
  delete from erp.bundle_parts where bundle_id = v_id;
  for x in select l, o from jsonb_array_elements(p->'parts') with ordinality t(l, o) loop
    v_n := v_n + 1;
    insert into erp.bundle_parts (bundle_id, company_id, sort, name, name_en, account_id, standalone_price)
    values (v_id, v_company, v_n, btrim(x.l->>'name'), nullif(btrim(x.l->>'name_en'), ''),
            erp.retail_account(v_company, btrim(x.l->>'account_no'), left(btrim(x.l->>'account_no'), 3), btrim(x.l->>'name')),
            round((x.l->>'price')::numeric, 2));
  end loop;
  return jsonb_build_object('id', v_id, 'code', v_code, 'parts', v_n);
end $$;

-- El reparto de un importe en las partes de un paquete: [{ sort, name, name_en, account_id, account_no, price, amount }]
create or replace function erp.bundle_split(p_bundle uuid, p_amount numeric)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_company uuid; v_prices numeric[]; v_amounts numeric[];
begin
  select company_id into v_company from erp.bundles where id = p_bundle;
  if v_company is null or not erp.can_read(v_company) then raise exception 'Unknown bundle'; end if;
  select array_agg(standalone_price order by sort) into v_prices from erp.bundle_parts where bundle_id = p_bundle;
  v_amounts := erp.bundle_split_amounts(v_prices, p_amount);
  return (select jsonb_agg(jsonb_build_object('sort', bp.sort, 'name', bp.name, 'name_en', bp.name_en, 'account_id', bp.account_id,
            'account_no', g.account_no, 'price', bp.standalone_price, 'amount', v_amounts[bp.sort]) order by bp.sort)
          from erp.bundle_parts bp join erp.gl_accounts g on g.id = bp.account_id where bp.bundle_id = p_bundle);
end $$;

-- Los paquetes de una empresa, con sus partes y dos importes de ejemplo: una noche y la estancia más grande
create or replace function erp.bundles_list(p_company uuid)
returns jsonb language sql stable security definer set search_path = erp, public as $$
  select case when erp.can_read(p_company) then coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'code', b.code, 'name', b.name,
    'name_en', b.name_en, 'stays', (select count(*) from erp.stays s where s.bundle_id = b.id),
    'example_night', (select s.price from erp.stays s where s.bundle_id = b.id order by s.check_in, s.code limit 1),
    'example_stay', (select max(s.rooms * (s.check_out - s.check_in) * s.price) from erp.stays s where s.bundle_id = b.id),
    'parts', (select jsonb_agg(jsonb_build_object('sort', bp.sort, 'name', bp.name, 'name_en', bp.name_en, 'account_no', g.account_no,
                'account_name', g.name, 'price', bp.standalone_price) order by bp.sort)
              from erp.bundle_parts bp join erp.gl_accounts g on g.id = bp.account_id where bp.bundle_id = b.id)) order by b.code)
    from erp.bundles b where b.company_id = p_company), '[]'::jsonb) end;
$$;

-- ---------------------------------------------------------------------
-- 4) H1 · Estancias
-- ---------------------------------------------------------------------
-- El ejercicio abierto de una fecha (interna)
create or replace function erp.open_year_of(p_company uuid, p_date date)
returns erp.fiscal_years language plpgsql stable security definer set search_path = erp, public as $$
declare v erp.fiscal_years;
begin
  select * into v from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', p_date; end if;
  if v.status <> 'open' then raise exception 'Fiscal year % is closed', v.year; end if;
  return v;
end $$;
revoke all on function erp.open_year_of(uuid, date) from public, anon, authenticated;

-- La cuenta de banco por defecto (la primera 572) o la que se pida (interna)
create or replace function erp.bank_account_of(p_company uuid, p_no text)
returns text language sql stable security definer set search_path = erp, public as $$
  select coalesce(nullif(btrim(p_no), ''), (select g.account_no from erp.gl_accounts g where g.company_id = p_company
    and g.account_type = 'posting' and g.account_no like '572%' order by g.account_no limit 1));
$$;
revoke all on function erp.bank_account_of(uuid, text) from public, anon, authenticated;

-- Alta de una estancia: { company_id, code (opcional), segment, bundle, partner_id, check_in, check_out, rooms, price,
--   tax_code (opcional: el general), deposit, deposit_date (null con depósito: ya estaba en la 438), bank_account_no, note }
--   Con depósito y fecha: 572 D / 438 H (sin impuesto; criterio pendiente de validar).
create or replace function erp.save_stay(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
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
  v_tax text := upper(nullif(btrim(p->>'tax_code'), ''));
  v_bundle erp.bundles; v_partner erp.business_partners; v_fy erp.fiscal_years; v_tt text;
  v_entry uuid; v_id uuid; v_no int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register stays in this company'; end if;
  if v_in is null or v_out is null then raise exception 'Write the check-in and check-out dates'; end if;
  if v_out <= v_in then raise exception 'Check-out must be after check-in (at least one night)'; end if;
  if v_rooms <= 0 then raise exception 'The stay needs at least one room'; end if;
  if v_price is null or v_price <= 0 then raise exception 'Write the price per room and night (without tax)'; end if;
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
  if v_dep > v_rooms * (v_out - v_in) * v_price then raise exception 'The deposit cannot be more than the stay'; end if;
  if v_dep_date is not null and v_dep_date > v_in then raise exception 'The deposit is collected before check-in'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || v_company));
  if v_code is null then
    select 'E-' || lpad((count(*) + 1)::text, 4, '0') into v_code from erp.stays where company_id = v_company;
  end if;
  if exists (select 1 from erp.stays where company_id = v_company and code = v_code) then raise exception 'Stay % already exists', v_code; end if;
  if v_dep > 0 and v_dep_date is not null then
    v_fy := erp.open_year_of(v_company, v_dep_date);
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_company, v_fy.id, v_dep_date, 'Depósito de la reserva ' || v_code || ' · ' || v_partner.name, v_code) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
      (v_entry, v_company, 1, (select id from erp.gl_accounts where company_id = v_company and account_no = erp.bank_account_of(v_company, p->>'bank_account_no')),
       v_dep, 0, null, 'Cobro del depósito'),
      (v_entry, v_company, 2, erp.adjust_account(v_company, '438', 'Anticipos de clientes'), 0, v_dep, v_partner.id, 'Depósito de la reserva (anticipo)');
    v_no := erp.post_entry(v_entry);
  end if;
  insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, rooms, price, tax_code, deposit,
                         deposit_date, deposit_entry_id, note)
  values (v_company, v_code, v_seg, v_bundle.id, v_partner.id, v_in, v_out, v_rooms, v_price, v_tax, v_dep, v_dep_date, v_entry,
          nullif(btrim(p->>'note'), ''))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code, 'nights', v_rooms * (v_out - v_in), 'amount', v_rooms * (v_out - v_in) * v_price,
    'deposit', v_dep, 'entry_no', v_no);
end $$;

-- Devengo de fin de mes: lo dormido y no facturado (4309 D / 705 H, un asiento por estancia, repartido por su paquete)
create or replace function erp.stay_month_end(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_from date; v_to date; v_fy erp.fiscal_years; s record; v_split jsonb; v_entry uuid; v_n int := 0; v_tot numeric := 0; x jsonb; v_l int;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register stays in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  v_fy := erp.open_year_of(p_company, v_to);
  if (select status from erp.accounting_periods where fiscal_year_id = v_fy.id and v_to between starting_date and ending_date) <> 'open' then
    raise exception 'The month %/% is closed: reopen it first', lpad(p_month::text, 2, '0'), p_year;
  end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || p_company));
  for s in select st.*, erp.stay_nights_in(st.check_in, st.check_out, v_from, v_to) as nights, bp.name as partner_name
           from erp.stays st join erp.business_partners bp on bp.id = st.partner_id
           where st.company_id = p_company and st.status in ('reserved', 'in_house')
             and erp.stay_nights_in(st.check_in, st.check_out, v_from, v_to) > 0
             and not exists (select 1 from erp.stay_accruals a where a.stay_id = st.id and a.year = p_year and a.month = p_month)
           order by st.check_in, st.code loop
    v_split := erp.bundle_split(s.bundle_id, s.rooms * s.nights * s.price);
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (p_company, v_fy.id, v_to, 'Devengo de ' || s.nights || ' noches sin facturar · estancia ' || s.code, s.code) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    values (v_entry, p_company, 1, erp.adjust_account(p_company, '4309', 'Clientes, facturas pendientes de formalizar'),
            s.rooms * s.nights * s.price, 0, s.partner_id, 'Noches dormidas y no facturadas');
    v_l := 1;
    for x in select * from jsonb_array_elements(v_split) loop
      if (x->>'amount')::numeric <> 0 then
        v_l := v_l + 1;
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
        values (v_entry, p_company, v_l, (x->>'account_id')::uuid, 0, (x->>'amount')::numeric, s.partner_id, x->>'name');
      end if;
    end loop;
    perform erp.post_entry(v_entry);
    insert into erp.stay_accruals (stay_id, company_id, year, month, nights, amount, entry_id)
    values (s.id, p_company, p_year, p_month, s.rooms * s.nights, s.rooms * s.nights * s.price, v_entry);
    update erp.stays set status = 'in_house' where id = s.id;
    v_n := v_n + 1; v_tot := v_tot + s.rooms * s.nights * s.price;
  end loop;
  return jsonb_build_object('stays', v_n, 'amount', v_tot);
end $$;

-- Salida: { stay_id | stay_ids: [...], date (por defecto, la salida), collect (true: se cobra lo pendiente al banco),
--   bank_account_no }. Varias estancias del mismo cliente van en una factura (el turoperador factura una vez al mes);
--   el reparto del paquete se hace sobre el total de cada paquete y se redondea una vez.
create or replace function erp.stay_checkout(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_ids uuid[]; v_company uuid; v_partner uuid; v_tax text; v_date date; v_collect boolean := coalesce((p->>'collect')::boolean, true);
  s record; a record; b record; x jsonb; v_lines jsonb := '[]'::jsonb; v_inv uuid; v_inv_no text; v_total numeric; v_dep numeric;
  v_entry uuid; v_pay uuid; v_fy erp.fiscal_years; v_partner_acc uuid; v_dep_acc uuid; v_desc text;
  v_codes text;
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
  v_desc := 'Estancia ' || v_codes;
  select invoice_id, invoice_no into v_inv, v_inv_no from erp.post_invoice(jsonb_build_object('company_id', v_company, 'invoice_type', 'sale',
    'document_kind', 'invoice', 'partner_id', v_partner, 'invoice_date', v_date, 'description', v_desc, 'lines', v_lines));
  select total_amount into v_total from erp.invoices where id = v_inv;

  -- 3. El depósito se aplica: 438 D / 430 H (queda como cobro de la factura)
  select coalesce(sum(deposit), 0) into v_dep from erp.stays where id = any (v_ids);
  if v_dep > v_total then raise exception 'The deposits (%) are more than the invoice (%)', v_dep, v_total; end if;
  if v_dep > 0 then
    select gl_account_id into v_partner_acc from erp.business_partners where id = v_partner;
    v_dep_acc := erp.adjust_account(v_company, '438', 'Anticipos de clientes');
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_company, v_fy.id, v_date, 'Depósito aplicado en la factura ' || v_inv_no, v_inv_no) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
      (v_entry, v_company, 1, v_dep_acc, v_dep, 0, v_partner, 'Depósito de la reserva'),
      (v_entry, v_company, 2, v_partner_acc, 0, v_dep, v_partner, 'Se descuenta de la factura ' || v_inv_no);
    perform erp.post_entry(v_entry);
    insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
    values (v_company, 'collection', v_partner, v_date, v_dep_acc, v_dep, 'Depósito aplicado (438)', v_entry) returning id into v_pay;
    insert into erp.payment_applications (payment_id, invoice_id, company_id, amount) values (v_pay, v_inv, v_company, v_dep);
  end if;

  -- 4. Lo que falta se cobra al salir (el turoperador paga a su plazo)
  if v_collect and v_total - v_dep > 0 then
    perform erp.post_payment(jsonb_build_object('company_id', v_company, 'payment_type', 'collection', 'partner_id', v_partner,
      'payment_date', v_date, 'cash_account_no', erp.bank_account_of(v_company, p->>'bank_account_no'),
      'applications', jsonb_build_array(jsonb_build_object('invoice_id', v_inv, 'amount', v_total - v_dep))));
  end if;
  update erp.stays set status = 'invoiced', invoice_id = v_inv, applied_payment_id = v_pay where id = any (v_ids);
  return jsonb_build_object('invoice_id', v_inv, 'invoice_no', v_inv_no, 'total', v_total, 'deposit', v_dep,
    'collected', case when v_collect then v_total - v_dep else 0 end, 'lines', v_lines);
end $$;

-- No-show: el cliente no se presenta y se retiene el depósito (438 D / 759 H, sin impuesto: es una indemnización)
create or replace function erp.stay_no_show(p_stay uuid, p_date date default null)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare s erp.stays; v_date date; v_fy erp.fiscal_years; v_entry uuid; v_no int;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_write(s.company_id) then raise exception 'No permission to register stays in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || s.company_id));
  select * into s from erp.stays where id = p_stay;
  if s.status = 'invoiced' then raise exception 'Stay % is already invoiced: it cannot be a no-show', s.code; end if;
  if s.status = 'no_show' then raise exception 'Stay % is already a no-show', s.code; end if;
  if s.status <> 'reserved' then raise exception 'Only a reservation can be a no-show (stay % is %)', s.code, s.status; end if;
  v_date := coalesce(p_date, s.check_in);
  if v_date < s.check_in then raise exception 'A no-show is registered from the check-in date (%)', to_char(s.check_in, 'DD/MM/YYYY'); end if;
  if s.deposit > 0 then
    v_fy := erp.open_year_of(s.company_id, v_date);
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (s.company_id, v_fy.id, v_date, 'No-show de la reserva ' || s.code || ': se retiene el depósito', s.code) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
      (v_entry, s.company_id, 1, erp.adjust_account(s.company_id, '438', 'Anticipos de clientes'), s.deposit, 0, s.partner_id, 'Depósito retenido'),
      (v_entry, s.company_id, 2, erp.adjust_account(s.company_id, '759', 'Ingresos por servicios diversos (no-show)'), 0, s.deposit, s.partner_id,
       'Indemnización por no presentarse (sin impuesto)');
    v_no := erp.post_entry(v_entry);
  end if;
  update erp.stays set status = 'no_show', no_show_entry_id = v_entry where id = s.id;
  return jsonb_build_object('stay', s.code, 'retained', s.deposit, 'entry_no', v_no);
end $$;

-- Las estancias de un mes: cada una con sus noches del mes, los totales por segmento y los saldos de 438 y 4309
create or replace function erp.stay_nights(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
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
    'deposits_balance', (select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                 join erp.gl_accounts g on g.id = l.gl_account_id
                 where j.company_id = p_company and j.status = 'posted' and j.posting_date <= v_to and j.entry_type in ('normal', 'opening')
                   and g.account_no like '438%' and j.fiscal_year_id = (select id from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date)),
    'accrued_balance', (select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                 join erp.gl_accounts g on g.id = l.gl_account_id
                 where j.company_id = p_company and j.status = 'posted' and j.posting_date <= v_to and j.entry_type in ('normal', 'opening')
                   and g.account_no like '4309%' and j.fiscal_year_id = (select id from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date)),
    'month_end_done', exists (select 1 from erp.stay_accruals a where a.company_id = p_company and a.year = p_year and a.month = p_month));
end $$;

revoke all on function erp.save_bundle(jsonb), erp.bundle_split(uuid, numeric), erp.bundles_list(uuid), erp.save_stay(jsonb),
  erp.stay_month_end(uuid, int, int), erp.stay_checkout(jsonb), erp.stay_no_show(uuid, date), erp.stay_nights(uuid, int, int) from public, anon;
grant execute on function erp.save_bundle(jsonb), erp.bundle_split(uuid, numeric), erp.bundles_list(uuid), erp.save_stay(jsonb),
  erp.stay_month_end(uuid, int, int), erp.stay_checkout(jsonb), erp.stay_no_show(uuid, date), erp.stay_nights(uuid, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 5) H3 · Departamentos
-- ---------------------------------------------------------------------
-- Un departamento: { company_id, code, name, name_en, kind (operating · undistributed · below_gop), role (rooms ·
--   food_beverage · null), sort }
create or replace function erp.save_department(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_kind text := coalesce(nullif(btrim(p->>'kind'), ''), 'operating');
  v_role text := nullif(btrim(p->>'role'), '');
  v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Department code: up to 8 letters or digits'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the department'; end if;
  if v_kind not in ('operating', 'undistributed', 'below_gop') then raise exception 'Invalid department kind: %', v_kind; end if;
  if v_role is not null and (v_role not in ('rooms', 'food_beverage') or v_kind <> 'operating') then
    raise exception 'Only an operating department can be rooms or food and beverage';
  end if;
  if v_role is not null and exists (select 1 from erp.departments where company_id = v_company and role = v_role and code <> v_code) then
    raise exception 'Another department already has that role';
  end if;
  insert into erp.departments (company_id, code, name, name_en, kind, role, sort)
  values (v_company, v_code, btrim(p->>'name'), nullif(btrim(p->>'name_en'), ''), v_kind, v_role, coalesce(nullif(btrim(p->>'sort'), '')::int, 0))
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en, kind = excluded.kind,
    role = excluded.role, sort = excluded.sort
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code);
end $$;

-- Los departamentos de un hotel, simplificados (operativos, no distribuidos y por debajo del GOP)
create or replace function erp.setup_hotel_departments(p_company uuid)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare x record;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  for x in select * from (values ('HAB', 'Habitaciones', 'Rooms', 'operating', 'rooms', 10),
                                 ('AYB', 'Alimentos y bebidas', 'Food and beverage', 'operating', 'food_beverage', 20),
                                 ('ADM', 'Administración', 'Administration', 'undistributed', null, 30),
                                 ('COM', 'Comercial', 'Sales and marketing', 'undistributed', null, 40),
                                 ('MAN', 'Mantenimiento', 'Maintenance', 'undistributed', null, 50),
                                 ('ENE', 'Energía', 'Energy', 'undistributed', null, 60),
                                 ('BAJ', 'Por debajo del GOP', 'Below GOP', 'below_gop', null, 90)) t(code, name, name_en, kind, role, sort) loop
    perform erp.save_department(jsonb_build_object('company_id', p_company, 'code', x.code, 'name', x.name, 'name_en', x.name_en,
      'kind', x.kind, 'role', x.role, 'sort', x.sort))
    where not exists (select 1 from erp.departments d where d.company_id = p_company and d.code = x.code);
  end loop;
  return jsonb_build_object('departments', (select count(*) from erp.departments where company_id = p_company));
end $$;

-- Asignar una subcuenta (grupos 6 y 7) a un departamento: { company_id, account_no, department (código; vacío: quitar) }
create or replace function erp.assign_account_department(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; g erp.gl_accounts; d erp.departments;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into g from erp.gl_accounts where company_id = v_company and account_no = btrim(p->>'account_no');
  if g.id is null or g.account_type <> 'posting' then raise exception 'Choose a posting account'; end if;
  if g.account_no !~ '^[67]' then raise exception 'Only income and expense accounts (groups 6 and 7) go to a department'; end if;
  if nullif(btrim(p->>'department'), '') is null then
    delete from erp.account_departments where company_id = v_company and gl_account_id = g.id;
    return jsonb_build_object('account_no', g.account_no, 'department', null);
  end if;
  select * into d from erp.departments where company_id = v_company and code = upper(btrim(p->>'department'));
  if d.id is null then raise exception 'Unknown department: %', p->>'department'; end if;
  insert into erp.account_departments (company_id, gl_account_id, department_id) values (v_company, g.id, d.id)
  on conflict (company_id, gl_account_id) do update set department_id = excluded.department_id;
  return jsonb_build_object('account_no', g.account_no, 'department', d.code);
end $$;

-- La subcuenta de un departamento para un consumo interno (interna): la 649 (o 627) que ya tenga asignada, o una nueva
create or replace function erp.department_account(p_company uuid, p_dept uuid, p_prefix text, p_name text, p_like text)
returns uuid language plpgsql security definer set search_path = erp, public as $$
declare v uuid; d erp.departments;
begin
  select g.id into v from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id
  where ad.company_id = p_company and ad.department_id = p_dept and g.account_no like p_prefix || '%' and g.name ilike p_like
  order by g.account_no limit 1;
  if v is not null then return v; end if;
  select * into d from erp.departments where id = p_dept;
  v := erp.retail_account(p_company, null, p_prefix, p_name || ' · ' || d.name);
  insert into erp.account_departments (company_id, gl_account_id, department_id) values (p_company, v, p_dept);
  return v;
end $$;
revoke all on function erp.department_account(uuid, uuid, text, text, text) from public, anon, authenticated;

-- Consumo interno de cocina al coste: { company_id, date, source_account_no (600…), lines: [{ department, kind
--   (staff_meals · invitations), amount }] }. Asiento: 649 de cada departamento y 627 D / 600 H.
create or replace function erp.post_internal_consumption(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(btrim(p->>'date'), '')::date;
  v_src erp.gl_accounts; v_fy erp.fiscal_years; x record; d erp.departments; v_acc uuid;
  v_entry uuid; v_id uuid; v_n int := 0; v_tot numeric := 0; v_no int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'Choose the date'; end if;
  select * into v_src from erp.gl_accounts where company_id = v_company and account_no = btrim(p->>'source_account_no');
  if v_src.id is null or v_src.account_type <> 'posting' or v_src.account_no !~ '^60' then
    raise exception 'Choose the purchases account of the kitchen (60)';
  end if;
  if jsonb_typeof(p->'lines') <> 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write at least one consumption'; end if;
  v_fy := erp.open_year_of(v_company, v_date);
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (v_company, v_fy.id, v_date, 'Consumo interno de cocina: comidas de personal e invitaciones') returning id into v_entry;
  insert into erp.internal_consumptions (company_id, consumption_date, source_account_id, total, entry_id)
  values (v_company, v_date, v_src.id, 0.01, v_entry) returning id into v_id;
  for x in select l from jsonb_array_elements(p->'lines') l loop
    select * into d from erp.departments where company_id = v_company and (code = upper(btrim(x.l->>'department')) or id::text = btrim(x.l->>'department'));
    if d.id is null then raise exception 'Unknown department: %', x.l->>'department'; end if;
    if coalesce(x.l->>'kind', '') not in ('staff_meals', 'invitations') then raise exception 'Invalid consumption: %', x.l->>'kind'; end if;
    if nullif(btrim(x.l->>'amount'), '') is null or (x.l->>'amount')::numeric <= 0 then raise exception 'Every consumption must be greater than zero'; end if;
    v_acc := case x.l->>'kind' when 'staff_meals' then erp.department_account(v_company, d.id, '649', 'Comidas de personal', 'Comidas de personal%')
                               else erp.department_account(v_company, d.id, '627', 'Invitaciones a clientes', 'Invitaciones%') end;
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, v_acc, round((x.l->>'amount')::numeric, 2), 0,
            case x.l->>'kind' when 'staff_meals' then 'Comidas de personal · ' else 'Invitaciones a clientes · ' end || d.name);
    insert into erp.internal_consumption_lines (consumption_id, company_id, line_no, department_id, kind, account_id, amount)
    values (v_id, v_company, v_n, d.id, x.l->>'kind', v_acc, round((x.l->>'amount')::numeric, 2));
    v_tot := v_tot + round((x.l->>'amount')::numeric, 2);
  end loop;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
  values (v_entry, v_company, v_n + 1, v_src.id, 0, v_tot, 'Sale de la cocina al coste');
  v_no := erp.post_entry(v_entry);
  update erp.internal_consumptions set total = v_tot where id = v_id;
  return jsonb_build_object('id', v_id, 'entry_no', v_no, 'total', v_tot);
end $$;

-- La cuenta de resultados por departamentos de un mes (o del año, con p_month null), con el GOP. Cuadra con la PyG.
create or replace function erp.departmental_pl(p_company uuid, p_year int, p_month int default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_from date; v_to date; v_mv jsonb; v_depts jsonb; v_un jsonb; v_t jsonb; v_pyg numeric;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is not null and p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, coalesce(p_month, 1), 1);
  v_to := case when p_month is null then make_date(p_year, 12, 31) else (v_from + interval '1 month')::date - 1 end;
  -- lo que se movió en el periodo en cada subcuenta de los grupos 6 y 7 (sin el cierre), con su departamento
  select coalesce(jsonb_agg(jsonb_build_object('account_id', x.id, 'account_no', x.account_no, 'name', x.name, 'name_en', x.name_en,
           'department_id', x.department_id, 'revenue', x.revenue, 'cost', x.cost)), '[]'::jsonb) into v_mv
  from (select g.id, g.account_no, g.name, g.name_en, ad.department_id,
               case when g.account_no like '7%' then sum(l.credit - l.debit) else 0 end as revenue,
               case when g.account_no like '6%' then sum(l.debit - l.credit) else 0 end as cost
        from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
        left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = g.id
        where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to
          and g.account_no ~ '^[67]'
        group by g.id, g.account_no, g.name, g.name_en, ad.department_id
        having sum(l.debit - l.credit) <> 0) x;
  with t as (select * from jsonb_to_recordset(v_mv) as t(account_id uuid, account_no text, name text, name_en text, department_id uuid,
                                                         revenue numeric, cost numeric))
  select coalesce(jsonb_agg(q.x order by (q.x->>'sort')::int, q.x->>'code'), '[]'::jsonb) into v_depts from (
    select jsonb_build_object('code', d.code, 'name', d.name, 'name_en', d.name_en, 'kind', d.kind, 'role', d.role, 'sort', d.sort,
      'revenue', coalesce(sum(t.revenue), 0), 'costs', coalesce(sum(t.cost), 0), 'result', coalesce(sum(t.revenue - t.cost), 0),
      'lines', coalesce(jsonb_agg(jsonb_build_object('account_no', t.account_no, 'name', t.name, 'name_en', t.name_en,
                 'revenue', t.revenue, 'cost', t.cost) order by t.account_no) filter (where t.account_id is not null), '[]'::jsonb)) as x
    from erp.departments d left join t on t.department_id = d.id
    where d.company_id = p_company group by d.id) q;
  with t as (select * from jsonb_to_recordset(v_mv) as t(account_no text, name text, name_en text, department_id uuid, revenue numeric, cost numeric))
  select jsonb_build_object('revenue', coalesce(sum(t.revenue), 0), 'costs', coalesce(sum(t.cost), 0), 'result', coalesce(sum(t.revenue - t.cost), 0),
    'lines', coalesce(jsonb_agg(jsonb_build_object('account_no', t.account_no, 'name', t.name, 'name_en', t.name_en, 'revenue', t.revenue,
               'cost', t.cost) order by t.account_no), '[]'::jsonb))
    into v_un from t where t.department_id is null;
  select coalesce(sum(revenue - cost), 0) into v_pyg from jsonb_to_recordset(v_mv) as t(revenue numeric, cost numeric);
  select jsonb_build_object(
    'operating_revenue', coalesce(sum((x->>'revenue')::numeric) filter (where x->>'kind' = 'operating'), 0),
    'operating_result', coalesce(sum((x->>'result')::numeric) filter (where x->>'kind' = 'operating'), 0),
    'undistributed', coalesce(sum((x->>'result')::numeric) filter (where x->>'kind' = 'undistributed'), 0),
    'gop', coalesce(sum((x->>'result')::numeric) filter (where x->>'kind' in ('operating', 'undistributed')), 0),
    'below_gop', coalesce(sum((x->>'result')::numeric) filter (where x->>'kind' = 'below_gop'), 0),
    'unassigned', (v_un->>'result')::numeric) into v_t from jsonb_array_elements(v_depts) x;
  v_t := v_t || jsonb_build_object(
    'gop_pct', case when (v_t->>'operating_revenue')::numeric > 0 then round((v_t->>'gop')::numeric / (v_t->>'operating_revenue')::numeric * 100, 2) end,
    'result', (v_t->>'gop')::numeric + (v_t->>'below_gop')::numeric + (v_t->>'unassigned')::numeric,
    'pyg', v_pyg);
  v_t := v_t || jsonb_build_object('balanced', (v_t->>'result')::numeric = v_pyg);
  return jsonb_build_object('year', p_year, 'month', p_month, 'from', v_from, 'to', v_to, 'departments', v_depts,
    'unassigned', v_un, 'totals', v_t,
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('account_no', g.account_no, 'name', g.name, 'department', d.code) order by g.account_no)
                 from erp.gl_accounts g left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = g.id
                 left join erp.departments d on d.id = ad.department_id
                 where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^[67]'
                   and (ad.department_id is not null
                        or exists (select 1 from jsonb_array_elements(v_mv) m where (m->>'account_id')::uuid = g.id))), '[]'::jsonb));
end $$;

revoke all on function erp.save_department(jsonb), erp.setup_hotel_departments(uuid), erp.assign_account_department(jsonb),
  erp.post_internal_consumption(jsonb), erp.departmental_pl(uuid, int, int) from public, anon;
grant execute on function erp.save_department(jsonb), erp.setup_hotel_departments(uuid), erp.assign_account_department(jsonb),
  erp.post_internal_consumption(jsonb), erp.departmental_pl(uuid, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 6) H4 · Ficha del sector, plantilla de hotel
-- ---------------------------------------------------------------------
-- Los indicadores de un hotel en un mes, con sus piezas (la explicación vive en es.js y en.js)
create or replace function erp.hotel_kpis(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_from date; v_to date; v_days int; v_facts erp.business_facts; v_av numeric; v_occ numeric; d jsonb; t jsonb;
  v_rooms_rev numeric := 0; v_fb_rev numeric := 0; v_fb_cost numeric := 0; v_staff numeric := 0; v_comm numeric := 0;
  v_rev numeric; v_gop numeric;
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
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_days, 'template', 'hotel', 'counted', true,
    'facts', jsonb_build_object('rooms', v_facts.rooms, 'available', v_av, 'occupied', v_occ, 'revenue', v_rev, 'gop', v_gop,
                                'rooms_revenue', v_rooms_rev, 'fb_revenue', v_fb_rev),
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
        'parts', jsonb_build_object('commissions', v_comm, 'rooms_revenue', v_rooms_rev))));
end $$;
revoke all on function erp.hotel_kpis(uuid, int, int) from public, anon;
grant execute on function erp.hotel_kpis(uuid, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 7) Funciones de antes que cambian (copia de la vigente con el cambio marcado «0132»)
-- ---------------------------------------------------------------------
-- 0132 · sector_kpis: la plantilla de hotel va a erp.hotel_kpis
create or replace function erp.sector_kpis(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_from date; v_to date; v_days int; m jsonb; t jsonb; v_facts erp.business_facts; v_fy erp.fiscal_years;
  v_sales numeric; v_real numeric; v_avg_stock numeric; v_stock_days numeric; v_pmp numeric; v_pmc numeric;
  v_cust0 numeric; v_cust1 numeric; v_tickets int; v_total numeric; v_result numeric; v_ac numeric; v_pc numeric;
  v_purch numeric; v_purch_days numeric; v_open_days int; b jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  -- 0132 · v0.93.0: la plantilla de hotel tiene sus propios indicadores (erp.hotel_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'hotel' then
    return erp.hotel_kpis(p_company, p_year, p_month);
  end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date;
  m := erp.goods_margin(p_company, p_year, p_month); t := m->'totals';
  select * into v_facts from erp.business_facts where company_id = p_company and year = p_year and month = p_month;
  v_sales := (t->>'sales')::numeric; v_real := (t->>'real_cost')::numeric;
  -- días de stock: existencias medias del mes / coste real × días del mes
  v_avg_stock := case when (m->>'counted')::boolean then round(((t->>'initial')::numeric + (t->>'final')::numeric) / 2, 2) end;
  v_stock_days := case when v_real > 0 then v_avg_stock / v_real * v_days end;
  -- periodo medio de pago: el plazo de cada familia, ponderado por sus compras
  select sum((x->>'purchases')::numeric), sum((x->>'purchases')::numeric * (x->>'payment_days')::numeric)
    into v_purch, v_purch_days from jsonb_array_elements(m->'families') x;
  v_pmp := case when v_purch > 0 then v_purch_days / v_purch end;
  -- periodo medio de cobro: saldo medio de clientes / ventas con impuesto × días (en una tienda, casi siempre 0)
  select coalesce(sum(l.debit - l.credit) filter (where j.posting_date < v_from), 0), coalesce(sum(l.debit - l.credit), 0)
    into v_cust0, v_cust1
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.fiscal_year_id = v_fy.id and j.entry_type in ('normal', 'opening')
    and j.posting_date <= v_to and g.account_no ~ '^43[0-6]';
  select coalesce(sum(d.tickets), 0), coalesce(sum(d.total), 0), count(*) into v_tickets, v_total, v_open_days
  from erp.daily_sales d where d.company_id = p_company and d.sale_date between v_from and v_to;
  v_pmc := case when v_sales > 0 then ((v_cust0 + v_cust1) / 2) / (v_sales + coalesce((select sum(d.total_tax) from erp.daily_sales d
             where d.company_id = p_company and d.sale_date between v_from and v_to), 0)) * v_days end;
  -- resultado del mes: ingresos (7) − gastos (6), sin el cierre del ejercicio
  select coalesce(sum(l.credit - l.debit), 0) into v_result
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to
    and g.account_no ~ '^[67]';
  -- fondo de maniobra a fin de mes: activo corriente − pasivo corriente (el Balance de siempre)
  if v_fy.id is not null then
    select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance', v_to) f;
    v_ac := coalesce((b->>'AC')::numeric, 0); v_pc := coalesce((b->>'PC')::numeric, 0);
  end if;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_days, 'template', coalesce(v_facts.template, 'retail'),
    'counted', (m->>'counted')::boolean,
    'facts', jsonb_build_object('surface_m2', v_facts.surface_m2, 'staff', v_facts.staff, 'tickets', v_tickets,
                                'open_days', v_open_days, 'sales_with_tax', v_total),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'gross_margin', 'unit', 'pct', 'value', t->'margin_pct',
        'parts', jsonb_build_object('margin', t->'margin', 'sales', v_sales, 'target', t->'target_margin_pct')),
      jsonb_build_object('code', 'shrink', 'unit', 'pct', 'value', t->'shrink_pct',
        'parts', jsonb_build_object('known', t->'known_shrink', 'unknown', t->'unknown_shrink', 'sales', v_sales,
          'known_pct', case when v_sales > 0 then round((t->>'known_shrink')::numeric / v_sales * 100, 2) end,
          'unknown_pct', case when v_sales > 0 and (m->>'counted')::boolean then round((t->>'unknown_shrink')::numeric / v_sales * 100, 2) end)),
      jsonb_build_object('code', 'stock_days', 'unit', 'days', 'value', round(v_stock_days, 2),
        'parts', jsonb_build_object('avg_stock', v_avg_stock, 'real_cost', v_real, 'days', v_days)),
      jsonb_build_object('code', 'payment_period', 'unit', 'days', 'value', round(v_pmp, 2),
        'parts', jsonb_build_object('purchases', v_purch)),
      jsonb_build_object('code', 'collection_period', 'unit', 'days', 'value', round(coalesce(v_pmc, 0), 2),
        'parts', jsonb_build_object('customers', round((v_cust0 + v_cust1) / 2, 2))),
      jsonb_build_object('code', 'cash_cycle', 'unit', 'days',
        'value', case when v_stock_days is not null and v_pmp is not null then round(v_stock_days + coalesce(v_pmc, 0) - v_pmp, 2) end,
        'parts', jsonb_build_object('stock_days', round(v_stock_days, 2), 'collection_period', round(coalesce(v_pmc, 0), 2),
                                    'payment_period', round(v_pmp, 2))),
      jsonb_build_object('code', 'sales_m2', 'unit', 'eur', 'value', case when v_facts.surface_m2 > 0 then round(v_sales / v_facts.surface_m2, 2) end,
        'parts', jsonb_build_object('sales', v_sales, 'surface_m2', v_facts.surface_m2)),
      jsonb_build_object('code', 'avg_ticket', 'unit', 'eur', 'value', case when v_tickets > 0 then round(v_total / v_tickets, 2) end,
        'parts', jsonb_build_object('sales_with_tax', v_total, 'tickets', v_tickets)),
      jsonb_build_object('code', 'net_margin', 'unit', 'pct', 'value', case when v_sales > 0 then round(v_result / v_sales * 100, 2) end,
        'parts', jsonb_build_object('result', v_result, 'sales', v_sales)),
      jsonb_build_object('code', 'working_capital', 'unit', 'eur', 'value', v_ac - v_pc,
        'parts', jsonb_build_object('current_assets', v_ac, 'current_liabilities', v_pc))));
end $$;

-- 0132 · save_business_facts: { …, template (retail · hotel), rooms, available_nights, occupied_nights }
create or replace function erp.save_business_facts(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := nullif(btrim(p->>'year'), '')::int;
  v_month int := nullif(btrim(p->>'month'), '')::int;
  v_surface numeric := nullif(btrim(p->>'surface_m2'), '')::numeric;
  v_staff numeric := nullif(btrim(p->>'staff'), '')::numeric;
  v_rooms int := nullif(btrim(p->>'rooms'), '')::int;
  v_template text := coalesce(nullif(btrim(p->>'template'), ''), 'retail');
  v_n int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null then raise exception 'Choose the year'; end if;
  if v_month is not null and v_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  if v_surface is not null and v_surface <= 0 then raise exception 'The sales area must be greater than zero'; end if;
  if v_staff is not null and v_staff < 0 then raise exception 'The staff cannot be negative'; end if;
  if v_rooms is not null and v_rooms <= 0 then raise exception 'The hotel needs at least one room'; end if;
  if v_template not in ('retail', 'hotel') then raise exception 'Unknown sector template: %', v_template; end if;
  if v_template = 'hotel' and v_rooms is null then raise exception 'Write the number of rooms of the hotel'; end if;
  insert into erp.business_facts (company_id, year, month, surface_m2, staff, template, rooms, available_nights, occupied_nights)
  select v_company, v_year, m, v_surface, v_staff, v_template, v_rooms,
         nullif(btrim(p->>'available_nights'), '')::int, nullif(btrim(p->>'occupied_nights'), '')::int
  from generate_series(coalesce(v_month, 1), coalesce(v_month, 12)) m
  on conflict (company_id, year, month) do update set surface_m2 = excluded.surface_m2, staff = excluded.staff, template = excluded.template,
    rooms = excluded.rooms, available_nights = excluded.available_nights, occupied_nights = excluded.occupied_nights;
  get diagnostics v_n = row_count;
  return jsonb_build_object('months', v_n);
end $$;

-- 0132 · save_goods_family: la cocina de un hotel vende por la 705 (restauración); AF-135 en el aviso del plazo
create or replace function erp.save_goods_family(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code    text := upper(btrim(p->>'code'));
  v_name    text := btrim(p->>'name');
  v_margin  numeric := nullif(btrim(p->>'target_margin'), '')::numeric;
  v_tax     text := upper(btrim(p->>'tax_code'));
  v_days    int := coalesce(nullif(btrim(p->>'payment_days'), '')::int, 60);
  v_tt      text;
  v_id      uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Family code: up to 8 letters or digits'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the family'; end if;
  if v_margin is null or v_margin < 0 or v_margin >= 100 then raise exception 'The target margin is a percentage from 0 to 99.99'; end if;
  if v_days < 0 or v_days > 60 then
    raise exception 'Payment days from 0 to 60 (Law 3/2004: 60 days at most; Law 7/1996, art. 17.3: 30 days for perishable food)';
  end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  if not exists (select 1 from erp.tax_codes t where t.code = v_tax and t.tax_type = v_tt) then
    raise exception 'Choose a % rate for the family', v_tt;
  end if;
  insert into erp.goods_families (company_id, code, name, name_en, stock_account_id, purchase_account_id, sales_account_id,
                                  variation_account_id, rebate_account_id, target_margin, tax_code, payment_days, sort)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''),
          erp.retail_account(v_company, p->>'stock_account_no', '300', 'Mercaderías · ' || v_name),
          erp.retail_account(v_company, p->>'purchase_account_no', '600', 'Compras · ' || v_name),
          erp.retail_account(v_company, p->>'sales_account_no', case when btrim(p->>'sales_account_no') like '705%' then '705' else '700' end, 'Ventas · ' || v_name),
          erp.retail_account(v_company, p->>'variation_account_no', '610', 'Variación de existencias · ' || v_name),
          case when nullif(btrim(p->>'rebate_account_no'), '') is not null
               then erp.retail_account(v_company, p->>'rebate_account_no', '609', 'Rappels por compras · ' || v_name) end,
          round(v_margin, 2), v_tax, v_days, coalesce(nullif(btrim(p->>'sort'), '')::int, 0))
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en,
    target_margin = excluded.target_margin, tax_code = excluded.tax_code, payment_days = excluded.payment_days,
    sort = excluded.sort, rebate_account_id = coalesce(excluded.rebate_account_id, erp.goods_families.rebate_account_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code);
end $$;

-- 0132 · entry_is_manual: los depósitos, los no-shows, el devengo de noches y el consumo interno son del motor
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
     and not exists (select 1 from erp.cost_months cm where e.id in (cm.close_entry_id, cm.wip_entry_id))   -- v0.72.0 y v0.73.0: costes
     and not exists (select 1 from erp.stock_months sm where sm.entry_id = e.id)   -- v0.81.0: cierre de almacén
     and not exists (select 1 from erp.order_months om where om.entry_id = e.id)   -- v0.82.0: cierre de pedidos
     and not exists (select 1 from erp.asset_operations ao where e.id = any (ao.entry_ids))   -- v0.90.0: permuta y compra de un negocio
     and not exists (select 1 from erp.invoice_fx_revaluations fx where fx.entry_id = e.id)   -- v0.91.0: diferencias de cambio del cierre
     and not exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))   -- v0.92.0: recuento mensual del comercio
     and not exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id))   -- v0.93.0: depósitos y no-shows
     and not exists (select 1 from erp.stay_accruals sa where e.id in (sa.entry_id, sa.reversal_entry_id))   -- v0.93.0: devengo de noches
     and not exists (select 1 from erp.internal_consumptions ic2 where ic2.entry_id = e.id)   -- v0.93.0: consumo interno de cocina
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- 0132 · run_audit_checks: la 438 también la mueven las estancias (depósito, aplicación y no-show)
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
                                                                where il.invoice_id = iv.id and il.advance_invoice_id is not null)))
                       -- v0.93.0: los depósitos de las estancias (cobro, aplicación en la factura y no-show)
                       or exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id))
                       or exists (select 1 from erp.stays st join erp.payments sp on sp.id = st.applied_payment_id where sp.entry_id = e.id)) as module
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

-- 0132 · AF-134: el modelo 347 no lleva los resúmenes de tiques (facturas simplificadas sin destinatario)
CREATE OR REPLACE FUNCTION erp.form_347(p_company uuid, p_year integer)
 RETURNS TABLE(partner_id uuid, partner_name text, vat_registration_no text, op_key text, q1 numeric, q2 numeric, q3 numeric, q4 numeric, total numeric, missing_vat_no boolean)
 LANGUAGE sql
 STABLE
AS $function$
  with x as (
    select i.partner_id, case i.invoice_type when 'purchase' then 'A' else 'B' end as op_key,
           extract(quarter from i.posting_date)::int as q,
           -- importe total de la operación: base + impuesto repercutido + recargo (en la ISP el proveedor no repercute)
           sum(t.tax_base + case when c.rate_category in ('reverse_charge', 'intra_eu_acquisition') then 0 else t.tax_amount end
               + t.surcharge_amount) as amount
    from erp.invoices i
    join erp.invoice_tax_lines t on t.invoice_id = i.id
    join erp.tax_codes c on c.code = t.tax_code
    join erp.business_partners bp on bp.id = i.partner_id
    where i.company_id = p_company and i.posting_date between make_date(p_year, 1, 1) and make_date(p_year, 12, 31)
      and i.withholding_amount = 0                                   -- con retención: van en el 190 / 180
      and i.document_kind <> 'daily_summary'                         -- 0132 · AF-134: los resúmenes de tiques no son operaciones con un tercero identificado
      and bp.tax_territory in ('mainland', 'canary_islands', 'ceuta_melilla')
      and c.rate_category not in ('intra_eu', 'intra_eu_acquisition', 'export')
    group by 1, 2, 3
  )
  select x.partner_id, bp.name, bp.vat_registration_no, x.op_key,
         coalesce(sum(x.amount) filter (where x.q = 1), 0), coalesce(sum(x.amount) filter (where x.q = 2), 0),
         coalesce(sum(x.amount) filter (where x.q = 3), 0), coalesce(sum(x.amount) filter (where x.q = 4), 0),
         sum(x.amount), bp.vat_registration_no is null or btrim(bp.vat_registration_no) = ''
  from x join erp.business_partners bp on bp.id = x.partner_id
  group by x.partner_id, bp.name, bp.vat_registration_no, x.op_key
  having abs(sum(x.amount)) > 3005.06                                -- «superior a 3.005,06 €» (art. 33.1)
  order by x.op_key desc, bp.name;
$function$
;

-- ---------------------------------------------------------------------
-- 8) El caso «Hotel Cardón Azul, S. L. (ficticio)»: 4 estrellas, 100 habitaciones, Tenerife Sur, año 2026
-- ---------------------------------------------------------------------
--   Enero exacto (§3.1 del diseño): 3.100 noches disponibles y 2.635 ocupadas (85 %): turoperador todo incluido 1.240 a
--   180 neto, directo con desayuno 930 a 140 y agencia online solo alojamiento 465 a 130, más 18.000 de bar y restaurante.
--   Ingresos 431.850 (alojamiento 292.394,02 y alimentos y bebidas 139.455,98). Una estancia directa cruza el mes (del
--   29-01 al 03-02: 420 devengados en enero) y dos clientes no se presentan (252 a la 759). GOP 166.557,21 y resultado
--   115.809,21.
--   Febrero a diciembre (§3.2): ocupación 85·88·86·80·70·72·82·85·75·80·84·88 %; el turoperador y la agencia online, en
--   la proporción de enero; el directo, el resto. El bar, 18.000 × noches / 2.635. En julio el buffet se descontrola: el
--   coste de lo vendido en alimentos y bebidas sube al 36 % (el recuento lo descubre como merma desconocida).
--   Las estancias del caso son bloques de habitaciones (lo que necesita la contabilidad, no un programa de recepción).
--   En «hasta el cierre», el consumo interno de cocina de diciembre y el IGIC del 4.º trimestre los haces tú.
insert into erp.cases (key, sort, title, title_en, description, description_en, tax_territory, legal_form, year, company_name) values
('cardon_azul', 50, 'Hotel Cardón Azul, S. L. (ficticio) · un hotel por dentro',
 'Hotel Cardón Azul, S. L. (fictitious) · a hotel from the inside',
 'Hotel de 4 estrellas en Tenerife Sur (IGIC), 100 habitaciones, año 2026. Vende noches, y una noche que no se vende se pierde. Cada cliente llega por un canal: el turoperador paga poco pero llena, la agencia online cobra comisión y el cliente directo es el más rentable. El todo incluido se reparte entre alojamiento y comida, y el hotel se mira por departamentos hasta el GOP. Enero sale exacto; de febrero a diciembre, con la temporada. En julio el buffet se descontrola. En «hasta el cierre», el consumo interno de cocina de diciembre y el IGIC del 4.º trimestre los haces tú.',
 'A 4-star hotel in the south of Tenerife (IGIC), 100 rooms, year 2026. It sells nights, and a night not sold is lost. Each guest comes through a channel: the tour operator pays little but fills the hotel, the online agency charges a fee and the direct guest is the most profitable. All inclusive is split between room and food, and the hotel is read by departments down to the GOP. January is exact; February to December follow the season. In July the buffet gets out of control. In «until closing», you post the December kitchen consumption and the 4th quarter IGIC.',
 'canary_islands', 'sl', 2026, 'Hotel Cardón Azul, S. L. (ficticio)')
on conflict (key) do update set sort = excluded.sort, title = excluded.title, title_en = excluded.title_en, description = excluded.description,
  description_en = excluded.description_en, tax_territory = excluded.tax_territory, legal_form = excluded.legal_form, year = excluded.year,
  company_name = excluded.company_name;

delete from erp.case_steps where case_key = 'cardon_azul';
insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('cardon_azul', 1, 'year', '1 de enero', '1 January', 'Balance de apertura', 'Opening balance sheet',
 '211, 215, 30x y 572 a 281, 438, 170, 100 y 113', 'El hotel ya funciona: edificio de 4.000.000 e instalaciones de 1.800.000 (con su amortización), 300.000 en el banco, un préstamo de 1.600.000 y 20.000 de depósitos de reservas de enero cobrados en diciembre (438).',
 'The hotel is already running: a building of 4,000,000 and fittings of 1,800,000 (with their depreciation), 300,000 in the bank, a loan of 1,600,000 and 20,000 of January booking deposits collected in December (438).', 'entries', null),
('cardon_azul', 2, 'year', 'Antes de abrir', 'Before opening', 'Departamentos, paquetes y cocina', 'Departments, bundles and kitchen',
 'Sin asiento', 'Siete departamentos: Habitaciones y Alimentos y bebidas (operativos); Administración, Comercial, Mantenimiento y Energía (no distribuidos); y lo que va por debajo del GOP. Tres paquetes: todo incluido (130 + 100), alojamiento y desayuno (130 + 30) y solo alojamiento (130).',
 'Seven departments: Rooms and Food and beverage (operating); Administration, Sales, Maintenance and Energy (undistributed); and what goes below the GOP. Three bundles: all inclusive (130 + 100), bed and breakfast (130 + 30) and room only (130).', 'hotel_bundles', null),
('cardon_azul', 3, 'year', 'Día 15', 'Day 15', 'Reservas con depósito', 'Bookings with a deposit',
 '572 a 438 · 25.000', 'El cliente directo paga un depósito al reservar. Aún no hay servicio: es un anticipo (438). Cada mes entran 25.000 de depósitos para el mes siguiente.',
 'The direct guest pays a deposit when booking. There is no service yet: it is an advance (438). Every month 25,000 of deposits come in for the next month.', 'hotel_stays', null),
('cardon_azul', 4, 'year', 'Fin de mes', 'Month end', 'Turoperador: una factura al mes', 'Tour operator: one invoice a month',
 '430 a 705 y 477 · enero 223.200 + IGIC', '1.240 noches a 180 netos, todo incluido. El precio se reparte por precios independientes: alojamiento 130/230 (126.156,52) y comida 100/230 (97.043,48). Cobra a 60 días.',
 '1,240 nights at 180 net, all inclusive. The price is split by standalone prices: room 130/230 (126,156.52) and food 100/230 (97,043.48). It pays at 60 days.', 'hotel_stays', null),
('cardon_azul', 5, 'year', 'Al salir', 'At check-out', 'Cliente directo: el depósito se descuenta', 'Direct guest: the deposit is deducted',
 '438 y 572 a 430 · 430 a 705 y 477', 'La factura de salida lleva alojamiento (113,75 por noche) y desayuno (26,25). El depósito de la 438 se aplica como cobro y el resto se paga con tarjeta.',
 'The check-out invoice carries room (113.75 per night) and breakfast (26.25). The deposit in 438 is applied as a collection and the rest is paid by card.', 'hotel_stays', null),
('cardon_azul', 6, 'year', 'Al salir y a fin de mes', 'At check-out and month end', 'Agencia online: cobro y comisión', 'Online agency: collection and fee',
 '572 a 430 · 623 y 472 a 410', 'El cliente de la agencia paga en el hotel al salir (465 noches a 130). La agencia factura su comisión del 18 % cada mes: 10.881,00 a la 623.',
 'The agency guest pays at the hotel at check-out (465 nights at 130). The agency invoices its 18 % fee every month: 10,881.00 to 623.', 'invoices', null),
('cardon_azul', 7, 'year', '10 y 20 de enero', '10 and 20 January', 'Dos clientes no se presentan', 'Two guests do not show up',
 '438 a 759 · 252', 'Cada uno había dejado el 30 % de 3 noches (126). El hotel se queda el depósito: es una indemnización, no una venta, y no lleva IGIC.',
 'Each had paid 30 % of 3 nights (126). The hotel keeps the deposit: it is compensation, not a sale, and carries no IGIC.', 'hotel_stays', null),
('cardon_azul', 8, 'year', '31 de enero', '31 January', 'Una estancia que cruza el mes', 'A stay across the month end',
 '4309 a 705 · 420', 'Del 29-01 al 03-02: 3 noches se duermen en enero. Son ingreso de enero aunque se facturen al salir: 341,25 de alojamiento y 78,75 de desayuno. Al facturar el 03-02, el devengo se revierte.',
 'From 29-01 to 03-02: 3 nights are slept in January. They are January income even if invoiced at check-out: 341.25 of room and 78.75 of breakfast. When invoiced on 03-02, the accrual is reversed.', 'hotel_stays', null),
('cardon_azul', 9, 'year', 'Cada día', 'Every day', 'Bar y restaurante: la caja del día', 'Bar and restaurant: the daily till',
 '572 a 705 y 477', 'Lo que se cobra en el bar y el restaurante a quien no tiene todo incluido. Un asiento por día, no uno por tique: el tique es una factura simplificada. En enero, 18.000.',
 'What the bar and restaurant collect from guests without all inclusive. One entry a day, not one per ticket: the ticket is a simplified invoice. In January, 18,000.', 'retail_cash', null),
('cardon_azul', 10, 'year', 'Fin de mes', 'Month end', 'Servicios, energía, seguros y tributos', 'Services, energy, insurance and taxes',
 '629, 602, 627, 622, 628, 625 y 631 a 410 y 572', 'Lavandería 6.000, amenities 1 € por noche ocupada, menaje 2.000, administración 4.000, publicidad 6.000, materiales 5.000, energía 22.000, seguros 2.000 y tributos 1.000. Cada subcuenta va a su departamento.',
 'Laundry 6,000, amenities €1 per occupied night, tableware 2,000, administration 4,000, advertising 6,000, materials 5,000, energy 22,000, insurance 2,000 and local taxes 1,000. Each subaccount goes to its department.', 'invoices', null),
('cardon_azul', 11, 'year', 'Fin de mes', 'Month end', 'La nómina, por departamentos', 'Payroll, by department',
 '640 y 642 de cada departamento a 4751, 476 y 465 · 157.000', 'El personal es el gran coste del hotel: más de un tercio de los ingresos. Cada departamento tiene su subcuenta de sueldos y de Seguridad Social.',
 'Staff is the big cost of a hotel: more than a third of revenue. Each department has its own wages and social security subaccount.', 'entries', null),
('cardon_azul', 12, 'year', 'Fin de mes', 'Month end', 'Comidas de personal e invitaciones', 'Staff meals and invitations',
 '649 de cada departamento y 627 a 600 · 7.940', 'La plantilla come en el hotel: 4 € por persona y día, a la 649 de su departamento. Las invitaciones a clientes, 500 a la 627 (Comercial). Salen de la compra de cocina al coste.',
 'Staff eat at the hotel: €4 per person and day, to 649 of their department. Guest invitations, 500 to 627 (Sales). They come out of the kitchen purchases at cost.', 'hotel_departments', null),
('cardon_azul', 13, 'year', 'Fin de mes', 'Month end', 'Compras de cocina y recuento', 'Kitchen purchases and count',
 '600 y 472 a 400 · recuento sin variación', 'La cocina compra lo que consume (las existencias no varían): en enero, 49.776,79. El coste de lo vendido es el 30 % de los ingresos de alimentos y bebidas: 41.836,79.',
 'The kitchen buys what it uses (stock does not change): in January, 49,776.79. The cost of sales is 30 % of food and beverage revenue: 41,836.79.', 'retail_count', null),
('cardon_azul', 14, 'year', 'Fin de mes', 'Month end', 'Amortización e intereses', 'Depreciation and interest',
 '681 a 281 · 40.000 · 662 a 572 · 8.000', 'Van por debajo del GOP: el director del hotel no los controla día a día. El GOP mide la gestión; el resultado, también la inversión y la deuda.',
 'They go below the GOP: the hotel manager does not control them day to day. The GOP measures management; the result also measures investment and debt.', 'hotel_departments', null),
('cardon_azul', 15, 'year', 'Cada trimestre', 'Every quarter', 'Liquidación del IGIC', 'IGIC settlement',
 '477 a 472 y 4750', 'Alojamiento y restauración llevan IGIC al 7 %. En el laboratorio se devenga al facturar (pendiente de validar: lo dormido y no facturado y el turoperador extranjero).',
 'Rooms and restaurant carry 7 % IGIC. In the lab it accrues on invoicing (to be validated: nights slept and not invoiced, and the foreign tour operator).', 'settlement', null),
('cardon_azul', 16, 'year', 'Julio', 'July', 'El buffet se descontrola', 'The buffet gets out of control',
 '600 a 400 · merma desconocida 8.070,66', 'El coste de lo vendido sube del 30 % al 36 %. Alimentos y bebidas gana 10.863,01 en vez de 18.933,67 (−43 %). ¿Cuánto nos cuesta de verdad cada pensión de todo incluido?',
 'The cost of sales goes from 30 % to 36 %. Food and beverage earns 10,863.01 instead of 18,933.67 (−43 %). How much does each all-inclusive guest really cost us?', 'retail_margin', null),
('cardon_azul', 17, 'closing', '31 de diciembre', '31 December', 'Consumo interno de diciembre', 'December internal consumption',
 '649 y 627 a 600', 'El último consumo interno del año. En «hasta el cierre» lo haces tú, desde «Cuenta por departamentos»: 4 € por persona y día (60 personas, 31 días) y 500 de invitaciones. Después, liquida el IGIC del 4.º trimestre.',
 'The last internal consumption of the year. In «until closing» you post it, from «Departmental P&L»: €4 per person and day (60 people, 31 days) and 500 of invitations. Then settle the IGIC of the 4th quarter.', 'hotel_departments', null);

-- Los datos fijos del caso (interna)
create or replace function erp.hotel_case_data()
returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'occupancy', jsonb_build_array(85, 88, 86, 80, 70, 72, 82, 85, 75, 80, 84, 88),
    'fb_cost_pct', jsonb_build_array(30, 30, 30, 30, 30, 30, 36, 30, 30, 30, 30, 30),   -- julio: el buffet se descontrola
    'dept',     jsonb_build_array('HAB', 'AYB', 'ADM', 'COM', 'MAN'),
    'staff',    jsonb_build_array(22, 26, 5, 3, 4),
    'personal', jsonb_build_array(55000, 70000, 14000, 8000, 10000),   -- con la Seguridad Social de la empresa (24 % del total)
    'rooms', 100, 'to_nights', 1240, 'ota_nights', 465, 'base_nights', 2635, 'bar', 18000,
    'price_to', 180, 'price_direct', 140, 'price_ota', 130, 'ota_fee_pct', 18, 'meal', 4, 'invitations', 500,
    'deposits_next', 25000);
$$;
revoke all on function erp.hotel_case_data() from public, anon, authenticated;

-- Las noches de un mes del caso (interna): { days, available, total, tour_operator, online_agency, direct }
create or replace function erp.hotel_case_nights(p_year int, p_month int)
returns jsonb language sql immutable as $$
  select erp.hotel_month_nights((k->>'rooms')::int, extract(day from (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day'))::int,
           (k->'occupancy'->>(p_month - 1))::numeric, (k->>'to_nights')::numeric / (k->>'base_nights')::numeric,
           (k->>'ota_nights')::numeric / (k->>'base_nights')::numeric)
         || jsonb_build_object('days', extract(day from (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day'))::int)
  from (select erp.hotel_case_data() as k) x;
$$;
revoke all on function erp.hotel_case_nights(int, int) from public, anon, authenticated;

-- Los bloques de habitaciones de un segmento en un mes (interna): A = habitaciones todo el mes; B = una habitación el resto
create or replace function erp.hotel_case_blocks(e uuid, p_from date, p_days int, p_seg text, p_prefix text, p_partner uuid,
                                                 p_bundle text, p_price numeric, p_nights int, p_with_a boolean)
returns void language plpgsql security definer set search_path = erp, public as $$
begin
  if p_with_a and p_nights / p_days > 0 then
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', p_prefix || '-' || to_char(p_from, 'YYMM') || '-1', 'segment', p_seg,
      'bundle', p_bundle, 'partner_id', p_partner, 'check_in', p_from, 'check_out', p_from + p_days, 'rooms', p_nights / p_days, 'price', p_price));
  end if;
  if p_nights % p_days > 0 then
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', p_prefix || '-' || to_char(p_from, 'YYMM') || '-2', 'segment', p_seg,
      'bundle', p_bundle, 'partner_id', p_partner, 'check_in', p_from, 'check_out', p_from + p_nights % p_days, 'rooms', 1, 'price', p_price));
  end if;
end $$;
revoke all on function erp.hotel_case_blocks(uuid, date, int, text, text, uuid, text, numeric, int, boolean) from public, anon, authenticated;

-- Un mes del caso, día a día
create or replace function erp.hotel_case_month(e uuid, m int, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  k jsonb := erp.hotel_case_data(); nn jsonb; nx jsonb; v_from date; v_to date; v_days int; v_next date;
  n_to int; n_ota int; n_dir int; n_tot int; v_dir_next int;
  to_p uuid; dir_p uuid; ota_p uuid; agency uuid; food uuid; services uuid; power uuid; insurer uuid;
  d date; v_mk int; r record; v_ids uuid[]; v_bar numeric; v_bar_day numeric; v_day int := 0; v_fb numeric; v_cons numeric;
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
        'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount', r.total_amount))));
      v_mk := erp.retail_case_mark(e, case r.invoice_type when 'sale' then 4 else 13 end, v_mk);
    end loop;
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
  select array_agg(s.id order by s.code) into v_ids from erp.stays s
  where s.company_id = e and s.partner_id = to_p and s.status in ('reserved', 'in_house') and s.check_out <= v_next;
  if v_ids is not null then
    perform erp.stay_checkout(jsonb_build_object('stay_ids', to_jsonb(v_ids), 'date', v_to, 'collect', false));
    v_mk := erp.retail_case_mark(e, 4, v_mk);
  end if;
  -- 8. Lo dormido y no facturado (la estancia que cruza enero)
  perform erp.stay_month_end(e, 2026, m);
  v_mk := erp.retail_case_mark(e, 8, v_mk);
  -- 6. La comisión de la agencia online (18 % de lo vendido por ella en el mes)
  f := erp.case_invoice(e, 'purchase', agency, v_to, 'COM-' || to_char(v_to, 'MM'), 'Comisión de la agencia online',
         jsonb_build_array(jsonb_build_object('account_no', '62300001',
           'amount', round(n_ota * (k->>'price_ota')::numeric * (k->>'ota_fee_pct')::numeric / 100, 2), 'tax_code', 'IGIC7')));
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
end $$;
revoke all on function erp.hotel_case_month(uuid, int, text) from public, anon, authenticated;

-- El cargador (lo llama erp.load_case): la preparación, la apertura y enero. Febrero a diciembre, con erp.case_continue.
create or replace function erp.hotel_case_cardon(e uuid, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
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
  perform erp.create_partner(e, 'creditor', 'Agencia Online Ficticia de Reservas SL', 'B38221016');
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
end $$;
revoke all on function erp.hotel_case_cardon(uuid, text) from public, anon;
grant execute on function erp.hotel_case_cardon(uuid, text) to authenticated;

-- 0132 · load_case: el hotel tiene su cargador
CREATE OR REPLACE FUNCTION erp.load_case(p_company uuid, p_case text DEFAULT 'taller_atlantico'::text, p_mode text DEFAULT 'full'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
AS $function$
declare
  e uuid := p_company; v_case erp.cases; v_co erp.companies; c text; q int;
  prov uuid; maq uuid; notaria uuid; aseso uuid; cli uuid; dud uuid;
  f uuid; f_dud uuid; f_maq uuid; a uuid; g uuid; v_ret uuid; v_pay date; v_due numeric;
  v_sales numeric[] := array[23000, 55000, 20000, 20000];
  v_purchases numeric[] := array[10000, 10000, 10000, 15000];
  v_end date[] := array['2026-03-31', '2026-06-30', '2026-09-30', '2026-12-31']::date[];
begin
  select * into v_case from erp.cases where key = p_case;
  if not found then raise exception 'Unknown case: %', p_case; end if;
  if p_mode is null or p_mode not in ('full', 'until_closing') then raise exception 'Invalid case mode: %', p_mode; end if;
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  select * into v_co from erp.companies where id = e;
  if v_co.tax_territory <> v_case.tax_territory then
    raise exception 'This case needs a company in the Canary Islands (IGIC)';
  end if;
  if v_co.legal_form <> v_case.legal_form then raise exception 'This case needs a limited company (SL)'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;

  -- v0.93.0 · el hotel (Hotel Cardón Azul) tiene su propio cargador, por meses como el supermercado
  if p_case = 'cardon_azul' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'services' where id = e;
    perform erp.hotel_case_cardon(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
  end if;

  -- v0.92.0 · el supermercado (Autoservicio Tajinaste Rojo) tiene su propio cargador
  if p_case = 'tajinaste_rojo' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'retail' where id = e;
    perform erp.retail_case_tajinaste(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
  end if;

  -- v0.82.0 · el caso de costes por pedidos (Imprenta Tabaiba Azul) tiene su propio cargador
  if p_case = 'imprenta_tabaiba' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'manufacturing' where id = e;
    perform erp.order_case_tabaiba(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'));
  end if;

  -- v0.72.0 · el caso de costes (Salsas Laurisilva) tiene su propio cargador
  if p_case = 'salsas_laurisilva' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'manufacturing' where id = e;
    perform erp.cost_case_salsas(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'));
  end if;

  -- Preparación: ejercicios, impuestos, retenciones, cuentas y terceros
  perform erp.create_fiscal_year(e, y) from generate_series(2026, 2027) y
  where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = y);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '60000001:Compras de mercaderías', '70000001:Ventas de mercaderías',
    '62300001:Asesoría', '62500001:Primas de seguros', '11300001:Reservas voluntarias', '21300001:Maquinaria', '30000001:Mercaderías'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  select partner_id into prov    from erp.create_partner(e, 'vendor',   'Recambios Canarios SL',  'B12345674');
  select partner_id into maq     from erp.create_partner(e, 'vendor',   'Maquinaria Atlántica SL', 'B87654323');
  select partner_id into notaria from erp.create_partner(e, 'creditor', 'Notaría Ejemplo SL',     'A58818501');
  select partner_id into aseso   from erp.create_partner(e, 'creditor', 'Asesoría Martín',        '12345678Z');
  select partner_id into cli     from erp.create_partner(e, 'customer', 'Cliente General SL',     'B11111119');
  select partner_id into dud     from erp.create_partner(e, 'customer', 'Cliente Dudoso SL',      'B76543214');

  -- 1. Constitución (Operaciones societarias)
  perform erp.equity_incorporation(jsonb_build_object('company_id', e, 'date', '2026-01-02', 'capital', 60000, 'bank_account_no', '57200001'));
  perform erp.case_mark(e, 1);
  -- 2. Notaría y registro, a reservas (NRV 9.ª), pagados en el acto (Facturas · Cobros y pagos)
  f := erp.case_invoice(e, 'purchase', notaria, '2026-01-05', 'N-1', 'Notaría y registro de la constitución',
         '[{"account_no": "11300001", "amount": 1000, "tax_code": "IGIC7"}]');
  perform erp.case_payment(e, 'payment', notaria, '2026-01-05', f);
  perform erp.case_mark(e, 2);
  -- 6. La máquina, su ficha y su pago (Facturas · Inmovilizado · Cobros y pagos)
  f_maq := erp.case_invoice(e, 'purchase', maq, '2026-04-01', 'M-1', 'Máquina de diagnosis',
             '[{"account_no": "21300001", "amount": 40000, "tax_code": "IGIC7"}]');
  select asset_id into a from erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Máquina de diagnosis',
    'asset_account_no', '21300001', 'cost', 40000, 'useful_life_months', 120, 'start_date', '2026-04-01',
    'acquisition_date', '2026-04-01', 'invoice_id', f_maq));
  perform erp.case_payment(e, 'payment', maq, '2026-04-15', f_maq);
  perform erp.case_mark(e, 6);
  -- 7. Subvención de capital del 40 % de la máquina, cobrada el 30/06 (Subvenciones)
  g := (erp.grant_create(jsonb_build_object('company_id', e, 'kind', 'capital', 'description', 'Subvención para la máquina de diagnosis',
         'grantor', 'Gobierno de Canarias', 'amount', 16000, 'date', '2026-04-15', 'asset_id', a))->>'grant_id')::uuid;
  perform erp.grant_collect(jsonb_build_object('grant_id', g, 'date', '2026-06-30'));
  perform erp.case_mark(e, 7);
  -- 8. Préstamo de 30.000 al 5 %, tres cuotas anuales (Financiación)
  perform erp.loan_create(jsonb_build_object('company_id', e, 'description', 'Préstamo para circulante', 'lender', 'Banco Atlántico',
    'principal', 30000, 'rate', 5, 'periods', 3, 'frequency', 1, 'start_date', '2026-07-01'));
  perform erp.case_mark(e, 8);
  -- 9. Seguro anual, exento, pagado (Nuevo asiento)
  perform erp.case_entry(e, '2026-10-01', 'Seguro anual del taller', '[["62500001", 1200, 0], ["57200001", 0, 1200]]');
  perform erp.case_mark(e, 9);
  -- 3, 4, 5 y 10. Cada trimestre: compras, ventas, asesoría, liquidación del IGIC y retenciones
  for q in 1..4 loop
    f := erp.case_invoice(e, 'purchase', prov, v_end[q] - 45, 'C-' || q, 'Compra de recambios',
           jsonb_build_array(jsonb_build_object('account_no', '60000001', 'amount', v_purchases[q], 'tax_code', 'IGIC7')));
    if q < 4 then perform erp.case_payment(e, 'payment', prov, v_end[q] - 30, f); end if;
    perform erp.case_mark(e, 4);
    f := erp.case_invoice(e, 'sale', cli, v_end[q] - 40, null, 'Venta de recambios',
           jsonb_build_array(jsonb_build_object('account_no', '70000001', 'amount', v_sales[q], 'tax_code', 'IGIC7')));
    if q < 4 then perform erp.case_payment(e, 'collection', cli, v_end[q] - 10, f); end if;
    if q = 1 then   -- la venta dudosa del 15/03, que no se cobra
      f_dud := erp.case_invoice(e, 'sale', dud, '2026-03-15', null, 'Venta de recambios',
                 '[{"account_no": "70000001", "amount": 2000, "tax_code": "IGIC7"}]');
    end if;
    perform erp.case_mark(e, 5);
    f := erp.case_invoice(e, 'purchase', aseso, v_end[q], 'A-' || q, 'Asesoría del trimestre',
           '[{"account_no": "62300001", "amount": 600, "tax_code": "IGIC7"}]', 'IRPF15');
    if q < 4 then perform erp.case_payment(e, 'payment', aseso, v_end[q], f); end if;
    perform erp.case_mark(e, 3);
    perform erp.post_tax_settlement(e, 'IGIC', 2026, q);
    if q < 4 then   -- los modelos 420 y 111 se pagan el día 20 del mes siguiente; los del 4T, en enero
      v_pay := v_end[q] + 20;
      v_due := erp.case_balance(e, '4750', v_pay);
      perform erp.case_entry(e, v_pay, 'Pago del modelo 420 · ' || q || 'T',
        jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      perform erp.case_entry(e, v_pay, 'Pago del modelo 111 · ' || q || 'T', '[["4751", 90, 0], ["57200001", 0, 90]]');
    end if;
    perform erp.case_mark(e, 10);
  end loop;

  -- 11 a 19. El cierre del 31/12/2026 (en el modo «hasta el cierre», lo hace quien estudia)
  if p_mode = 'full' then
    perform erp.post_depreciation(e, '2026-12-31');                    perform erp.case_mark(e, 11);   -- Inmovilizado
    perform erp.grant_year_end(e, '2026-12-31');                       perform erp.case_mark(e, 12);   -- Subvenciones
    perform erp.loan_year_end(e, '2026-12-31');                        perform erp.case_mark(e, 13);   -- Financiación (13 y 14)
    perform erp.create_accrual(jsonb_build_object('company_id', e, 'kind', 'prepaid_expense', 'description', 'Seguro anual del taller',
      'pl_account_no', '62500001', 'cutoff_date', '2026-12-31', 'total_amount', 1200, 'coverage_start', '2026-10-01',
      'coverage_months', 12));                                        perform erp.case_mark(e, 15);   -- Ajustes de cierre
    perform erp.impair_receivable(jsonb_build_object('invoice_id', f_dud, 'impair_date', '2026-12-31'));   perform erp.case_mark(e, 16);
    perform erp.post_inventory(jsonb_build_object('company_id', e, 'count_date', '2026-12-31',
      'lines', '[{"account_no": "30000001", "final_value": 8000}]'::jsonb));                               perform erp.case_mark(e, 17);
    v_ret := erp.corporate_tax_prepare(e, 2026);                       -- Impuesto sobre Sociedades
    perform erp.corporate_tax_settings(v_ret, 'new_entity', false);
    perform erp.corporate_tax_calc(e, 2026);
    perform erp.corporate_tax_post(e, 2026);                           perform erp.case_mark(e, 18);
    perform erp.close_fiscal_year(e, 2026, true);                      perform erp.case_mark(e, 19);   -- Cierre del ejercicio
  end if;

  update erp.companies set case_key = p_case, case_mode = p_mode where id = e;
  return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'));
end $function$
;

-- 0132 · case_continue: el hotel también se carga por meses
create or replace function erp.case_continue(p_company uuid, p_months int default 1)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare l erp.case_loads; i int := 0;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  select * into l from erp.case_loads where company_id = p_company;
  if not found then raise exception 'This company has no case being loaded'; end if;
  while l.next_month <= l.last_month and i < greatest(coalesce(p_months, 1), 1) loop
    if l.case_key = 'tajinaste_rojo' then perform erp.retail_case_month(p_company, l.next_month, l.mode);
    elsif l.case_key = 'cardon_azul' then perform erp.hotel_case_month(p_company, l.next_month, l.mode);   -- v0.93.0
    else raise exception 'Case % does not load by months', l.case_key; end if;
    l.next_month := l.next_month + 1; i := i + 1;
  end loop;
  update erp.case_loads set next_month = l.next_month, updated_at = now() where company_id = p_company;
  return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
    'left', greatest(l.last_month - l.next_month + 1, 0), 'done', l.next_month > l.last_month,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
end $$;

-- ---------------------------------------------------------------------
-- 9) AF-135 · El plazo de 30 días de los perecederos es el del art. 17.3 de la Ley 7/1996 (comercio minorista)
-- ---------------------------------------------------------------------
update erp.case_steps set
  why = 'Los perecederos se pagan a 30 días (art. 17.3 de la Ley 7/1996, de Ordenación del Comercio Minorista) y el resto a 60 (Ley 3/2004). La tienda cobra hoy y paga dentro de un mes o dos: los proveedores le financian el negocio.',
  why_en = 'Perishables are paid at 30 days (art. 17.3 of Law 7/1996 on Retail Trade) and the rest at 60 (Law 3/2004). The shop collects today and pays in one or two months: suppliers finance the business.'
where case_key = 'tajinaste_rojo' and n = 7;
