-- =====================================================================
-- 0121 · v0.82.0 · COSTES VIII: costes por pedidos en una imprenta (ADR 0093)
-- ---------------------------------------------------------------------
-- Diseño v0.82.0 (17-12-2026). Las salsas se fabrican por procesos (todo igual, en serie); una imprenta trabaja por
-- pedidos (cada encargo es distinto). Criterios de Control (AF-106): Resolución ICAC 14-04-2015 (BOE-A-2015-4394),
-- normas 2.ª, 4.ª y 6.ª.
--   · Hoja de costes del pedido: material de los vales al pedido (menos devoluciones, valorados con el almacén de la
--     0120), mano de obra directa (horas del pedido × coste de la hora del mes = MO directa real / horas directas) y
--     costes indirectos aplicados (horas de máquina × tasa predeterminada). Sin costes comerciales ni de administración
--     (norma 4.ª): el margen por pedido es analítico.
--   · Tasa predeterminada anual = costes indirectos de fabricación presupuestados / actividad a capacidad normal
--     (normas 2.ª.1 y 4.ª.5). Se fija antes de empezar el año, se guarda en parte fija y parte variable, y no cambia con
--     pedidos ya cargados.
--   · Cierre del mes: subactividad = indirectos fijos reales × (1 − actividad real / normal), a gasto (norma 4.ª.2.b);
--     resto = reales − subactividad − aplicados. Criterio del ERP: si el resto es como mucho el 5 % de lo aplicado,
--     va al coste de ventas; si es mayor, se reparte entre los pedidos del mes en proporción a lo aplicado. La
--     producción en curso nunca queda por encima del coste real (norma 2.ª.4): si se aplicó de más, la parte del curso
--     siempre se le quita.
--   · Pedido sin terminar al cierre: 330 D / 710 H por su coste acumulado (terminado y sin entregar: 350 / 712). El
--     cierre del mes siguiente revierte las existencias del anterior y recoge las nuevas.
--   · Ingreso (NRV 14.ª): el cliente paga a la entrega, sin derecho de cobro por lo hecho antes; un pedido con derecho
--     de cobro por grado de avance no se admite en esta versión.
--   · Contabilidad dual (como Salsas): el coste vive en estas tablas y cuadra con el grupo 6; el cierre solo
--     contabiliza la 33 / 710 (y la 35 / 712).
--   · Tablas: work_orders, order_hours, overhead_rates, order_month_costs, order_months y order_adjustments; el
--     order_id de stock_moves (0120) pasa a ser clave del pedido.
--   · Caso nuevo «Imprenta Tabaiba Azul, S. L. (ficticia)», mayo de 2026 (§3 del diseño).
--   · Correcciones de Control sobre la v0.81: AF-102 (el impuesto no deducible entra en el kárdex) y AF-105 (con el
--     almacén activo, el inventario del cierre no toca la 31 / 32).
-- Pruebas: fase 105 (nueva) y fase 104 (AF-102 y AF-105). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.work_orders (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies (id) on delete cascade,
  code             text not null check (code ~ '^[0-9A-Z-]{1,12}$'),
  description      text not null check (length(btrim(description)) between 1 and 120),
  description_en   text check (length(description_en) <= 120),
  partner_id       uuid references erp.business_partners (id) on delete cascade,     -- el cliente
  center_id        uuid references erp.cost_centers (id) on delete cascade,          -- el taller donde se hace
  price            numeric(14, 2) check (price >= 0),                                -- precio pactado, sin impuestos
  progress_billing boolean not null default false,       -- NRV 14.ª: ¿derecho de cobro por lo hecho? (no se admite aún)
  status           text not null default 'open' check (status in ('open', 'finished', 'delivered')),
  start_date       date not null,
  finish_date      date,
  delivery_date    date,
  invoice_id       uuid references erp.invoices (id) on delete cascade,               -- la factura de la entrega
  created_by       uuid default auth.uid(),
  created_at       timestamptz not null default now(),
  unique (company_id, code),
  check (not progress_billing),
  check ((status = 'open') = (finish_date is null)),
  check ((status = 'delivered') = (delivery_date is not null)),
  check (finish_date is null or finish_date >= start_date),
  check (delivery_date is null or delivery_date >= finish_date)
);
comment on table erp.work_orders is 'Job orders (each order is different): customer, agreed price and status (open, finished, delivered). Revenue at delivery (NRV 14)';

create table if not exists erp.order_hours (
  id             uuid primary key default gen_random_uuid(),
  company_id     uuid not null references erp.companies (id) on delete cascade,
  order_id       uuid not null references erp.work_orders (id) on delete cascade,
  work_date      date not null,
  labour_hours   numeric(10, 2) not null default 0 check (labour_hours >= 0),      -- horas de mano de obra directa
  machine_hours  numeric(10, 2) not null default 0 check (machine_hours >= 0),     -- horas de máquina (la base de la tasa)
  note           text check (length(note) <= 200),
  created_by     uuid default auth.uid(),
  created_at     timestamptz not null default now(),
  check (labour_hours + machine_hours > 0)
);
comment on table erp.order_hours is 'Direct labour hours and machine hours of each order and day';

create table if not exists erp.overhead_rates (
  company_id       uuid not null references erp.companies (id) on delete cascade,
  year             int  not null,
  budget_fixed     numeric(14, 2) not null check (budget_fixed >= 0),       -- indirectos fijos presupuestados del año
  budget_variable  numeric(14, 2) not null check (budget_variable >= 0),    -- indirectos variables presupuestados
  normal_hours     numeric(12, 2) not null check (normal_hours > 0),        -- horas de máquina a capacidad normal (año)
  rate_fixed       numeric(18, 6) generated always as (round(budget_fixed / normal_hours, 6)) stored,
  rate_variable    numeric(18, 6) generated always as (round(budget_variable / normal_hours, 6)) stored,
  rate             numeric(18, 6) generated always as (round((budget_fixed + budget_variable) / normal_hours, 6)) stored,
  updated_at       timestamptz not null default now(),
  primary key (company_id, year)
);
comment on table erp.overhead_rates is 'Predetermined overhead rate of a year: budgeted manufacturing overhead / machine hours at normal capacity, split into fixed and variable';

create table if not exists erp.order_month_costs (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  year         int  not null,
  month        int  not null check (month between 1 and 12),
  concept      text not null check (concept in ('labour', 'overhead_fixed', 'overhead_variable', 'admin')),
  account      text not null check (account ~ '^6[0-9]{1,7}$'),
  description  text not null check (length(btrim(description)) between 1 and 120),
  amount       numeric(14, 2) not null check (amount >= 0),
  sort         int  not null default 0
);
comment on table erp.order_month_costs is 'Real costs of the month (besides materials): direct labour, fixed and variable manufacturing overhead and administration (outside the product cost), with their group 6 account';

create table if not exists erp.order_months (
  id                uuid primary key default gen_random_uuid(),
  company_id        uuid not null references erp.companies (id) on delete cascade,
  year              int  not null,
  month             int  not null check (month between 1 and 12),
  status            text not null default 'closed' check (status in ('closed', 'reopened')),
  entry_id          uuid references erp.journal_entries (id) on delete set null,
  reverse_entry_id  uuid references erp.journal_entries (id) on delete set null,
  summary           jsonb,
  closed_at         timestamptz,
  unique (company_id, year, month)
);
comment on table erp.order_months is 'Close of the job costing month: idle capacity, under / over-applied overhead and the work in progress entry (33 / 710)';

create table if not exists erp.order_adjustments (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid not null references erp.companies (id) on delete cascade,
  order_month_id  uuid not null references erp.order_months (id) on delete cascade,
  order_id        uuid not null references erp.work_orders (id) on delete cascade,
  amount          numeric(14, 2) not null                       -- con signo: + aplicado de menos, − aplicado de más
);
comment on table erp.order_adjustments is 'Share of the under / over-applied overhead that a month close gives to each order';

-- El pedido de los vales (preparado y vacío en la 0120): ahora es clave del pedido
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'stock_moves_order_fk') then
    alter table erp.stock_moves add constraint stock_moves_order_fk foreign key (order_id) references erp.work_orders (id) on delete cascade;
  end if;
end $$;
comment on column erp.stock_moves.order_id is 'v0.82 (job costing): the order the voucher goes to';

-- Índices de las claves foráneas (fase 23)
create index if not exists work_orders_company_idx on erp.work_orders (company_id);
create index if not exists work_orders_partner_idx on erp.work_orders (partner_id);
create index if not exists work_orders_center_idx on erp.work_orders (center_id);
create index if not exists work_orders_invoice_idx on erp.work_orders (invoice_id);
create index if not exists order_hours_company_idx on erp.order_hours (company_id);
create index if not exists order_hours_order_idx on erp.order_hours (order_id, work_date);
create index if not exists order_month_costs_company_idx on erp.order_month_costs (company_id, year, month);
create index if not exists order_months_entry_idx on erp.order_months (entry_id);
create index if not exists order_months_reverse_idx on erp.order_months (reverse_entry_id);
create index if not exists order_adjustments_company_idx on erp.order_adjustments (company_id);
create index if not exists order_adjustments_month_idx on erp.order_adjustments (order_month_id);
create index if not exists order_adjustments_order_idx on erp.order_adjustments (order_id);
create index if not exists stock_moves_order_idx on erp.stock_moves (order_id);

do $$ declare t text; begin
  foreach t in array array['work_orders', 'order_hours', 'overhead_rates', 'order_month_costs', 'order_months', 'order_adjustments'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) Funciones puras (las mismas reglas que frontend/src/orders.js)
-- ---------------------------------------------------------------------
-- Subactividad = indirectos fijos reales × (1 − actividad real / normal), solo si la real es menor (norma 4.ª.2.b)
create or replace function erp.order_idle_cost(p_fixed numeric, p_actual numeric, p_normal numeric)
returns numeric language sql immutable as $$
  select case when p_normal > 0 and p_actual < p_normal then round(p_fixed * (1 - p_actual / p_normal), 2) else 0 end;
$$;

-- La regla del 5 %: ¿el resto aplicado de menos o de más es poco importante? (criterio del ERP)
create or replace function erp.order_remainder_small(p_remainder numeric, p_applied numeric)
returns boolean language sql immutable as $$
  select p_applied <= 0 or abs(p_remainder) <= round(p_applied * 0.05, 2);
$$;
-- Solo las usan las funciones del ERP (nadie sin sesión las ejecuta)
revoke all on function erp.order_idle_cost(numeric, numeric, numeric), erp.order_remainder_small(numeric, numeric) from public, anon;
grant execute on function erp.order_idle_cost(numeric, numeric, numeric), erp.order_remainder_small(numeric, numeric) to authenticated;

-- ---------------------------------------------------------------------
-- 3) La tasa predeterminada, los pedidos, las horas y los costes del mes
-- ---------------------------------------------------------------------
-- La tasa de un año (fija + variable). Se fija antes de empezar el año: no cambia si ya hay horas en ese año.
--   { company_id, year, budget_fixed, budget_variable, normal_hours }
create or replace function erp.save_overhead_rate(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int;
  v_fixed numeric := round((p->>'budget_fixed')::numeric, 2);
  v_var numeric := round((p->>'budget_variable')::numeric, 2);
  v_hours numeric := round((p->>'normal_hours')::numeric, 2);
  v_old erp.overhead_rates; r erp.overhead_rates;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_year not between 2000 and 2100 then raise exception 'Choose the year of the rate'; end if;
  if v_fixed is null or v_var is null or v_fixed < 0 or v_var < 0 then raise exception 'Enter the budgeted fixed and variable overhead of the year'; end if;
  if v_hours is null or v_hours <= 0 then raise exception 'Enter the machine hours at normal capacity (more than zero)'; end if;
  select * into v_old from erp.overhead_rates where company_id = v_company and year = v_year;
  if found and (v_old.budget_fixed, v_old.budget_variable, v_old.normal_hours) is distinct from (v_fixed, v_var, v_hours)
     and exists (select 1 from erp.order_hours h where h.company_id = v_company and extract(year from h.work_date) = v_year) then
    raise exception 'The rate of % is fixed before the year starts: there are orders with hours already, so it cannot change', v_year;
  end if;
  insert into erp.overhead_rates (company_id, year, budget_fixed, budget_variable, normal_hours)
  values (v_company, v_year, v_fixed, v_var, v_hours)
  on conflict (company_id, year) do update set budget_fixed = excluded.budget_fixed, budget_variable = excluded.budget_variable,
    normal_hours = excluded.normal_hours, updated_at = now()
  returning * into r;
  return jsonb_build_object('year', r.year, 'budget_fixed', r.budget_fixed, 'budget_variable', r.budget_variable,
    'normal_hours', r.normal_hours, 'rate', r.rate, 'rate_fixed', r.rate_fixed, 'rate_variable', r.rate_variable);
end $$;

-- ¿Está cerrado el mes de pedidos de esa fecha? (interna)
create or replace function erp.order_month_closed(p_company uuid, p_date date)
returns boolean language sql stable security definer set search_path = erp, public as $$
  select exists (select 1 from erp.order_months m where m.company_id = p_company and m.status = 'closed'
                 and (m.year, m.month) >= (extract(year from p_date)::int, extract(month from p_date)::int));
$$;
revoke all on function erp.order_month_closed(uuid, date) from public, anon, authenticated;

-- Un pedido nuevo (o cambiar uno abierto).
--   { company_id, code, description, description_en, partner (nombre o id), center (código), price, start_date,
--     progress_billing }
create or replace function erp.save_work_order(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_start date := nullif(p->>'start_date', '')::date;
  v_old erp.work_orders; v_partner uuid; v_center erp.cost_centers; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z-]{1,12}$' then raise exception 'Order code: up to 12 letters, digits or hyphens'; end if;
  if nullif(btrim(p->>'description'), '') is null then raise exception 'Describe the order'; end if;
  -- NRV 14.ª: con derecho de cobro por lo hecho, el ingreso va por grado de avance y no hay producción en curso
  if coalesce((p->>'progress_billing')::boolean, false) then
    raise exception 'With a right to payment for the work done, revenue goes by stage of completion (NRV 14) and there is no work in progress: not in this version. Here the customer pays on delivery.';
  end if;
  if v_start is null then raise exception 'Choose the start date of the order'; end if;
  if (p->>'price') is not null and (p->>'price')::numeric < 0 then raise exception 'The price cannot be negative'; end if;
  select * into v_old from erp.work_orders where company_id = v_company and code = v_code;
  if found and v_old.status <> 'open' then raise exception 'Order % is already closed: it cannot change', v_code; end if;
  if nullif(btrim(p->>'partner'), '') is not null then
    select id into v_partner from erp.business_partners where company_id = v_company
      and (id::text = btrim(p->>'partner') or name = btrim(p->>'partner'));
    if v_partner is null then raise exception 'Unknown customer: %', p->>'partner'; end if;
  end if;
  if nullif(btrim(p->>'center'), '') is not null then
    select * into v_center from erp.cost_centers where company_id = v_company and code = upper(btrim(p->>'center'));
    if not found or v_center.kind <> 'production' then raise exception 'The order is made in a production centre'; end if;
  else
    select * into v_center from erp.cost_centers where company_id = v_company and kind = 'production' order by sort, code limit 1;
  end if;
  insert into erp.work_orders (company_id, code, description, description_en, partner_id, center_id, price, start_date)
  values (v_company, v_code, btrim(p->>'description'), nullif(btrim(p->>'description_en'), ''), v_partner, v_center.id,
          round(nullif(p->>'price', '')::numeric, 2), v_start)
  on conflict (company_id, code) do update set description = excluded.description, description_en = excluded.description_en,
    partner_id = excluded.partner_id, center_id = excluded.center_id, price = excluded.price, start_date = excluded.start_date
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code);
end $$;

-- Las comprobaciones de un movimiento de un pedido (interna): el pedido abierto, el ejercicio abierto y el mes de
-- pedidos sin cerrar
create or replace function erp.order_check_move(p_order erp.work_orders, p_date date)
returns void language plpgsql stable security definer set search_path = erp, public as $$
declare v_fy erp.fiscal_years;
begin
  if p_order.status <> 'open' then raise exception 'Order % is already closed (finished or delivered): it does not take more costs', p_order.code; end if;
  if p_date is null then raise exception 'Choose the date'; end if;
  if p_date < p_order.start_date then raise exception 'Order % starts on %', p_order.code, p_order.start_date; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_order.company_id and p_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', p_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if erp.order_month_closed(p_order.company_id, p_date) then
    raise exception 'The order month of %/% (or a later one) is closed: reopen it first', lpad(extract(month from p_date)::text, 2, '0'), extract(year from p_date);
  end if;
end $$;
revoke all on function erp.order_check_move(erp.work_orders, date) from public, anon, authenticated;

-- Horas de un pedido: { company_id, order (código), date, labour_hours, machine_hours, note }
create or replace function erp.post_order_hours(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(p->>'date', '')::date;
  v_lab numeric := round(coalesce(nullif(p->>'labour_hours', '')::numeric, 0), 2);
  v_mac numeric := round(coalesce(nullif(p->>'machine_hours', '')::numeric, 0), 2);
  o erp.work_orders; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into o from erp.work_orders where company_id = v_company and code = upper(btrim(p->>'order'));
  if not found then raise exception 'Unknown order: %', p->>'order'; end if;
  if v_lab < 0 or v_mac < 0 or v_lab + v_mac <= 0 then raise exception 'Enter the labour hours, the machine hours or both (more than zero)'; end if;
  perform erp.order_check_move(o, v_date);
  if not exists (select 1 from erp.overhead_rates r where r.company_id = v_company and r.year = extract(year from v_date)) then
    raise exception 'Set the predetermined overhead rate of % first (before the year starts)', extract(year from v_date);
  end if;
  insert into erp.order_hours (company_id, order_id, work_date, labour_hours, machine_hours, note)
  values (v_company, o.id, v_date, v_lab, v_mac, nullif(btrim(p->>'note'), ''))
  returning id into v_id;
  return v_id;
end $$;

-- Los costes reales del mes (sin el material): MO directa, indirectos fijos y variables y administración.
--   { company_id, year, month, lines: [{ concept, account, description, amount }] } (sustituye las del mes)
create or replace function erp.save_order_month_costs(p jsonb)
returns int
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int; v_month int := (p->>'month')::int;
  x jsonb; n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_month is null or v_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  if erp.order_month_closed(v_company, make_date(v_year, v_month, 1)) then raise exception 'This order month is closed: reopen it first'; end if;
  delete from erp.order_month_costs where company_id = v_company and year = v_year and month = v_month;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    n := n + 1;
    if coalesce(x->>'concept', '') not in ('labour', 'overhead_fixed', 'overhead_variable', 'admin') then
      raise exception 'Line %: direct labour, fixed overhead, variable overhead or administration', n;
    end if;
    if coalesce(x->>'account', '') !~ '^6[0-9]{1,7}$' then raise exception 'Line %: a group 6 account', n; end if;
    if coalesce((x->>'amount')::numeric, -1) < 0 then raise exception 'Line %: the amount cannot be negative', n; end if;
    insert into erp.order_month_costs (company_id, year, month, concept, account, description, amount, sort)
    values (v_company, v_year, v_month, x->>'concept', x->>'account', coalesce(nullif(btrim(x->>'description'), ''), x->>'account'),
            round((x->>'amount')::numeric, 2), n);
  end loop;
  return n;
end $$;

-- Terminar o entregar un pedido (o devolverlo a «en curso» si su mes no está cerrado).
--   { company_id, order, status: open | finished | delivered, date, invoice_id }
create or replace function erp.set_order_status(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_status text := p->>'status';
  v_date date := nullif(p->>'date', '')::date;
  o erp.work_orders; v_last date; v_inv uuid := nullif(p->>'invoice_id', '')::uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into o from erp.work_orders where company_id = v_company and code = upper(btrim(p->>'order')) for update;
  if not found then raise exception 'Unknown order: %', p->>'order'; end if;
  if v_status is null or v_status not in ('open', 'finished', 'delivered') then raise exception 'Status: open, finished or delivered'; end if;
  if v_status = 'open' then
    if o.status = 'open' then raise exception 'Order % is already open', o.code; end if;
    if erp.order_month_closed(v_company, o.finish_date) then raise exception 'The month where order % was finished is closed: reopen it first', o.code; end if;
    update erp.work_orders set status = 'open', finish_date = null, delivery_date = null, invoice_id = null where id = o.id;
    return jsonb_build_object('code', o.code, 'status', 'open');
  end if;
  if v_date is null then raise exception 'Choose the date'; end if;
  if erp.order_month_closed(v_company, v_date) then raise exception 'The order month of that date is closed: reopen it first'; end if;
  select max(d) into v_last from (select h.work_date as d from erp.order_hours h where h.order_id = o.id
                                  union all select m.move_date from erp.stock_moves m where m.order_id = o.id) x;
  if v_last > v_date then raise exception 'Order % still has costs on %: it cannot be finished before', o.code, v_last; end if;
  if v_status = 'finished' then
    if o.status <> 'open' then raise exception 'Order % is already finished', o.code; end if;
    update erp.work_orders set status = 'finished', finish_date = v_date where id = o.id;
  else
    if o.status = 'delivered' then raise exception 'Order % is already delivered', o.code; end if;
    if v_inv is not null and not exists (select 1 from erp.invoices i where i.id = v_inv and i.company_id = v_company and i.invoice_type = 'sale') then
      raise exception 'The delivery invoice must be a sales invoice of this company';
    end if;
    if o.finish_date is not null and v_date < o.finish_date then raise exception 'Order % was finished on %', o.code, o.finish_date; end if;
    update erp.work_orders set status = 'delivered', finish_date = coalesce(finish_date, v_date), delivery_date = v_date,
      invoice_id = coalesce(v_inv, invoice_id) where id = o.id;
  end if;
  return jsonb_build_object('code', o.code, 'status', v_status, 'date', v_date);
end $$;

-- ---------------------------------------------------------------------
-- 4) El cálculo: las líneas de cada pedido en un mes (§2.1)
-- ---------------------------------------------------------------------
--   material = vales al pedido − devoluciones (valorados en el kárdex)
--   mano de obra = horas × (MO directa real del mes / horas directas del mes); los céntimos se reparten de forma que
--                  la suma sea la MO real (redondeo acumulado)
--   aplicados = horas de máquina × tasa del año (en parte fija y parte variable)
create or replace function erp.order_month_lines(p_company uuid, p_year int, p_month int)
returns table (order_id uuid, code text, issues numeric, returns numeric, material numeric, labour_hours numeric,
               labour numeric, machine_hours numeric, applied numeric, applied_fixed numeric, applied_variable numeric,
               hour_cost numeric, rate numeric, rate_fixed numeric, rate_variable numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with b as (select make_date(p_year, p_month, 1) as f, (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day')::date as t),
  r as (select * from erp.overhead_rates where company_id = p_company and year = p_year),
  lab as (select sum(amount) as amt from erp.order_month_costs where company_id = p_company and year = p_year and month = p_month and concept = 'labour'),
  mv as (select m.order_id, sum(m.amount) filter (where m.kind = 'issue') as iss, sum(m.amount) filter (where m.kind = 'return') as ret
         from erp.stock_moves m, b where m.company_id = p_company and m.order_id is not null and m.move_date between b.f and b.t group by 1),
  hr as (select h.order_id, sum(h.labour_hours) as lh, sum(h.machine_hours) as mh
         from erp.order_hours h, b where h.company_id = p_company and h.work_date between b.f and b.t group by 1),
  o as (select w.id, w.code, coalesce(mv.iss, 0) as iss, coalesce(mv.ret, 0) as ret, coalesce(hr.lh, 0) as lh, coalesce(hr.mh, 0) as mh
        from erp.work_orders w left join mv on mv.order_id = w.id left join hr on hr.order_id = w.id
        where w.company_id = p_company and (mv.order_id is not null or hr.order_id is not null)),
  c as (select o.*, sum(o.lh) over (order by o.code) as cum, sum(o.lh) over () as tot from o)
  select c.id, c.code, c.iss, c.ret, c.iss - c.ret, c.lh,
         case when c.tot > 0 and (select amt from lab) is not null
              then round((select amt from lab) * c.cum / c.tot, 2) - round((select amt from lab) * (c.cum - c.lh) / c.tot, 2) end,
         c.mh, round(c.mh * r.rate, 2), round(c.mh * r.rate_fixed, 2), round(c.mh * r.rate, 2) - round(c.mh * r.rate_fixed, 2),
         case when c.tot > 0 then round((select amt from lab) / c.tot, 6) end, r.rate, r.rate_fixed, r.rate_variable
  from c left join r on true
  order by c.code;
$$;
revoke all on function erp.order_month_lines(uuid, int, int) from public, anon, authenticated;

-- Los meses con actividad de pedidos de una empresa (interna)
create or replace function erp.order_activity_months(p_company uuid)
returns table (year int, month int)
language sql stable security definer set search_path = erp, public as $$
  select distinct extract(year from d)::int, extract(month from d)::int from (
    select h.work_date as d from erp.order_hours h where h.company_id = p_company
    union all select m.move_date from erp.stock_moves m where m.company_id = p_company and m.order_id is not null) x
  order by 1, 2;
$$;
revoke all on function erp.order_activity_months(uuid) from public, anon, authenticated;

-- El coste acumulado de un pedido hasta un mes (incluido): sus líneas de cada mes y lo que le dieron los cierres
-- (interna). p_with_open = true suma también el reparto de un mes que aún no está cerrado (no lo hay: solo cerrados).
create or replace function erp.order_cost_to(p_order uuid, p_year int, p_month int)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare o erp.work_orders; ym record; l record; v_mat numeric := 0; v_lab numeric := 0; v_app numeric := 0; v_adj numeric := 0;
  v_pending boolean := false;
begin
  select * into o from erp.work_orders where id = p_order;
  for ym in select * from erp.order_activity_months(o.company_id) a where (a.year, a.month) <= (p_year, p_month) loop
    for l in select * from erp.order_month_lines(o.company_id, ym.year, ym.month) x where x.order_id = p_order loop
      v_mat := v_mat + l.material; v_app := v_app + coalesce(l.applied, 0);
      if l.labour is null and l.labour_hours > 0 then v_pending := true; end if;
      v_lab := v_lab + coalesce(l.labour, 0);
    end loop;
  end loop;
  select coalesce(sum(a.amount), 0) into v_adj from erp.order_adjustments a join erp.order_months m on m.id = a.order_month_id
  where a.order_id = p_order and m.status = 'closed' and (m.year, m.month) <= (p_year, p_month);
  return jsonb_build_object('material', v_mat, 'labour', v_lab, 'applied', v_app, 'adjustments', v_adj,
    'total', v_mat + v_lab + v_app + v_adj, 'labour_pending', v_pending);
end $$;
revoke all on function erp.order_cost_to(uuid, int, int) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 5) La hoja de costes del pedido (§2.1)
-- ---------------------------------------------------------------------
create or replace function erp.order_sheet(p_order uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare o erp.work_orders; ym record; l record; v_months jsonb := '[]'; v_last record; t jsonb; v_cost numeric; v_partner text;
begin
  select * into o from erp.work_orders where id = p_order;
  if not found or not erp.can_read(o.company_id) then raise exception 'Order not found (or no permission)'; end if;
  for ym in select * from erp.order_activity_months(o.company_id) loop
    for l in select * from erp.order_month_lines(o.company_id, ym.year, ym.month) x where x.order_id = p_order loop
      v_months := v_months || jsonb_build_object('year', ym.year, 'month', ym.month, 'issues', l.issues, 'returns', l.returns,
        'material', l.material, 'labour_hours', l.labour_hours, 'hour_cost', l.hour_cost, 'labour', l.labour,
        'machine_hours', l.machine_hours, 'rate', l.rate, 'rate_fixed', l.rate_fixed, 'rate_variable', l.rate_variable,
        'applied', l.applied, 'applied_fixed', l.applied_fixed, 'applied_variable', l.applied_variable,
        'adjustment', (select coalesce(sum(a.amount), 0) from erp.order_adjustments a join erp.order_months m on m.id = a.order_month_id
                       where a.order_id = p_order and m.status = 'closed' and m.year = ym.year and m.month = ym.month),
        'closed', exists (select 1 from erp.order_months m where m.company_id = o.company_id and m.year = ym.year and m.month = ym.month and m.status = 'closed'));
      v_last := ym;
    end loop;
  end loop;
  t := case when v_last is null then jsonb_build_object('material', 0, 'labour', 0, 'applied', 0, 'adjustments', 0, 'total', 0, 'labour_pending', false)
            else erp.order_cost_to(p_order, v_last.year, v_last.month) end;
  v_cost := (t->>'total')::numeric;
  select name into v_partner from erp.business_partners where id = o.partner_id;
  return jsonb_build_object(
    'order', jsonb_build_object('id', o.id, 'code', o.code, 'description', o.description, 'description_en', o.description_en,
      'customer', v_partner, 'status', o.status, 'start_date', o.start_date, 'finish_date', o.finish_date,
      'delivery_date', o.delivery_date, 'price', o.price, 'progress_billing', o.progress_billing,
      'center', (select code from erp.cost_centers where id = o.center_id),
      'invoice', (select jsonb_build_object('id', i.id, 'invoice_no', i.invoice_no, 'date', i.invoice_date) from erp.invoices i where i.id = o.invoice_id)),
    'months', v_months,
    'totals', t || jsonb_build_object(
      'labour_hours', (select coalesce(sum(labour_hours), 0) from erp.order_hours where order_id = p_order),
      'machine_hours', (select coalesce(sum(machine_hours), 0) from erp.order_hours where order_id = p_order),
      'issues', (select coalesce(sum(amount), 0) from erp.stock_moves where order_id = p_order and kind = 'issue'),
      'returns', (select coalesce(sum(amount), 0) from erp.stock_moves where order_id = p_order and kind = 'return')),
    'price', o.price,
    -- el margen es analítico: sin costes comerciales ni de administración (norma 4.ª)
    'margin', case when o.price is not null and o.status <> 'open' then o.price - v_cost end,
    'margin_pct', case when o.price > 0 and o.status <> 'open' then round((o.price - v_cost) * 100 / o.price, 1) end,
    'moves', coalesce((select jsonb_agg(jsonb_build_object('date', m.move_date, 'kind', m.kind, 'material', ma.code, 'material_name', ma.name,
               'material_name_en', ma.name_en, 'unit', ma.unit, 'qty', m.qty_input, 'unit_cost', m.unit_cost, 'amount', m.amount, 'note', m.note)
               order by m.move_date, m.seq)
             from erp.stock_moves m join erp.materials ma on ma.id = m.material_id where m.order_id = p_order), '[]'),
    'hours', coalesce((select jsonb_agg(jsonb_build_object('date', h.work_date, 'labour_hours', h.labour_hours,
               'machine_hours', h.machine_hours, 'note', h.note) order by h.work_date, h.created_at)
             from erp.order_hours h where h.order_id = p_order), '[]'));
end $$;

-- ---------------------------------------------------------------------
-- 6) El mes de pedidos: indirectos reales frente a aplicados, subactividad, resto y producción en curso (§2.3 y §2.4)
-- ---------------------------------------------------------------------
create or replace function erp.order_month(p_company uuid, p_year int, p_month int)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_from date; v_to date; r erp.overhead_rates; om erp.order_months; v_prev erp.order_months;
  v_lines jsonb; v_orders jsonb := '[]'; x record; c jsonb; v_state text; v_prev_cost numeric; v_wip_real numeric;
  v_lab numeric; v_fixed numeric; v_var numeric; v_admin numeric; v_real numeric; v_applied numeric; v_hours numeric; v_normal numeric;
  v_idle numeric; v_rem numeric; v_small boolean; v_rule text; v_cos_rem numeric := 0;
  v_alloc jsonb := '{}'; v_cum numeric := 0; v_prevround numeric := 0; v_share numeric;
  v_wip numeric := 0; v_fin numeric := 0; v_wip0 numeric := 0; v_fin0 numeric := 0; v_cogs numeric := 0;
  v_sales numeric; v_g6 numeric; v_cons numeric; v_diff numeric; v_noorder numeric; v_base_pyg numeric; v_result numeric;
  v_stock boolean;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Order month not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  select * into r from erp.overhead_rates where company_id = p_company and year = p_year;
  select * into om from erp.order_months where company_id = p_company and year = p_year and month = p_month;
  select * into v_prev from erp.order_months where company_id = p_company and status = 'closed' and (year, month) < (p_year, p_month)
  order by year desc, month desc limit 1;
  v_wip0 := coalesce((v_prev.summary->>'wip')::numeric, 0);
  v_fin0 := coalesce((v_prev.summary->>'finished')::numeric, 0);
  v_stock := erp.stock_active(p_company, p_year, p_month);

  -- Costes reales del mes
  select coalesce(sum(amount) filter (where concept = 'labour'), 0), coalesce(sum(amount) filter (where concept = 'overhead_fixed'), 0),
         coalesce(sum(amount) filter (where concept = 'overhead_variable'), 0), coalesce(sum(amount) filter (where concept = 'admin'), 0)
  into v_lab, v_fixed, v_var, v_admin
  from erp.order_month_costs where company_id = p_company and year = p_year and month = p_month;
  v_real := v_fixed + v_var;

  -- Las líneas del mes y la actividad
  select coalesce(sum(applied), 0), coalesce(sum(machine_hours), 0) into v_applied, v_hours from erp.order_month_lines(p_company, p_year, p_month);
  v_normal := case when r.normal_hours is not null then round(r.normal_hours / 12, 2) end;
  v_idle := erp.order_idle_cost(v_fixed, v_hours, coalesce(v_normal, 0));
  v_rem := v_real - v_idle - v_applied;
  v_small := erp.order_remainder_small(v_rem, v_applied);
  v_rule := case when v_rem = 0 then 'none' when v_small then 'cost_of_sales' else 'allocate' end;

  -- El estado de cada pedido a fin de mes y su reparto del resto (redondeo acumulado en orden de código)
  for x in select l.*, w.status as cur_status, w.finish_date, w.delivery_date, w.price, w.description, w.description_en
           from erp.order_month_lines(p_company, p_year, p_month) l join erp.work_orders w on w.id = l.order_id order by l.code loop
    v_cum := v_cum + coalesce(x.applied, 0);
    v_share := case when v_applied > 0 then round(v_rem * v_cum / v_applied, 2) - v_prevround else 0 end;
    v_prevround := v_prevround + v_share;
    v_state := case when x.delivery_date is not null and x.delivery_date <= v_to then 'delivered'
                    when x.finish_date is not null and x.finish_date <= v_to then 'finished' else 'wip' end;
    if v_rule = 'allocate' or (v_rule = 'cost_of_sales' and v_rem < 0 and v_state = 'wip') then
      v_alloc := v_alloc || jsonb_build_object(x.code, v_share);
    end if;
    v_orders := v_orders || jsonb_build_object('order_id', x.order_id, 'code', x.code, 'description', x.description,
      'description_en', x.description_en, 'state', v_state, 'price', x.price, 'material', x.material, 'labour_hours', x.labour_hours,
      'labour', x.labour, 'hour_cost', x.hour_cost, 'machine_hours', x.machine_hours, 'applied', x.applied,
      'adjustment', coalesce((v_alloc->>x.code)::numeric, 0));
  end loop;
  v_cos_rem := v_rem - coalesce((select sum(value::numeric) from jsonb_each_text(v_alloc)), 0);

  -- El coste acumulado de cada pedido a fin de mes (lo anterior + lo de este mes + su reparto)
  select coalesce(jsonb_agg(o), '[]') into v_lines from (
    select o || jsonb_build_object('previous', p.prev, 'cost',
             p.prev + (o->>'material')::numeric + coalesce((o->>'labour')::numeric, 0) + coalesce((o->>'applied')::numeric, 0) + (o->>'adjustment')::numeric) as o
    from jsonb_array_elements(v_orders) o
    cross join lateral (select (erp.order_cost_to((o->>'order_id')::uuid, extract(year from v_from - 1)::int,
                                                  extract(month from v_from - 1)::int)->>'total')::numeric as prev) p) z;
  -- Los pedidos sin actividad este mes que siguen en curso o terminados (vienen de antes)
  for x in select w.* from erp.work_orders w where w.company_id = p_company
           and not exists (select 1 from jsonb_array_elements(v_lines) o where (o->>'order_id')::uuid = w.id)
           and (w.delivery_date is null or w.delivery_date >= v_from)
           and exists (select 1 from erp.order_activity_months(p_company) a where (a.year, a.month) < (p_year, p_month)) loop
    c := erp.order_cost_to(x.id, p_year, p_month);
    continue when (c->>'total')::numeric = 0;
    v_state := case when x.delivery_date is not null and x.delivery_date <= v_to then 'delivered'
                    when x.finish_date is not null and x.finish_date <= v_to then 'finished' else 'wip' end;
    v_lines := v_lines || jsonb_build_object('order_id', x.id, 'code', x.code, 'description', x.description, 'description_en', x.description_en,
      'state', v_state, 'price', x.price, 'material', 0, 'labour_hours', 0, 'labour', 0, 'machine_hours', 0, 'applied', 0, 'adjustment', 0,
      'previous', (c->>'total')::numeric, 'cost', (c->>'total')::numeric);
  end loop;

  select coalesce(sum((o->>'cost')::numeric) filter (where o->>'state' = 'wip'), 0),
         coalesce(sum((o->>'cost')::numeric) filter (where o->>'state' = 'finished'), 0),
         coalesce(sum((o->>'cost')::numeric) filter (where o->>'state' = 'delivered'), 0)
  into v_wip, v_fin, v_cogs from jsonb_array_elements(v_lines) o;

  -- La producción en curso nunca por encima del coste real (norma 2.ª.4): su coste real lleva su parte de los
  -- indirectos reales sin la subactividad
  select coalesce(sum((o->>'previous')::numeric + (o->>'material')::numeric + coalesce((o->>'labour')::numeric, 0)
           + case when v_applied > 0 then round((v_real - v_idle) * (o->>'applied')::numeric / v_applied, 2) else 0 end), 0)
  into v_wip_real from jsonb_array_elements(v_lines) o where o->>'state' = 'wip';

  -- Contabilidad del mes: ventas (grupo 70), grupo 6, y el cuadre con el kárdex y los costes del mes
  select coalesce(sum(l.credit - l.debit) filter (where g.account_no like '70%'), 0),
         coalesce(sum(l.debit - l.credit) filter (where g.account_no like '6%'), 0),
         coalesce(sum(l.credit - l.debit) filter (where g.account_no ~ '^[67]'), 0)
  into v_sales, v_g6, v_base_pyg
  from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal' and e.posting_date between v_from and v_to
    and not exists (select 1 from erp.order_months m where m.company_id = p_company
                    and (e.id in (m.entry_id, m.reverse_entry_id) or e.reversal_of = m.entry_id));
  select coalesce(sum(case m.kind when 'issue' then m.amount when 'return' then -m.amount end) filter (where m.kind in ('issue', 'return')), 0),
         coalesce(sum(case when m.qty < 0 then m.amount else -m.amount end) filter (where m.kind = 'count'), 0),
         coalesce(sum(case m.kind when 'issue' then m.amount when 'return' then -m.amount end) filter (where m.kind in ('issue', 'return') and m.order_id is null), 0)
  into v_cons, v_diff, v_noorder
  from erp.stock_moves m where m.company_id = p_company and m.move_date between v_from and v_to;

  v_result := v_sales - v_cogs - v_cos_rem - v_idle - v_admin - v_diff - v_noorder;

  return jsonb_build_object('year', p_year, 'month', p_month, 'from', v_from, 'to', v_to,
    'status', case when om.status = 'closed' then 'closed' else 'open' end,
    'entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date) from erp.journal_entries e where e.id = om.entry_id),
    'stock_active', v_stock,
    'rate', case when r.year is not null then jsonb_build_object('year', r.year, 'budget_fixed', r.budget_fixed, 'budget_variable', r.budget_variable,
              'normal_hours', r.normal_hours, 'rate', r.rate, 'rate_fixed', r.rate_fixed, 'rate_variable', r.rate_variable) end,
    'orders', v_lines,
    'costs', coalesce((select jsonb_agg(jsonb_build_object('concept', concept, 'account', account, 'description', description, 'amount', amount) order by sort)
                       from erp.order_month_costs where company_id = p_company and year = p_year and month = p_month), '[]'),
    'labour', v_lab, 'labour_hours', (select coalesce(sum(labour_hours), 0) from erp.order_month_lines(p_company, p_year, p_month)),
    'hour_cost', (select max(hour_cost) from erp.order_month_lines(p_company, p_year, p_month)),
    'overhead', jsonb_build_object('real', v_real, 'fixed', v_fixed, 'variable', v_var, 'applied', v_applied, 'difference', v_real - v_applied,
      'actual_hours', v_hours, 'normal_hours', v_normal, 'idle', v_idle, 'remainder', v_rem,
      'remainder_pct', case when v_applied > 0 then round(abs(v_rem) * 100 / v_applied, 1) end,
      'rule', v_rule, 'remainder_to_cos', v_cos_rem, 'allocated', v_rem - v_cos_rem, 'allocation', v_alloc),
    'wip', v_wip, 'finished', v_fin, 'wip_opening', v_wip0, 'finished_opening', v_fin0, 'wip_real', v_wip_real,
    'management', jsonb_build_object('sales', v_sales, 'cost_of_orders', v_cogs, 'margin', v_sales - v_cogs, 'remainder', v_cos_rem,
      'idle', v_idle, 'admin', v_admin, 'stock_differences', v_diff, 'material_without_order', v_noorder, 'result', v_result),
    'accounting', jsonb_build_object('before_close', v_base_pyg, 'wip_variation', v_wip - v_wip0, 'finished_variation', v_fin - v_fin0,
      'result', v_base_pyg + v_wip - v_wip0 + v_fin - v_fin0),
    'check', jsonb_build_object('group6', v_g6, 'materials', v_cons + v_diff, 'costs', v_lab + v_real + v_admin,
      'difference', v_g6 - v_cons - v_diff - v_lab - v_real - v_admin, 'balanced', v_g6 = v_cons + v_diff + v_lab + v_real + v_admin),
    'previous_closed', not exists (select 1 from erp.order_activity_months(p_company) a where (a.year, a.month) < (p_year, p_month)
                        and not exists (select 1 from erp.order_months m where m.company_id = p_company and m.status = 'closed'
                                        and m.year = a.year and m.month = a.month)),
    'later_closed', exists (select 1 from erp.order_months m where m.company_id = p_company and m.status = 'closed' and (m.year, m.month) > (p_year, p_month)));
end $$;

-- El cierre del mes de pedidos: guarda el reparto del resto y contabiliza las existencias (33 / 710 y 35 / 712)
create or replace function erp.order_month_close(p_company uuid, p_year int, p_month int)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  s jsonb; v_date date; v_fy erp.fiscal_years; v_entry uuid; v_no int; v_id uuid; v_digits int; v_case text; v_n int := 0;
  a record; v_stock uuid; v_vacc uuid;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'Order month not found (or no permission)'; end if;
  perform pg_advisory_xact_lock(hashtext('order_close:' || p_company::text));
  s := erp.order_month(p_company, p_year, p_month);
  if s->>'status' = 'closed' then raise exception 'This order month is already closed'; end if;
  if (s->>'later_closed')::boolean then raise exception 'A later order month is closed: reopen it first'; end if;
  if not (s->>'previous_closed')::boolean then raise exception 'An earlier order month is still open: close it first'; end if;
  if jsonb_array_length(s->'orders') = 0 then raise exception 'There are no orders with costs in this month'; end if;
  if not (s->>'stock_active')::boolean then raise exception 'Activate the warehouse: the material of each order comes from its vouchers'; end if;
  if s->'rate' is null or s->'rate' = 'null'::jsonb then raise exception 'Set the predetermined overhead rate of % first', p_year; end if;
  if (s->>'labour_hours')::numeric > 0 and (s->>'labour')::numeric = 0 then raise exception 'Enter the direct labour of the month: without it there is no cost per hour'; end if;
  if not (s#>>'{check,balanced}')::boolean then
    raise exception 'The orders do not balance with group 6 of the month: group 6 % but vouchers % + costs of the month % (difference %). Is the warehouse month closed?',
      s#>>'{check,group6}', s#>>'{check,materials}', s#>>'{check,costs}', s#>>'{check,difference}';
  end if;
  -- la producción en curso nunca por encima de su coste real (norma 2.ª.4)
  if (s->>'wip')::numeric > (s->>'wip_real')::numeric + 0.01 * greatest(1, jsonb_array_length(s->'orders')) then
    raise exception 'Work in progress (%) would be above its real cost (%)', s->>'wip', s->>'wip_real';
  end if;
  v_date := (s->>'to')::date;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;

  insert into erp.order_months (company_id, year, month, status, entry_id, reverse_entry_id, summary, closed_at)
  values (p_company, p_year, p_month, 'closed', null, null, s, now())
  on conflict (company_id, year, month) do update set status = 'closed', entry_id = null, reverse_entry_id = null,
    summary = excluded.summary, closed_at = now()
  returning id into v_id;
  delete from erp.order_adjustments where order_month_id = v_id;
  insert into erp.order_adjustments (company_id, order_month_id, order_id, amount)
  select p_company, v_id, w.id, j.value::numeric from jsonb_each_text(s#>'{overhead,allocation}') j
  join erp.work_orders w on w.company_id = p_company and w.code = j.key where j.value::numeric <> 0;

  -- El asiento: salen las existencias del mes anterior y entran las de este (en curso a la 33 / 710; terminadas y sin
  -- entregar a la 35 / 712)
  if (s->>'wip_opening')::numeric <> 0 or (s->>'wip')::numeric <> 0 or (s->>'finished_opening')::numeric <> 0 or (s->>'finished')::numeric <> 0 then
    select posting_account_digits into v_digits from erp.companies where id = p_company;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
    values (p_company, v_fy.id, v_date, 'Cierre de pedidos · producción en curso y terminada · ' || lpad(p_month::text, 2, '0') || '/' || p_year)
    returning id into v_entry;
    update erp.order_months set entry_id = v_entry where id = v_id;   -- antes de contabilizar: ya no es un asiento manual
    for a in select * from (values
        ('330', '710', 'Productos en curso', 'Variación de existencias de productos en curso', (s->>'wip_opening')::numeric, (s->>'wip')::numeric),
        ('350', '712', 'Productos terminados', 'Variación de existencias de productos terminados', (s->>'finished_opening')::numeric, (s->>'finished')::numeric))
        as t(st, va, st_name, va_name, op, cl) loop
      continue when a.op = 0 and a.cl = 0;
      select id into v_stock from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like a.st || '%' order by account_no limit 1;
      if v_stock is null then v_stock := erp.create_posting_account(p_company, rpad(a.st, v_digits - 1, '0') || '1', a.st_name); end if;
      select id into v_vacc from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like a.va || '%' order by account_no limit 1;
      if v_vacc is null then v_vacc := erp.create_posting_account(p_company, rpad(a.va, v_digits - 1, '0') || '1', a.va_name); end if;
      if a.op <> 0 then
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
          (v_entry, p_company, v_n + 1, v_vacc, a.op, 0, 'Sale la existencia del mes anterior · ' || a.st_name),
          (v_entry, p_company, v_n + 2, v_stock, 0, a.op, 'Sale la existencia del mes anterior · ' || a.st_name);
        v_n := v_n + 2;
      end if;
      if a.cl <> 0 then
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
          (v_entry, p_company, v_n + 1, v_stock, a.cl, 0, 'Pedidos a fin de mes por su coste acumulado · ' || a.st_name),
          (v_entry, p_company, v_n + 2, v_vacc, 0, a.cl, 'Pedidos a fin de mes por su coste acumulado · ' || a.st_name);
        v_n := v_n + 2;
      end if;
    end loop;
    v_no := erp.post_entry(v_entry);
    -- Si la empresa es la de un caso, el asiento cuenta como el paso de cierre de pedidos
    select case_key into v_case from erp.companies where id = p_company;
    if v_case is not null then
      insert into erp.case_entries (company_id, n, entry_id)
      select p_company, st.n, v_entry from erp.case_steps st where st.case_key = v_case and st.screen = 'orders' and st.phase = 'closing'
      order by st.n limit 1
      on conflict do nothing;
    end if;
  end if;
  return jsonb_build_object('entry_no', v_no, 'wip', s->'wip', 'finished', s->'finished', 'overhead', s->'overhead', 'management', s->'management');
end $$;

create or replace function erp.order_month_reopen(p_company uuid, p_year int, p_month int)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare om erp.order_months; v_no int; v_date date;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'Order month not found (or no permission)'; end if;
  select * into om from erp.order_months where company_id = p_company and year = p_year and month = p_month for update;
  if not found or om.status <> 'closed' then raise exception 'This order month is not closed'; end if;
  if exists (select 1 from erp.order_months x where x.company_id = p_company and x.status = 'closed' and (x.year, x.month) > (p_year, p_month)) then
    raise exception 'A later order month is closed: reopen it first';
  end if;
  if exists (select 1 from erp.fiscal_years f where f.company_id = p_company and make_date(p_year, p_month, 1) between f.starting_date and f.ending_date and f.status <> 'open') then
    raise exception 'Fiscal year % is closed', p_year;
  end if;
  if om.entry_id is not null then
    select posting_date into v_date from erp.journal_entries where id = om.entry_id;
    v_no := erp.adjust_reverse(om.entry_id, v_date, 'Mes de pedidos reabierto');
    delete from erp.case_entries where entry_id = om.entry_id;
  end if;
  delete from erp.order_adjustments where order_month_id = om.id;
  update erp.order_months set status = 'reopened', closed_at = null,
    reverse_entry_id = (select reversed_by from erp.journal_entries where id = om.entry_id)
  where id = om.id;
  return jsonb_build_object('entry_no', v_no);
end $$;

-- La lista de pedidos: estado, coste hasta hoy, precio y margen; la tasa de cada año y los meses
create or replace function erp.orders_overview(p_company uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_last record; v_orders jsonb := '[]'; w record; c jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then return null; end if;
  select * into v_last from erp.order_activity_months(p_company) a order by a.year desc, a.month desc limit 1;
  for w in select o.*, p.name as customer from erp.work_orders o left join erp.business_partners p on p.id = o.partner_id
           where o.company_id = p_company order by o.code loop
    c := case when v_last is null then null else erp.order_cost_to(w.id, v_last.year, v_last.month) end;
    v_orders := v_orders || jsonb_build_object('code', w.code, 'description', w.description, 'description_en', w.description_en,
      'customer', w.customer, 'status', w.status, 'start_date', w.start_date, 'finish_date', w.finish_date, 'delivery_date', w.delivery_date,
      'price', w.price, 'cost', coalesce((c->>'total')::numeric, 0), 'labour_pending', coalesce((c->>'labour_pending')::boolean, false),
      'margin', case when w.status <> 'open' and w.price is not null then w.price - coalesce((c->>'total')::numeric, 0) end,
      'margin_pct', case when w.status <> 'open' and w.price > 0 then round((w.price - coalesce((c->>'total')::numeric, 0)) * 100 / w.price, 1) end);
  end loop;
  return jsonb_build_object(
    'orders', v_orders,
    'rates', coalesce((select jsonb_agg(jsonb_build_object('year', r.year, 'budget_fixed', r.budget_fixed, 'budget_variable', r.budget_variable,
               'normal_hours', r.normal_hours, 'rate', r.rate, 'rate_fixed', r.rate_fixed, 'rate_variable', r.rate_variable,
               'locked', exists (select 1 from erp.order_hours h where h.company_id = p_company and extract(year from h.work_date) = r.year)) order by r.year)
             from erp.overhead_rates r where r.company_id = p_company), '[]'),
    'months', coalesce((select jsonb_agg(jsonb_build_object('year', a.year, 'month', a.month,
               'status', coalesce((select m.status from erp.order_months m where m.company_id = p_company and m.year = a.year and m.month = a.month), 'open'))
               order by a.year, a.month) from erp.order_activity_months(p_company) a), '[]'),
    'customers', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name) order by p.name)
                 from erp.business_partners p where p.company_id = p_company and p.partner_type = 'customer'), '[]'),
    'centers', coalesce((select jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code)
               from erp.cost_centers c where c.company_id = p_company and c.kind = 'production'), '[]'),
    'stock_active', exists (select 1 from erp.stock_settings s where s.company_id = p_company));
end $$;

revoke all on function erp.save_overhead_rate(jsonb), erp.save_work_order(jsonb), erp.post_order_hours(jsonb),
  erp.save_order_month_costs(jsonb), erp.set_order_status(jsonb), erp.order_sheet(uuid), erp.order_month(uuid, int, int),
  erp.order_month_close(uuid, int, int), erp.order_month_reopen(uuid, int, int), erp.orders_overview(uuid) from public, anon;
grant execute on function erp.save_overhead_rate(jsonb), erp.save_work_order(jsonb), erp.post_order_hours(jsonb),
  erp.save_order_month_costs(jsonb), erp.set_order_status(jsonb), erp.order_sheet(uuid), erp.order_month(uuid, int, int),
  erp.order_month_close(uuid, int, int), erp.order_month_reopen(uuid, int, int), erp.orders_overview(uuid) to authenticated;

-- La hoja de costes por código, para la web (el id no hace falta saberlo)
create or replace function erp.order_sheet_by_code(p_company uuid, p_code text)
returns jsonb
language sql stable security definer set search_path = erp, public as $$
  select erp.order_sheet(w.id) from erp.work_orders w where w.company_id = p_company and w.code = upper(btrim(p_code)) and erp.can_read(p_company);
$$;
revoke all on function erp.order_sheet_by_code(uuid, text) from public, anon;
grant execute on function erp.order_sheet_by_code(uuid, text) to authenticated;

-- ---------------------------------------------------------------------
-- 7) Funciones que ya existían y cambian
-- ---------------------------------------------------------------------

-- 0121 · stock_post_move: el vale puede ir a un pedido (y la devolución vuelve a él); el pedido tiene que estar abierto
CREATE OR REPLACE FUNCTION erp.stock_post_move(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_kind text := p->>'kind';
  v_date date := nullif(p->>'date', '')::date;
  v_qty numeric := round((p->>'qty')::numeric, 3);
  v_amount numeric;
  v_mat erp.materials; v_center erp.cost_centers; v_issue erp.stock_moves;
  v_bal numeric; v_left numeric; v_id uuid;
  v_order erp.work_orders;   -- 0121: el pedido del vale
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_mat from erp.materials where company_id = v_company
    and (id = nullif(p->>'material_id', '')::uuid or code = upper(btrim(p->>'material')));
  if not found then raise exception 'Unknown material: %', coalesce(p->>'material', p->>'material_id'); end if;
  if v_kind is null or v_kind not in ('purchase', 'issue', 'return') then raise exception 'Move type: purchase, issue voucher or return'; end if;
  if v_qty is null or v_qty <= 0 then raise exception 'The quantity must be greater than zero'; end if;
  -- las compras entran solo desde la factura recibida (erp.post_invoice, con material y cantidad en la línea)
  if v_kind = 'purchase' and (coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' or nullif(p->>'invoice_id', '') is null) then
    raise exception 'Purchases enter the warehouse from the received invoice (lines with material and quantity)';
  end if;
  perform erp.stock_check_move(v_company, v_mat.id, v_date);
  -- 0121 · el vale a un pedido (o la devolución de un vale de un pedido): el pedido tiene que seguir abierto
  if v_kind = 'issue' and nullif(btrim(p->>'order'), '') is not null then
    select * into v_order from erp.work_orders where company_id = v_company and code = upper(btrim(p->>'order'));
    if not found then raise exception 'Unknown order: %', p->>'order'; end if;
    perform erp.order_check_move(v_order, v_date);
  end if;
  select coalesce((select m.balance_qty from erp.stock_moves m where m.material_id = v_mat.id order by m.move_date desc, m.seq desc limit 1), 0)
  into v_bal;

  if v_kind = 'purchase' then
    v_amount := round(coalesce((p->>'amount')::numeric, v_qty * (p->>'price')::numeric), 2);
    if v_amount is null or v_amount <= 0 then raise exception 'The purchase needs its amount without taxes'; end if;
  elsif v_kind = 'issue' then
    select * into v_center from erp.cost_centers where company_id = v_company
      and (code = upper(btrim(p->>'center')) or (nullif(btrim(p->>'center'), '') is null and id = v_order.center_id));   -- 0121: el taller del pedido
    if not found then raise exception 'Choose the cost centre of the voucher'; end if;
    if v_center.kind <> 'production' then raise exception 'Materials go to a production centre (not to %)', v_center.code; end if;
    -- sin stock negativo
    if v_qty > v_bal then
      raise exception 'Not enough stock: there are % % of % and the voucher asks for %', v_bal, v_mat.unit, v_mat.code, v_qty;
    end if;
  else
    select * into v_issue from erp.stock_moves where id = nullif(p->>'return_of', '')::uuid and material_id = v_mat.id and kind = 'issue';
    if not found then raise exception 'Choose the issue voucher the material comes back from'; end if;
    select v_issue.qty_input - coalesce(sum(r.qty_input), 0) into v_left from erp.stock_moves r where r.return_of = v_issue.id;
    if v_qty > v_left then raise exception 'That voucher has only % % left to return', v_left, v_mat.unit; end if;
    select * into v_center from erp.cost_centers where id = v_issue.center_id;
    if v_issue.order_id is not null then   -- 0121: vuelve al pedido del vale, si sigue abierto
      select * into v_order from erp.work_orders where id = v_issue.order_id;
      perform erp.order_check_move(v_order, v_date);
    end if;
  end if;

  insert into erp.stock_moves (company_id, material_id, move_date, kind, qty_input, amount_input, center_id, return_of,
                               invoice_id, invoice_line, note, order_id)
  values (v_company, v_mat.id, v_date, v_kind, v_qty, v_amount, v_center.id, v_issue.id,
          nullif(p->>'invoice_id', '')::uuid, (p->>'invoice_line')::smallint, nullif(btrim(p->>'note'), ''), v_order.id)
  returning id into v_id;
  perform erp.stock_revalue(v_mat.id);
  return erp.stock_move_json(v_id);
end $function$
;

-- 0121 · AF-102: el impuesto no recuperable (prorrata o recargo de equivalencia) es precio de compra (NRV 10.ª).
-- La parte de una línea = (cuota + recargo − lo deducible) de su tipo, repartida por base entre las líneas de ese tipo;
-- los céntimos, con redondeo acumulado en el orden de las líneas (interna)
create or replace function erp.stock_line_nondeductible(p_invoice uuid, p_line int)
returns numeric language sql stable security definer set search_path = erp, public as $$
  with l as (select il.line_no, il.tax_code, il.sign * il.amount as amt from erp.invoice_lines il where il.invoice_id = p_invoice),
  t as (select tl.tax_code, tl.tax_amount + coalesce(tl.surcharge_amount, 0) - coalesce(tl.deductible_amount, 0) as nd
        from erp.invoice_tax_lines tl where tl.invoice_id = p_invoice),
  c as (select l.*, t.nd, sum(l.amt) over (partition by l.tax_code order by l.line_no) as cum, sum(l.amt) over (partition by l.tax_code) as tot
        from l join t on t.tax_code = l.tax_code)
  select coalesce((select case when c.tot <> 0 and c.nd <> 0 then round(c.nd * c.cum / c.tot, 2) - round(c.nd * (c.cum - c.amt) / c.tot, 2) else 0 end
                   from c where c.line_no = p_line), 0);
$$;
revoke all on function erp.stock_line_nondeductible(uuid, int) from public, anon, authenticated;

-- 0121 · AF-102: la entrada del kárdex es la base más su parte del impuesto no deducible
CREATE OR REPLACE FUNCTION erp.stock_invoice_lines(p_invoice uuid, p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_inv erp.invoices; l record; n int := 0; x jsonb; i int := 0;
begin
  select * into v_inv from erp.invoices where id = p_invoice;
  if not found or not erp.can_write(v_inv.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    i := i + 1;
    continue when nullif(btrim(x->>'material'), '') is null;
    if v_inv.invoice_type <> 'purchase' then raise exception 'Only received invoices bring material into the warehouse'; end if;
    if v_inv.document_kind <> 'invoice' then raise exception 'A credit memo with material does not enter the warehouse yet: register it without material'; end if;
    if not exists (select 1 from erp.materials m where m.company_id = v_inv.company_id and m.code = upper(btrim(x->>'material'))) then
      raise exception 'Unknown material: %', x->>'material';
    end if;
    if coalesce((x->>'quantity')::numeric, 0) <= 0 then raise exception 'Line %: the material needs its quantity', i; end if;
  end loop;
  for l in select il.*, g.account_no, m.code, m.purchase_account from erp.invoice_lines il
           join erp.gl_accounts g on g.id = il.gl_account_id join erp.materials m on m.id = il.material_id
           where il.invoice_id = p_invoice order by il.line_no loop
    if l.account_no not like l.purchase_account || '%' then
      raise exception 'Line %: material % is bought to account % (not %)', l.line_no, l.code, l.purchase_account, l.account_no;
    end if;
    perform erp.stock_post_move(jsonb_build_object('company_id', v_inv.company_id, 'material_id', l.material_id, 'kind', 'purchase',
      'date', v_inv.posting_date, 'qty', l.quantity, 'amount', l.amount + erp.stock_line_nondeductible(p_invoice, l.line_no), 'invoice_id', p_invoice, 'invoice_line', l.line_no,
      'note', coalesce(l.description, v_inv.description)));
    n := n + 1;
  end loop;
  return n;
end $function$
;

-- 0121 · stock_rows: el código del pedido de cada vale
CREATE OR REPLACE FUNCTION erp.stock_rows(p_material uuid, p_method text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('n', v.n, 'id', v.move_id, 'date', v.move_date, 'kind', v.kind, 'method', v.method,
           'qty_input', m.qty_input, 'qty', v.qty, 'unit_cost', v.unit_cost, 'amount', v.amount,
           'balance_qty', v.balance_qty, 'balance_value', v.balance_value, 'avg_cost', v.avg_cost,
           'lots', v.lots, 'state', v.state, 'center', c.code, 'center_name', c.name, 'center_name_en', c.name_en,
           'return_of', m.return_of, 'return_of_date', ri.move_date, 'order_id', m.order_id, 'order', (select w.code from erp.work_orders w where w.id = m.order_id), 'note', m.note,
           'invoice_id', m.invoice_id, 'invoice_no', i.invoice_no, 'invoice_ext', i.external_document_no,
           'returnable', case when m.kind = 'issue' then m.qty_input - coalesce((select sum(x.qty_input) from erp.stock_moves x where x.return_of = m.id), 0) end)
           order by v.n), '[]')
  from (select row_number() over () as n, s.* from erp.stock_valuate(p_material, p_method) s) v
  join erp.stock_moves m on m.id = v.move_id
  left join erp.cost_centers c on c.id = m.center_id
  left join erp.stock_moves ri on ri.id = m.return_of
  left join erp.invoices i on i.id = m.invoice_id;
$function$
;

-- 0121 · stock_overview: los pedidos abiertos, para el formulario del vale
CREATE OR REPLACE FUNCTION erp.stock_overview(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select case when p_company is null or not erp.can_read(p_company) then null else jsonb_build_object(
    'settings', (select jsonb_build_object('start_date', s.start_date) from erp.stock_settings s where s.company_id = p_company),
    'methods', coalesce((select jsonb_agg(jsonb_build_object('year', m.year, 'method', m.method) order by m.year)
                         from erp.stock_methods m where m.company_id = p_company), '[]'),
    'materials', coalesce((select jsonb_agg(jsonb_build_object('code', ma.code, 'name', ma.name, 'name_en', ma.name_en, 'unit', ma.unit,
                     'stock_account', ma.stock_account, 'purchase_account', ma.purchase_account,
                     'balance_qty', coalesce(l.balance_qty, 0), 'balance_value', coalesce(l.balance_value, 0), 'avg_cost', l.avg_cost,
                     'last_date', l.move_date, 'moves', (select count(*) from erp.stock_moves x where x.material_id = ma.id))
                     order by ma.sort, ma.code)
                   from erp.materials ma
                   left join lateral (select m.balance_qty, m.balance_value, m.avg_cost, m.move_date from erp.stock_moves m
                                      where m.material_id = ma.id order by m.move_date desc, m.seq desc limit 1) l on true
                   where ma.company_id = p_company), '[]'),
    'centers', coalesce((select jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code)
                         from erp.cost_centers c where c.company_id = p_company and c.kind = 'production'), '[]'),
    'months', coalesce((select jsonb_agg(jsonb_build_object('year', s.year, 'month', s.month, 'status', s.status) order by s.year, s.month)
                        from erp.stock_months s where s.company_id = p_company), '[]'),
    'last_move', (select max(m.move_date) from erp.stock_moves m where m.company_id = p_company),
    -- 0121: los pedidos abiertos (un vale puede ir a uno de ellos)
    'orders', coalesce((select jsonb_agg(jsonb_build_object('code', w.code, 'description', w.description, 'description_en', w.description_en,
                         'center', (select c.code from erp.cost_centers c where c.id = w.center_id)) order by w.code)
                       from erp.work_orders w where w.company_id = p_company and w.status = 'open'), '[]')) end;
$function$
;

-- 0121 · el asiento del cierre de pedidos no es manual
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
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- 0121 · AF-105: post_inventory rechaza la 31 / 32 con el almacén activo (y no las pide)
CREATE OR REPLACE FUNCTION erp.post_inventory(p jsonb)
 RETURNS TABLE(count_id uuid, entry_no integer, variation numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'count_date')::date;
  v_fy      uuid;
  v_entry   uuid;
  v_count   uuid;
  x         jsonb;
  g         erp.gl_accounts;
  v_init    numeric; v_final numeric; v_imp numeric; v_prev numeric;
  v_var     uuid; v_alw uuid;
  v_n       int := 0;
  v_total   numeric := 0;
  v_no      int;
  v_missing text;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register inventories in this company'; end if;
  if v_date is null then raise exception 'The count date is required'; end if;
  v_fy := erp.adjust_fiscal_year(v_company, v_date);
  if exists (select 1 from erp.inventory_counts c where c.fiscal_year_id = v_fy and c.status = 'posted') then
    raise exception 'The inventory of this fiscal year is already posted: undo it first';
  end if;
  if jsonb_array_length(coalesce(p->'lines', '[]')) = 0 then raise exception 'The inventory needs at least one stock account'; end if;
  -- todas las cuentas con saldo tienen que estar en el recuento
  -- 0121 · AF-105: con el almacén activo, la 31 y la 32 las recoge cada mes el cierre de almacén (desde el kárdex);
  -- el inventario del cierre no las registra otra vez
  if erp.stock_active(v_company, extract(year from v_date)::int, extract(month from v_date)::int)
     and exists (select 1 from jsonb_array_elements(p->'lines') l where l->>'account_no' ~ '^3[12]') then
    raise exception 'With the warehouse active, accounts 31 and 32 come from the monthly warehouse close (the kardex): leave them out of the year-end count';
  end if;
  select string_agg(i.account_no, ', ') into v_missing from erp.inventory_preview(v_company, v_date) i
  where i.initial_value <> 0 and i.account_no not in (select l->>'account_no' from jsonb_array_elements(p->'lines') l)
    and not (i.account_no ~ '^3[12]' and erp.stock_active(v_company, extract(year from v_date)::int, extract(month from v_date)::int));
  if v_missing is not null then raise exception 'Include every stock account with a balance in the count: %', v_missing; end if;

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (v_company, v_fy, v_date, 'Regularización de existencias al ' || to_char(v_date, 'DD/MM/YYYY'))
  returning id into v_entry;
  insert into erp.inventory_counts (company_id, fiscal_year_id, count_date, entry_id)
  values (v_company, v_fy, v_date, v_entry) returning id into v_count;

  for x in select * from jsonb_array_elements(p->'lines') loop
    select * into g from erp.gl_accounts
    where company_id = v_company and account_no = x->>'account_no' and account_type = 'posting';
    if not found or g.account_no !~ '^3[0-6]' then raise exception 'Account % is not a stock account (30-36)', x->>'account_no'; end if;
    v_final := round(coalesce((x->>'final_value')::numeric, 0), 2);
    v_imp := round(coalesce((x->>'impairment')::numeric, 0), 2);
    if v_final < 0 or v_imp < 0 then raise exception 'The count and the impairment cannot be negative'; end if;
    if v_imp > v_final then raise exception 'The impairment of % cannot exceed its value (%)', g.account_no, v_final; end if;
    v_init := erp.account_balance_in_year(g.id, v_fy, v_date);
    v_var := erp.inventory_account(v_company, g.account_no, 'variation');
    v_alw := erp.inventory_account(v_company, g.account_no, 'allowance');
    v_prev := -erp.account_balance_in_year(v_alw, v_fy, v_date);
    -- baja de la existencia inicial y alta de la final
    if v_init <> 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, v_company, v_n + 1, v_var, greatest(v_init, 0), greatest(-v_init, 0), 'Existencia inicial · ' || g.name),
        (v_entry, v_company, v_n + 2, g.id, greatest(-v_init, 0), greatest(v_init, 0), 'Existencia inicial · ' || g.name);
      v_n := v_n + 2;
    end if;
    if v_final > 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, v_company, v_n + 1, g.id, v_final, 0, 'Existencia final · ' || g.name),
        (v_entry, v_company, v_n + 2, v_var, 0, v_final, 'Existencia final · ' || g.name);
      v_n := v_n + 2;
    end if;
    -- deterioro: se revierte el anterior y se dota el nuevo
    if v_prev > 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, v_company, v_n + 1, v_alw, v_prev, 0, 'Reversión del deterioro anterior · ' || g.name),
        (v_entry, v_company, v_n + 2, erp.inventory_account(v_company, g.account_no, 'reversal'), 0, v_prev, 'Reversión del deterioro anterior · ' || g.name);
      v_n := v_n + 2;
    end if;
    if v_imp > 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, v_company, v_n + 1, erp.inventory_account(v_company, g.account_no, 'expense'), v_imp, 0, 'Deterioro · ' || g.name),
        (v_entry, v_company, v_n + 2, v_alw, 0, v_imp, 'Deterioro · ' || g.name);
      v_n := v_n + 2;
    end if;
    insert into erp.inventory_count_lines (count_id, company_id, stock_account_id, variation_account_id, initial_value, final_value, impairment, prev_impairment)
    values (v_count, v_company, g.id, v_var, v_init, v_final, v_imp, v_prev);
    v_total := v_total + v_final - v_init;
  end loop;
  if v_n = 0 then raise exception 'Nothing to post: every stock account is zero'; end if;
  v_no := erp.adjust_finish(v_entry);
  count_id := v_count; entry_no := v_no; variation := v_total;
  return next;
end $function$
;

-- 0121 · load_case: el caso «Imprenta Tabaiba Azul» tiene su cargador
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

-- ---------------------------------------------------------------------
-- 8) El caso «Imprenta Tabaiba Azul, S. L. (ficticia)»: mayo de 2026 (§3 del diseño)
-- ---------------------------------------------------------------------
--   Tasa 2026: 96.000 (fijos 72.000 + variables 24.000) / 4.800 h de máquina = 20 €/h (15 + 5).
--   P-101 Catálogos: vales 2.100 − 100, 150 h de MO, 140 h de máquina → 7.050 (precio 9.500, margen 2.450).
--   P-102 Carteles: vales 1.050, 90 h y 60 h → 3.600 (precio 4.800, margen 1.200).
--   P-103 Folletos: vales 2.650, 180 h y 160 h → 8.550, sin terminar a 31-05 (330 D / 710 H 8.550).
--   Indirectos reales 7.950 (fijos 6.100 + variables 1.850), aplicados 7.200: subactividad 610 y resto 140 (1,9 %).
--   Resultado de gestión = PyG contable = 1.400.
insert into erp.cases (key, sort, title, title_en, description, description_en, tax_territory, legal_form, year, company_name) values
('imprenta_tabaiba', 30, 'Imprenta Tabaiba Azul, S. L. (ficticia) · el coste de cada pedido',
 'Imprenta Tabaiba Azul, S. L. (fictitious) · the cost of each order',
 'Imprenta de Tenerife (IGIC), mayo de 2026. Cada encargo es distinto, así que el coste se calcula por pedido: el papel y la tinta salen del almacén con vales al pedido, la mano de obra va por horas y los gastos generales se aplican con una tasa fijada a principio de año (20 € por hora de máquina). Tres pedidos: catálogos y carteles se entregan y se venden; los folletos siguen en la máquina a 31 de mayo y van al balance como producción en curso (330). Al cerrar el mes, 610 € de subactividad van a gasto y 140 € aplicados de menos, al coste de ventas. En «hasta el cierre», el cierre del mes lo haces tú.',
 'A print shop in Tenerife (IGIC), May 2026. Each job is different, so the cost is worked out per order: paper and ink leave the warehouse with vouchers to the order, labour goes by hours and overhead is applied with a rate set at the start of the year (€20 per machine hour). Three orders: catalogues and posters are delivered and sold; the leaflets are still on the press on 31 May and go to the balance sheet as work in progress (330). At month end, €610 of idle capacity goes to expense and €140 under-applied goes to cost of sales. In «until closing», you close the month.',
 'canary_islands', 'sl', 2026, 'Imprenta Tabaiba Azul, S. L. (ficticia)')
on conflict (key) do update set sort = excluded.sort, title = excluded.title, title_en = excluded.title_en, description = excluded.description,
  description_en = excluded.description_en, tax_territory = excluded.tax_territory, legal_form = excluded.legal_form, year = excluded.year,
  company_name = excluded.company_name;

delete from erp.case_steps where case_key = 'imprenta_tabaiba';
insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('imprenta_tabaiba', 1, 'year', '2 de enero', '2 January', 'Constitución con 40.000 € de capital', 'Incorporation with €40,000 of share capital',
 '572 a 100 · 40.000', 'La sociedad nace con el capital en el banco. El caso practica mayo: de enero a abril no se carga nada.',
 'The company starts with the capital in the bank. The case practises May: nothing is loaded from January to April.', 'equity', null),
('imprenta_tabaiba', 2, 'year', 'Antes de empezar 2026', 'Before 2026 starts', 'La tasa predeterminada de gastos generales', 'The predetermined overhead rate',
 'Sin asiento', 'Presupuesto de indirectos de 2026: 96.000 € (72.000 fijos y 24.000 variables). Capacidad normal: 4.800 horas de máquina al año. Tasa: 96.000 / 4.800 = 20 € por hora de máquina (15 fija y 5 variable). Se fija antes de empezar el año porque un presupuesto no puede esperar al gasto real del mes.',
 '2026 overhead budget: €96,000 (72,000 fixed and 24,000 variable). Normal capacity: 4,800 machine hours a year. Rate: 96,000 / 4,800 = €20 per machine hour (15 fixed and 5 variable). It is set before the year starts because a quote cannot wait for the real cost of the month.', 'orders', null),
('imprenta_tabaiba', 3, 'year', '4 de mayo', '4 May', 'Compra de papel y tinta', 'Purchase of paper and ink',
 '601 y 472 a 400 · 5.700 + IGIC', '3.200 kg de papel a 1,50 €/kg (4.800) y 36 kg de tinta a 25 €/kg (900). La factura va a la 601 y, como lleva material y cantidad, cada línea entra en el kárdex.',
 '3,200 kg of paper at €1.50/kg (4,800) and 36 kg of ink at €25/kg (900). The invoice goes to 601 and, as it carries material and quantity, each line enters the kardex.', 'invoices', null),
('imprenta_tabaiba', 4, 'year', '5 a 18 de mayo', '5 to 18 May', 'Vales a los pedidos y una devolución', 'Vouchers to the orders and a return',
 'Sin asiento (kárdex)', 'El material sale del almacén con un vale que dice a qué pedido va: catálogos 2.100 (y luego devuelven 4 kg de tinta, 100 €), carteles 1.050 y folletos 2.650. El almacén se queda a cero.',
 'Material leaves the warehouse with a voucher that says which order it goes to: catalogues 2,100 (later 4 kg of ink come back, €100), posters 1,050 and leaflets 2,650. The warehouse ends at zero.', 'stock', null),
('imprenta_tabaiba', 5, 'year', 'Mayo', 'May', 'Horas de mano de obra y de máquina', 'Labour and machine hours',
 'Sin asiento', 'Cada parte de trabajo dice el pedido, las horas de las personas y las horas de la máquina. Catálogos: 150 y 140. Carteles: 90 y 60. Folletos: 180 y 160. En total, 420 horas de mano de obra y 360 de máquina.',
 'Each time sheet says the order, the people hours and the machine hours. Catalogues: 150 and 140. Posters: 90 and 60. Leaflets: 180 and 160. In total, 420 labour hours and 360 machine hours.', 'orders', null),
('imprenta_tabaiba', 6, 'year', '20 y 27 de mayo', '20 and 27 May', 'Entrega y factura de catálogos y carteles', 'Delivery and invoice of catalogues and posters',
 '430 a 701 y 477 · 14.300 + IGIC', 'El contrato dice que el cliente paga a la entrega, sin derecho de cobro por lo hecho antes (NRV 14.ª): el ingreso se reconoce al entregar. Catálogos 9.500 y carteles 4.800.',
 'The contract says the customer pays on delivery, with no right to payment for the work done before (NRV 14): revenue is recognised on delivery. Catalogues 9,500 and posters 4,800.', 'invoices', null),
('imprenta_tabaiba', 7, 'year', '31 de mayo', '31 May', 'Renting de la impresora, energía, mantenimiento y seguro', 'Press leasing, energy, maintenance and insurance',
 '621, 622, 625 y 628 · 5.950', 'Gastos generales de fábrica: el renting (3.500) y el seguro (600) son fijos; la energía (1.250) y el mantenimiento (600), variables: suben con las horas de máquina.',
 'Factory overhead: leasing (3,500) and insurance (600) are fixed; energy (1,250) and maintenance (600) are variable: they rise with machine hours.', 'invoices', null),
('imprenta_tabaiba', 8, 'year', '31 de mayo', '31 May', 'Nóminas de mayo', 'May payroll',
 '640 a 572 · 8.300', 'Simplificado, sin recibos: 6.300 de mano de obra directa (los que imprimen: 420 horas, 15 €/h) y 2.000 del encargado del taller, que es indirecto fijo.',
 'Simplified, without payslips: 6,300 of direct labour (the printers: 420 hours, €15/h) and 2,000 for the workshop supervisor, a fixed overhead.', 'entries', null),
('imprenta_tabaiba', 9, 'year', '31 de mayo', '31 May', 'Gestoría de mayo', 'May accounting services',
 '623 y 472 a 410 (y 4751) · 1.500', 'Es administración: no es coste de los pedidos. Va directa a la cuenta de resultados.',
 'It is administration: not a cost of the orders. It goes straight to the P&L.', 'invoices', null),
('imprenta_tabaiba', 10, 'closing', '31 de mayo', '31 May', 'Cerrar el mes de pedidos', 'Close the order month',
 '330 a 710 · 8.550', 'Indirectos reales 7.950, aplicados 7.200. Se trabajó por debajo de lo normal (360 de 400 horas): 610 de subactividad van a gasto. Quedan 140 aplicados de menos (1,9 %): como no llega al 5 %, van al coste de ventas. Los folletos siguen en la máquina: van al balance (330) por su coste, 8.550.',
 'Real overhead 7,950, applied 7,200. The shop worked below normal (360 of 400 hours): 610 of idle capacity goes to expense. 140 remain under-applied (1.9 %): below 5 %, so they go to cost of sales. The leaflets are still on the press: they go to the balance sheet (330) at their cost, 8,550.', 'orders', null);

-- El cargador (lo llama erp.load_case, que ya ha comprobado quién lo carga y que la empresa está vacía)
create or replace function erp.order_case_tabaiba(e uuid, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare c text; papel uuid; rent uuid; sumi uuid; gest uuid; cli1 uuid; cli2 uuid; cli3 uuid; f1 uuid; f2 uuid; v jsonb;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '60100001:Compras de materias primas', '62100001:Renting de la impresora',
    '62200001:Mantenimiento de la maquinaria', '62300001:Gestoría', '62500001:Primas de seguros', '62800001:Energía',
    '64000001:Sueldos del taller (mano de obra directa)', '64000002:Sueldo del encargado del taller',
    '70100001:Ventas de trabajos de imprenta', '33000001:Productos en curso', '71000001:Variación de existencias de productos en curso'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  select partner_id into papel from erp.create_partner(e, 'vendor',   'Papelera Ficticia del Atlántico SL',  'B38201018');
  select partner_id into rent  from erp.create_partner(e, 'vendor',   'Renting Ficticio de Maquinaria SL',   'B38202024');
  select partner_id into sumi  from erp.create_partner(e, 'creditor', 'Servicios Ficticios del Polígono SL', 'B38203030');
  select partner_id into gest  from erp.create_partner(e, 'creditor', 'Gestoría Ficticia Dorta',             erp.syn_nif(38204040));
  select partner_id into cli1  from erp.create_partner(e, 'customer', 'Editorial Ficticia Drago SL',         'B38205050');
  select partner_id into cli2  from erp.create_partner(e, 'customer', 'Eventos Ficticios Insulares SL',      'B38206066');
  select partner_id into cli3  from erp.create_partner(e, 'customer', 'Viajes Ficticios Teide SL',           'B38207072');

  -- 1. Constitución
  perform erp.equity_incorporation(jsonb_build_object('company_id', e, 'date', '2026-01-02', 'capital', 40000, 'bank_account_no', '57200001'));
  perform erp.case_mark(e, 1);
  -- 2. La tasa predeterminada de 2026 (fijada antes de empezar el año)
  perform erp.save_overhead_rate(jsonb_build_object('company_id', e, 'year', 2026, 'budget_fixed', 72000, 'budget_variable', 24000, 'normal_hours', 4800));
  -- El taller (centro de producción), el almacén y los materiales
  insert into erp.cost_centers (company_id, code, name, name_en, description, description_en, kind, sort)
  values (e, '01', 'Taller de impresión', 'Print workshop', 'Imprime, corta y encuaderna los pedidos', 'Prints, cuts and binds the orders', 'production', 10)
  on conflict (company_id, code) do nothing;
  perform erp.save_stock_settings(jsonb_build_object('company_id', e, 'start_date', '2026-05-01', 'year', 2026, 'method', 'average'));
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'PAPEL', 'name', 'Papel', 'name_en', 'Paper', 'unit', 'kg',
    'stock_account', '310', 'purchase_account', '601', 'sort', 10));
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'TINTA', 'name', 'Tinta', 'name_en', 'Ink', 'unit', 'kg',
    'stock_account', '310', 'purchase_account', '601', 'sort', 20));
  -- Los tres pedidos de mayo: el cliente paga a la entrega (sin derecho de cobro por lo hecho antes, NRV 14.ª)
  perform erp.save_work_order(jsonb_build_object('company_id', e, 'code', 'P-101', 'description', 'Catálogos', 'description_en', 'Catalogues',
    'partner', cli1, 'center', '01', 'price', 9500, 'start_date', '2026-05-04'));
  perform erp.save_work_order(jsonb_build_object('company_id', e, 'code', 'P-102', 'description', 'Carteles', 'description_en', 'Posters',
    'partner', cli2, 'center', '01', 'price', 4800, 'start_date', '2026-05-04'));
  perform erp.save_work_order(jsonb_build_object('company_id', e, 'code', 'P-103', 'description', 'Folletos', 'description_en', 'Leaflets',
    'partner', cli3, 'center', '01', 'price', 12000, 'start_date', '2026-05-11'));
  -- 3. Compra de papel y tinta (la factura con material crea las entradas del kárdex)
  perform erp.case_invoice(e, 'purchase', papel, '2026-05-04', 'PA-51', 'Papel y tinta de mayo',
    '[{"account_no": "60100001", "amount": 4800, "tax_code": "IGIC7", "description": "Papel · 3.200 kg a 1,50", "material": "PAPEL", "quantity": 3200},
      {"account_no": "60100001", "amount": 900, "tax_code": "IGIC7", "description": "Tinta · 36 kg a 25,00", "material": "TINTA", "quantity": 36}]');
  perform erp.case_mark(e, 3);
  -- 4. Vales a los pedidos y una devolución (el almacén se queda a cero)
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'PAPEL', 'kind', 'issue', 'date', '2026-05-05', 'qty', 1200, 'order', 'P-101', 'note', 'Catálogos'));
  v := erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'TINTA', 'kind', 'issue', 'date', '2026-05-05', 'qty', 12, 'order', 'P-101', 'note', 'Catálogos'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'PAPEL', 'kind', 'issue', 'date', '2026-05-08', 'qty', 500, 'order', 'P-102', 'note', 'Carteles'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'TINTA', 'kind', 'issue', 'date', '2026-05-08', 'qty', 12, 'order', 'P-102', 'note', 'Carteles'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'TINTA', 'kind', 'return', 'date', '2026-05-12', 'qty', 4, 'return_of', v->>'id', 'note', 'Sobra de los catálogos'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'PAPEL', 'kind', 'issue', 'date', '2026-05-18', 'qty', 1500, 'order', 'P-103', 'note', 'Folletos'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'TINTA', 'kind', 'issue', 'date', '2026-05-18', 'qty', 16, 'order', 'P-103', 'note', 'Folletos'));
  -- 5. Horas de mano de obra y de máquina (partes de trabajo)
  perform erp.post_order_hours(jsonb_build_object('company_id', e, 'order', h.o, 'date', h.d, 'labour_hours', h.l, 'machine_hours', h.m, 'note', 'Parte de trabajo'))
  from (values ('P-101', '2026-05-08', 80, 75), ('P-101', '2026-05-15', 70, 65), ('P-102', '2026-05-22', 90, 60),
               ('P-103', '2026-05-22', 100, 90), ('P-103', '2026-05-29', 80, 70)) as h(o, d, l, m);
  -- 6. Entrega y factura de catálogos y carteles
  f1 := erp.case_invoice(e, 'sale', cli1, '2026-05-20', null, 'Pedido P-101 · catálogos',
    '[{"account_no": "70100001", "amount": 9500, "tax_code": "IGIC7", "description": "Catálogos (pedido P-101)"}]');
  perform erp.set_order_status(jsonb_build_object('company_id', e, 'order', 'P-101', 'status', 'delivered', 'date', '2026-05-20', 'invoice_id', f1));
  f2 := erp.case_invoice(e, 'sale', cli2, '2026-05-27', null, 'Pedido P-102 · carteles',
    '[{"account_no": "70100001", "amount": 4800, "tax_code": "IGIC7", "description": "Carteles (pedido P-102)"}]');
  perform erp.set_order_status(jsonb_build_object('company_id', e, 'order', 'P-102', 'status', 'delivered', 'date', '2026-05-27', 'invoice_id', f2));
  perform erp.case_mark(e, 6);
  -- 7. Gastos generales de fábrica
  perform erp.case_invoice(e, 'purchase', rent, '2026-05-31', 'RM-5', 'Renting de la impresora · mayo',
    '[{"account_no": "62100001", "amount": 3500, "tax_code": "IGIC7"}]');
  perform erp.case_invoice(e, 'purchase', sumi, '2026-05-31', 'SP-5', 'Energía y mantenimiento · mayo',
    '[{"account_no": "62800001", "amount": 1250, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62200001", "amount": 600, "tax_code": "IGIC7", "description": "Mantenimiento de la impresora"}]');
  perform erp.case_entry(e, '2026-05-31', 'Seguro del taller · mayo', '[["62500001", 600, 0], ["57200001", 0, 600]]');
  perform erp.case_mark(e, 7);
  -- 8. Nóminas (simplificado: sin recibos, pagadas en el mes)
  perform erp.case_entry(e, '2026-05-31', 'Nóminas de mayo (simplificado: mano de obra directa y encargado)',
    '[["64000001", 6300, 0], ["64000002", 2000, 0], ["57200001", 0, 8300]]');
  perform erp.case_mark(e, 8);
  -- 9. Gestoría (administración, con retención)
  perform erp.case_invoice(e, 'purchase', gest, '2026-05-31', 'GD-5', 'Gestoría de mayo',
    '[{"account_no": "62300001", "amount": 1500, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 9);
  -- Los costes reales del mes (sin el material): MO directa, indirectos fijos y variables, administración
  perform erp.save_order_month_costs(jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'lines', '[
    {"concept": "labour", "account": "64000001", "description": "Mano de obra directa (420 h)", "amount": 6300},
    {"concept": "overhead_fixed", "account": "62100001", "description": "Renting de la impresora", "amount": 3500},
    {"concept": "overhead_fixed", "account": "64000002", "description": "Encargado del taller", "amount": 2000},
    {"concept": "overhead_fixed", "account": "62500001", "description": "Seguro del taller", "amount": 600},
    {"concept": "overhead_variable", "account": "62800001", "description": "Energía", "amount": 1250},
    {"concept": "overhead_variable", "account": "62200001", "description": "Mantenimiento", "amount": 600},
    {"concept": "admin", "account": "62300001", "description": "Gestoría", "amount": 1500}]'::jsonb));
  -- 10. Cierre del mes (en «hasta el cierre», lo hace quien estudia)
  if p_mode = 'full' then
    perform erp.order_month_close(e, 2026, 5);
  end if;
end $$;
revoke all on function erp.order_case_tabaiba(uuid, text) from public, anon;
grant execute on function erp.order_case_tabaiba(uuid, text) to authenticated;
