-- =====================================================================
-- 0135 · v0.96.0 · CASO 5 DE 5: una asesoría (ADR 0107)
-- ---------------------------------------------------------------------
-- Diseño v0.96.0 (22-12-2026). Cuatro piezas que sirven a cualquier empresa de servicios:
--   P1 · Partes de horas: puestos con su coste y su tarifa (erp.rate_cards), personas (erp.service_staff), trabajos
--        (erp.service_jobs) y horas (erp.timesheets). A fin de mes, erp.wip_month_end lleva a la 4309 lo hecho y sin facturar, a
--        tarifa estándar, contra la 705 del trabajo. erp.bill_hours factura: da de baja la 4309 y la diferencia va a la 705.
--        Los contratos de la v0.95.0 también pueden medir el avance en horas.
--   P2 · Facturas periódicas (erp.recurring_invoices, erp.run_recurring): un mes no se factura dos veces.
--   P3 · Suplidos: erp.post_outlay (440 a 572) y su línea en la factura, fuera de la base, sin impuesto ni retención.
--   P4 · Ficha del sector, plantilla de asesoría: coste por hora, rentabilidad por trabajo y por cliente, capacidad ociosa,
--        utilización y realización (erp.service_profitability y erp.advisory_kpis, desde erp.sector_kpis).
-- AF-142 (opción B): un contrato pregunta si el cliente es promotor o contratista y si la obra es de edificación. Solo con dos
--   síes la venta va con inversión del sujeto pasivo (IGIC_ISP_V).
-- Criterios del diseño, PENDIENTES DE VALIDAR por Diosvely (AF-143, ADR 0107).
-- El caso «Asesores Mareta Alta, S. L. (ficticio)»: Tenerife, año 2026 (erp.advisory_case_mareta).
-- Pruebas: fase 119 (nueva), fase 118 (AF-142) y fase 80 (parámetro job_id). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
-- P1 · Un puesto: lo que cuesta una persona al mes, las horas que tiene y su tarifa. Un cambio es una fila nueva, desde su fecha.
create table if not exists erp.rate_cards (
  id             uuid primary key default gen_random_uuid(),
  company_id     uuid not null references erp.companies (id) on delete cascade,
  code           text not null check (code ~ '^[0-9A-Z]{1,8}$'),
  name           text not null check (length(btrim(name)) between 1 and 60),
  name_en        text,
  valid_from     date not null,
  monthly_cost   numeric(12, 2) not null check (monthly_cost >= 0),      -- de una persona, con la Seguridad Social de la empresa
  monthly_hours  numeric(6, 2) not null check (monthly_hours > 0 and monthly_hours <= 744),
  standard_rate  numeric(10, 2) not null check (standard_rate > 0),      -- € por hora
  sort           int not null default 0,
  created_by     uuid default auth.uid(),
  created_at     timestamptz not null default now(),
  unique (company_id, code, valid_from)
);
comment on table erp.rate_cards is 'Grades of a service firm: monthly cost and hours of one person and standard hourly rate, from a date';

create table if not exists erp.service_staff (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  code        text not null check (code ~ '^[0-9A-Z]{1,8}$'),
  name        text not null check (length(btrim(name)) between 1 and 80),
  grade       text not null,                      -- código del puesto (erp.rate_cards.code)
  start_date  date not null,
  end_date    date check (end_date >= start_date),
  created_at  timestamptz not null default now(),
  unique (company_id, code)
);
comment on table erp.service_staff is 'People who record hours: name, grade and the dates they work';

-- Un trabajo: iguala, por horas, contrato a precio cerrado u otro. Cada uno con su cuenta de ingresos (705)
create table if not exists erp.service_jobs (
  id                 uuid primary key default gen_random_uuid(),
  company_id         uuid not null references erp.companies (id) on delete cascade,
  code               text not null check (code ~ '^[0-9A-Z]{1,8}$'),
  name               text not null check (length(btrim(name)) between 1 and 80),
  name_en            text,
  kind               text not null check (kind in ('retainer', 'hourly', 'contract', 'other')),
  partner_id         uuid references erp.business_partners (id) on delete cascade,   -- vacío: un trabajo para varios clientes
  contract_id        uuid unique references erp.contracts (id) on delete cascade,
  tax_code           text references erp.tax_codes (code),
  income_account_id  uuid not null references erp.gl_accounts (id) on delete cascade,
  asset_account_id   uuid references erp.gl_accounts (id) on delete cascade,         -- 4309x: hecho y sin facturar
  sort               int not null default 0,
  status             text not null default 'open' check (status in ('open', 'closed')),
  created_by         uuid default auth.uid(),
  created_at         timestamptz not null default now(),
  unique (company_id, code),
  check (kind <> 'hourly' or (partner_id is not null and asset_account_id is not null)),
  check ((kind = 'contract') = (contract_id is not null))
);
comment on table erp.service_jobs is 'Jobs of a service firm (retainer, hourly, fixed-price contract, other), each with its own income account';

-- La factura de un trabajo por horas: qué horas, a qué tarifa y por cuánto
create table if not exists erp.job_bills (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies (id) on delete cascade,
  job_id           uuid not null references erp.service_jobs (id) on delete cascade,
  invoice_id       uuid not null unique references erp.invoices (id) on delete cascade,
  bill_date        date not null,
  hours            numeric(10, 2) not null,
  standard_amount  numeric(15, 2) not null,      -- las horas a tarifa estándar
  wip_amount       numeric(15, 2) not null,      -- lo que sale de la 4309
  amount           numeric(15, 2) not null check (amount > 0),   -- lo facturado, sin impuesto
  created_at       timestamptz not null default now()
);
comment on table erp.job_bills is 'Invoices of hourly jobs: hours, standard value, work in progress released and billed amount';

create table if not exists erp.timesheets (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  staff_id    uuid not null references erp.service_staff (id) on delete cascade,
  work_date   date not null,
  job_id      uuid references erp.service_jobs (id) on delete cascade,        -- vacío: tiempo interno
  partner_id  uuid references erp.business_partners (id) on delete cascade,
  hours       numeric(5, 2) not null check (hours > 0 and hours <= 24),
  billable    boolean not null default true,
  note        text,
  bill_id     uuid references erp.job_bills (id) on delete set null,
  created_by  uuid default auth.uid(),
  created_at  timestamptz not null default now(),
  check (job_id is not null or not billable)
);
comment on table erp.timesheets is 'Hours by person, day, job and customer; billable or not';

-- Cada fin de mes de los trabajos por horas
create table if not exists erp.job_months (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  job_id      uuid not null references erp.service_jobs (id) on delete cascade,
  year        int not null,
  month       int not null check (month between 1 and 12),
  hours       numeric(10, 2) not null,           -- hechas y sin facturar a fin de mes
  amount      numeric(15, 2) not null,           -- a tarifa estándar: el saldo de la 4309
  move        numeric(15, 2) not null,           -- lo apuntado en el mes
  entry_ids   uuid[] not null default '{}',
  updated_at  timestamptz not null default now(),
  unique (job_id, year, month)
);
comment on table erp.job_months is 'Month-end work in progress of hourly jobs at standard rate (4309 against 705)';

-- Los contratos: en qué se mide el avance (costes u horas) y las dos preguntas de la inversión del sujeto pasivo (AF-142)
alter table erp.contracts add column if not exists measure text not null default 'cost' check (measure in ('cost', 'hours'));
alter table erp.contracts add column if not exists customer_promoter boolean not null default false;
alter table erp.contracts add column if not exists building_work boolean not null default false;
comment on column erp.contracts.measure is 'What progress is measured in: cost (euros) or hours. With hours, estimated_cost and cost of its revisions and months are hours';
comment on column erp.contracts.customer_promoter is 'The customer is a business acting as developer or main contractor of the work (AF-142)';
comment on column erp.contracts.building_work is 'The work is the construction or refurbishment of a building, or land development (AF-142)';
-- los contratos que ya usaban la inversión del sujeto pasivo se dieron de alta con ese criterio
update erp.contracts set customer_promoter = true, building_work = true where tax_code = 'IGIC_ISP_V' and not (customer_promoter and building_work);

-- P2 · Una factura que se repite cada mes
create table if not exists erp.recurring_invoices (
  id                uuid primary key default gen_random_uuid(),
  company_id        uuid not null references erp.companies (id) on delete cascade,
  partner_id        uuid not null references erp.business_partners (id) on delete cascade,
  job_id            uuid references erp.service_jobs (id) on delete set null,
  description       text not null check (length(btrim(description)) between 1 and 120),
  gl_account_id     uuid not null references erp.gl_accounts (id) on delete cascade,
  amount            numeric(15, 2) not null check (amount > 0),        -- al mes, sin impuesto
  tax_code          text not null references erp.tax_codes (code),
  withholding_code  text references erp.withholding_codes (code),
  day               int not null default 1 check (day between 1 and 31),   -- 31: el último día del mes
  start_date        date not null,
  end_date          date check (end_date >= start_date),
  created_by        uuid default auth.uid(),
  created_at        timestamptz not null default now()
);
comment on table erp.recurring_invoices is 'Sales invoices issued every month: retainers, rents, subscriptions, maintenance';

create table if not exists erp.recurring_runs (
  company_id    uuid not null references erp.companies (id) on delete cascade,
  recurring_id  uuid not null references erp.recurring_invoices (id) on delete cascade,
  year          int not null,
  month         int not null check (month between 1 and 12),
  invoice_id    uuid not null references erp.invoices (id) on delete cascade,
  primary key (recurring_id, year, month)       -- el mes no se factura dos veces
);
comment on table erp.recurring_runs is 'Which invoice each recurring invoice produced in each month';

-- P3 · Suplidos: lo pagado en nombre y por cuenta del cliente, y en qué factura se le pide
create table if not exists erp.outlays (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  partner_id   uuid not null references erp.business_partners (id) on delete cascade,
  outlay_date  date not null,
  amount       numeric(15, 2) not null check (amount > 0),
  description  text not null check (length(btrim(description)) between 1 and 120),
  document_no  text,                              -- la factura del notario o del registro, a nombre del cliente
  account_id   uuid not null references erp.gl_accounts (id) on delete cascade,     -- 440x
  entry_id     uuid not null references erp.journal_entries (id) on delete cascade,
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now()
);
comment on table erp.outlays is 'Payments made in the name and on behalf of a customer (440), to be recovered in an invoice';

create table if not exists erp.outlay_bills (
  company_id  uuid not null references erp.companies (id) on delete cascade,
  outlay_id   uuid not null references erp.outlays (id) on delete cascade,
  invoice_id  uuid not null references erp.invoices (id) on delete cascade,
  amount      numeric(15, 2) not null check (amount > 0),
  primary key (outlay_id, invoice_id)
);
comment on table erp.outlay_bills is 'Which invoice recovers each outlay';
alter table erp.invoices add column if not exists outlay_amount numeric(15, 2) not null default 0 check (outlay_amount >= 0);
comment on column erp.invoices.outlay_amount is 'Outlays recovered with the invoice: outside the tax base and outside total_amount';

-- P4 · la plantilla de asesoría
do $$ declare c text; begin
  for c in select conname from pg_constraint where conrelid = 'erp.business_facts'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%template%' loop
    execute format('alter table erp.business_facts drop constraint %I', c);
  end loop;
  alter table erp.business_facts add constraint business_facts_template_check check (template in ('retail', 'hotel', 'online', 'construction', 'advisory'));
end $$;

create index if not exists service_jobs_partner_idx on erp.service_jobs (partner_id);
create index if not exists service_jobs_tax_idx on erp.service_jobs (tax_code);
create index if not exists service_jobs_income_idx on erp.service_jobs (income_account_id);
create index if not exists service_jobs_asset_idx on erp.service_jobs (asset_account_id);
create index if not exists job_bills_company_idx on erp.job_bills (company_id);
create index if not exists job_bills_job_idx on erp.job_bills (job_id, bill_date);
create index if not exists timesheets_company_idx on erp.timesheets (company_id, work_date);
create index if not exists timesheets_staff_idx on erp.timesheets (staff_id, work_date);
create index if not exists timesheets_job_idx on erp.timesheets (job_id, work_date);
create index if not exists timesheets_partner_idx on erp.timesheets (partner_id);
create index if not exists timesheets_bill_idx on erp.timesheets (bill_id);
create index if not exists job_months_company_idx on erp.job_months (company_id, year, month);
create index if not exists recurring_invoices_company_idx on erp.recurring_invoices (company_id);
create index if not exists recurring_invoices_partner_idx on erp.recurring_invoices (partner_id);
create index if not exists recurring_invoices_job_idx on erp.recurring_invoices (job_id);
create index if not exists recurring_invoices_account_idx on erp.recurring_invoices (gl_account_id);
create index if not exists recurring_invoices_tax_idx on erp.recurring_invoices (tax_code);
create index if not exists recurring_invoices_withholding_idx on erp.recurring_invoices (withholding_code);
create index if not exists recurring_runs_company_idx on erp.recurring_runs (company_id, year, month);
create index if not exists recurring_runs_invoice_idx on erp.recurring_runs (invoice_id);
create index if not exists outlays_company_idx on erp.outlays (company_id, outlay_date);
create index if not exists outlays_partner_idx on erp.outlays (partner_id);
create index if not exists outlays_account_idx on erp.outlays (account_id);
create index if not exists outlays_entry_idx on erp.outlays (entry_id);
create index if not exists outlay_bills_company_idx on erp.outlay_bills (company_id);
create index if not exists outlay_bills_invoice_idx on erp.outlay_bills (invoice_id);

do $$ declare t text; begin
  foreach t in array array['rate_cards', 'service_staff', 'service_jobs', 'job_bills', 'timesheets', 'job_months', 'recurring_invoices', 'recurring_runs', 'outlays', 'outlay_bills'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) El cálculo (funciones puras; Vitest comprueba lo mismo en src/services.js)
-- ---------------------------------------------------------------------
-- Coste por hora: lo que cuesta la persona ÷ sus horas + la estructura ÷ las horas de todo el equipo (sin redondear)
create or replace function erp.hour_cost(p_cost numeric, p_hours numeric, p_overhead numeric, p_team_hours numeric)
returns numeric language sql immutable as $$
  select case when p_hours > 0 then p_cost / p_hours + case when p_team_hours > 0 then coalesce(p_overhead, 0) / p_team_hours else 0 end end
$$;
-- Realización, en %: lo que se ingresa ÷ lo que valen las horas a tarifa estándar
create or replace function erp.realization(p_income numeric, p_standard numeric)
returns numeric language sql immutable as $$ select case when p_standard > 0 then round(p_income / p_standard * 100, 2) end $$;
-- La factura por horas: lo que sale de la 4309 y lo que va a la 705 (negativo: descuento sobre lo que ya era ingreso)
create or replace function erp.hours_bill_split(p_amount numeric, p_wip numeric)
returns jsonb language sql immutable as $$ select jsonb_build_object('wip', p_wip, 'income', p_amount - p_wip) $$;
revoke all on function erp.hour_cost(numeric, numeric, numeric, numeric), erp.realization(numeric, numeric), erp.hours_bill_split(numeric, numeric) from public, anon;
grant execute on function erp.hour_cost(numeric, numeric, numeric, numeric), erp.realization(numeric, numeric), erp.hours_bill_split(numeric, numeric) to authenticated;

-- ---------------------------------------------------------------------
-- 3) P1 · Partes de horas
-- ---------------------------------------------------------------------
-- ¿Está abierto el mes de esa fecha? Devuelve su ejercicio (interna)
create or replace function erp.open_month_of(p_company uuid, p_date date)
returns erp.fiscal_years language plpgsql stable security definer set search_path = erp, public as $$
declare v erp.fiscal_years;
begin
  v := erp.open_year_of(p_company, p_date);
  if (select status from erp.accounting_periods where fiscal_year_id = v.id and p_date between starting_date and ending_date) <> 'open' then
    raise exception 'The month % is closed: reopen it first', to_char(p_date, 'MM/YYYY');
  end if;
  return v;
end $$;
-- El puesto en una fecha: la última fila que ya vale (interna)
create or replace function erp.rate_at(p_company uuid, p_grade text, p_date date)
returns erp.rate_cards language sql stable security definer set search_path = erp, public as $$
  select r.* from erp.rate_cards r where r.company_id = p_company and r.code = p_grade and r.valid_from <= p_date order by r.valid_from desc limit 1;
$$;
revoke all on function erp.open_month_of(uuid, date), erp.rate_at(uuid, text, date) from public, anon, authenticated;

-- Un puesto: { company_id, code, name, name_en, valid_from, monthly_cost, monthly_hours, standard_rate, sort }
create or replace function erp.save_rate_card(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_code text := upper(btrim(p->>'code')); v_name text := nullif(btrim(p->>'name'), '');
  v_from date := nullif(btrim(p->>'valid_from'), '')::date; v_cost numeric := nullif(btrim(p->>'monthly_cost'), '')::numeric;
  v_hours numeric := coalesce(nullif(btrim(p->>'monthly_hours'), '')::numeric, 160); v_rate numeric := nullif(btrim(p->>'standard_rate'), '')::numeric; v erp.rate_cards;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Grade code: up to 8 letters or digits'; end if;
  if v_name is null then raise exception 'Name the grade'; end if;
  if v_from is null then raise exception 'Write the date from which the rate applies'; end if;
  if v_cost is null or v_cost < 0 then raise exception 'Write the monthly cost of one person'; end if;
  if v_hours <= 0 or v_hours > 744 then raise exception 'The hours of a month go from 1 to 744'; end if;
  if v_rate is null or v_rate <= 0 then raise exception 'The standard rate must be greater than zero'; end if;
  insert into erp.rate_cards (company_id, code, name, name_en, valid_from, monthly_cost, monthly_hours, standard_rate, sort)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''), v_from, v_cost, v_hours, v_rate, coalesce(nullif(p->>'sort', '')::int, 0))
  on conflict (company_id, code, valid_from) do update set name = excluded.name, name_en = excluded.name_en, monthly_cost = excluded.monthly_cost,
    monthly_hours = excluded.monthly_hours, standard_rate = excluded.standard_rate, sort = excluded.sort
  returning * into v;
  return jsonb_build_object('id', v.id, 'code', v.code, 'standard_rate', v.standard_rate);
end $$;

-- Una persona: { company_id, code, name, grade, start_date, end_date }. Con un código que ya existe, la cambia.
create or replace function erp.save_service_staff(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_code text := upper(btrim(p->>'code')); v_name text := nullif(btrim(p->>'name'), '');
  v_grade text := upper(btrim(p->>'grade')); v_from date := nullif(btrim(p->>'start_date'), '')::date; v_to date := nullif(btrim(p->>'end_date'), '')::date; v uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Person code: up to 8 letters or digits'; end if;
  if v_name is null then raise exception 'Name the person'; end if;
  if v_from is null or v_to < v_from then raise exception 'Write the first day of the person (the last one cannot be earlier)'; end if;
  if not exists (select 1 from erp.rate_cards where company_id = v_company and code = v_grade and valid_from <= v_from) then
    raise exception 'Choose the grade of the person: it needs a rate on that date';
  end if;
  insert into erp.service_staff (company_id, code, name, grade, start_date, end_date) values (v_company, v_code, v_name, v_grade, v_from, v_to)
  on conflict (company_id, code) do update set name = excluded.name, grade = excluded.grade, start_date = excluded.start_date, end_date = excluded.end_date
  returning id into v;
  return jsonb_build_object('id', v, 'code', v_code);
end $$;

-- Un trabajo: { company_id, code, name, name_en, kind: retainer | hourly | other, partner_id, tax_code, sort }
--   Crea su cuenta de ingresos (705) y, si es por horas, la de trabajo en curso (4309). El de un contrato lo crea su contrato.
create or replace function erp.save_service_job(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_code text := upper(btrim(p->>'code')); v_name text := nullif(btrim(p->>'name'), ''); v_kind text := p->>'kind';
  v_partner uuid := nullif(btrim(p->>'partner_id'), '')::uuid; v_tax text := nullif(btrim(p->>'tax_code'), ''); v uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Job code: up to 8 letters or digits'; end if;
  if v_name is null then raise exception 'Name the job'; end if;
  if v_kind is null or v_kind not in ('retainer', 'hourly', 'other') then raise exception 'Choose the kind of job: retainer, by hours or other'; end if;
  if exists (select 1 from erp.service_jobs where company_id = v_company and code = v_code) then raise exception 'Code % is already used by another job', v_code; end if;
  if v_partner is not null and not exists (select 1 from erp.business_partners where id = v_partner and company_id = v_company and partner_type in ('customer', 'debtor')) then
    raise exception 'Choose the customer of the job';
  end if;
  if v_kind = 'hourly' and v_partner is null then raise exception 'Choose the customer of the job'; end if;
  if v_tax is not null and not exists (select 1 from erp.tax_setup where company_id = v_company and tax_code = v_tax and not blocked) then
    raise exception 'Tax code % is not set up for this company (Taxes tab)', v_tax;
  end if;
  insert into erp.service_jobs (company_id, code, name, name_en, kind, partner_id, tax_code, sort, income_account_id, asset_account_id)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''), v_kind, v_partner, v_tax, coalesce(nullif(p->>'sort', '')::int, 0),
    erp.retail_account(v_company, null, '705', left('Servicios · ' || v_name, 80)),
    case when v_kind = 'hourly' then erp.retail_account(v_company, null, '4309', left('Trabajo hecho y sin facturar · ' || v_name, 80)) end)
  returning id into v;
  return jsonb_build_object('id', v, 'code', v_code, 'account_no', (select g.account_no from erp.service_jobs j join erp.gl_accounts g on g.id = j.income_account_id where j.id = v));
end $$;

-- Un parte: { company_id, staff_id, date, job_id, partner_id, hours, billable, note }. Sin trabajo, es tiempo interno (no facturable).
create or replace function erp.save_timesheet(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(btrim(p->>'date'), '')::date; v_hours numeric := round(nullif(btrim(p->>'hours'), '')::numeric, 2);
  v_partner uuid := nullif(btrim(p->>'partner_id'), '')::uuid; s erp.service_staff; j erp.service_jobs; r erp.rate_cards; v_day numeric; v uuid; v_bill boolean;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'Write the day of the hours'; end if;
  if v_hours is null or v_hours <= 0 or v_hours > 24 then raise exception 'Write the hours of the day: more than 0 and up to 24'; end if;
  select * into s from erp.service_staff where id = nullif(btrim(p->>'staff_id'), '')::uuid and company_id = v_company;
  if s.id is null or v_date < s.start_date or v_date > coalesce(s.end_date, v_date) then raise exception 'Choose a person who works that day'; end if;
  perform erp.open_month_of(v_company, v_date);
  perform pg_advisory_xact_lock(hashtext('timesheets/' || s.id));
  select coalesce(sum(hours), 0) into v_day from erp.timesheets where staff_id = s.id and work_date = v_date;
  if v_day + v_hours > 24 then raise exception '% already has % hours that day: a day has 24', s.name, v_day; end if;
  if nullif(btrim(p->>'job_id'), '') is not null then
    select * into j from erp.service_jobs where id = (p->>'job_id')::uuid and company_id = v_company;
    if j.id is null then raise exception 'Job not found (or no permission)'; end if;
    if j.status = 'closed' or exists (select 1 from erp.contracts c where c.id = j.contract_id and c.status = 'closed') then raise exception 'Job % is closed', j.code; end if;
    v_partner := coalesce(j.partner_id, v_partner);
    if v_partner is null or not exists (select 1 from erp.business_partners where id = v_partner and company_id = v_company and partner_type in ('customer', 'debtor')) then
      raise exception 'Choose the customer of the hours';
    end if;
  else
    v_partner := null;
  end if;
  v_bill := j.id is not null and coalesce((p->>'billable')::boolean, true);
  r := erp.rate_at(v_company, s.grade, v_date);
  if r.id is null then raise exception 'Grade % has no rate on that date', s.grade; end if;
  insert into erp.timesheets (company_id, staff_id, work_date, job_id, partner_id, hours, billable, note)
  values (v_company, s.id, v_date, j.id, v_partner, v_hours, v_bill, nullif(btrim(p->>'note'), '')) returning id into v;
  return jsonb_build_object('id', v, 'person', s.name, 'hours', v_hours, 'billable', v_bill, 'standard', case when v_bill then round(v_hours * r.standard_rate, 2) else 0 end,
    'day_hours', v_day + v_hours);
end $$;

-- Quitar un parte escrito por error: { company_id, id }. Con las horas ya facturadas o el mes cerrado, no se puede.
create or replace function erp.delete_timesheet(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v erp.timesheets;
begin
  select * into v from erp.timesheets where id = nullif(btrim(p->>'id'), '')::uuid and company_id = (p->>'company_id')::uuid for update;
  if v.id is null or not erp.can_write(v.company_id) then raise exception 'Timesheet not found (or no permission)'; end if;
  if v.bill_id is not null then raise exception 'Those hours are already invoiced'; end if;
  perform erp.open_month_of(v.company_id, v.work_date);
  delete from erp.timesheets where id = v.id;
  return jsonb_build_object('hours', v.hours);
end $$;

-- Las horas sin facturar de cada trabajo por horas a una fecha: a tarifa estándar, y lo que ya está en la 4309 (interna)
create or replace function erp.wip_figures(p_company uuid, p_date date)
returns table (job_id uuid, hours numeric, standard numeric, posted numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  select j.id, coalesce(h.hours, 0), coalesce(h.std, 0),
    coalesce((select sum(m.move) from erp.job_months m where m.job_id = j.id and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 <= p_date), 0)
      - coalesce((select sum(b.wip_amount) from erp.job_bills b where b.job_id = j.id and b.bill_date <= p_date), 0)
  from erp.service_jobs j
  left join lateral (select sum(t.hours) as hours, sum(round(t.hours * (erp.rate_at(p_company, s.grade, t.work_date)).standard_rate, 2)) as std
    from erp.timesheets t join erp.service_staff s on s.id = t.staff_id left join erp.job_bills b on b.id = t.bill_id
    where t.job_id = j.id and t.billable and t.work_date <= p_date and (b.id is null or b.bill_date > p_date)) h on true
  where j.company_id = p_company and j.kind = 'hourly';
$$;
revoke all on function erp.wip_figures(uuid, date) from public, anon, authenticated;

-- El fin de mes de los trabajos por horas: 4309 D / 705 H por lo hecho y sin facturar, a tarifa estándar.
--   Se puede repetir: solo apunta la diferencia con lo ya apuntado.
create or replace function erp.wip_month_end(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_to date; v_fy erp.fiscal_years; x record; j erp.service_jobs; v_move numeric; v_entry uuid; v_ids int[] := '{}'; v_n int := 0; v_total numeric := 0; v_moved numeric := 0; v_lab text;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  v_fy := erp.open_month_of(p_company, v_to);
  v_lab := lpad(p_month::text, 2, '0') || '/' || p_year;
  perform pg_advisory_xact_lock(hashtext('jobs/' || p_company));
  if exists (select 1 from erp.job_months m where m.company_id = p_company and (m.year, m.month) > (p_year, p_month)) then
    raise exception 'A later month already has its work in progress calculated';
  end if;
  for x in select f.* from erp.wip_figures(p_company, v_to) f join erp.service_jobs s on s.id = f.job_id order by s.code loop
    v_move := x.standard - x.posted;
    v_total := v_total + x.standard;
    if v_move = 0 and x.standard = 0 then continue; end if;
    select * into j from erp.service_jobs where id = x.job_id;
    v_entry := null;
    if v_move <> 0 then
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
      values (p_company, v_fy.id, v_to, 'Trabajo hecho y sin facturar de ' || v_lab || ' · ' || j.name, j.code || '-' || p_year || '-' || lpad(p_month::text, 2, '0')) returning id into v_entry;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, 1, j.asset_account_id, greatest(v_move, 0), greatest(-v_move, 0), 'Horas hechas y sin facturar, a tarifa estándar'),
        (v_entry, p_company, 2, j.income_account_id, greatest(-v_move, 0), greatest(v_move, 0), 'Ingreso por las horas del mes');
      v_ids := v_ids || erp.post_entry(v_entry);
    end if;
    insert into erp.job_months (company_id, job_id, year, month, hours, amount, move, entry_ids)
    values (p_company, j.id, p_year, p_month, x.hours, x.standard, v_move, case when v_entry is null then '{}' else array[v_entry] end)
    on conflict (job_id, year, month) do update set hours = excluded.hours, amount = excluded.amount, move = erp.job_months.move + excluded.move,
      entry_ids = erp.job_months.entry_ids || excluded.entry_ids, updated_at = now();
    v_n := v_n + 1; v_moved := v_moved + v_move;
  end loop;
  return jsonb_build_object('jobs', v_n, 'wip', v_total, 'moved', v_moved, 'entries', to_jsonb(v_ids));
end $$;

-- La factura de un trabajo por horas: { job_id, date, amount, tax_code, withholding_code, outlay, description }
--   Factura todas las horas sin facturar hasta esa fecha por lo acordado. Da de baja la 4309 y la diferencia va a la 705.
create or replace function erp.bill_hours(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  j erp.service_jobs; v_date date := nullif(btrim(p->>'date'), '')::date; v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_tax text; f record; v_diff numeric; v_lines jsonb := '[]'::jsonb; v_inc text; v_asset text; r record; i erp.invoices; v_bill uuid; v_out numeric := nullif(btrim(p->>'outlay'), '')::numeric;
begin
  select * into j from erp.service_jobs where id = nullif(btrim(p->>'job_id'), '')::uuid for update;
  if j.id is null or not erp.can_write(j.company_id) then raise exception 'Job not found (or no permission)'; end if;
  if j.kind <> 'hourly' then raise exception 'Job % is not invoiced by hours', j.code; end if;
  if v_date is null then raise exception 'Write the date of the invoice'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The invoice amount must be greater than zero'; end if;
  v_tax := coalesce(nullif(btrim(p->>'tax_code'), ''), j.tax_code);
  perform pg_advisory_xact_lock(hashtext('jobs/' || j.company_id));
  if exists (select 1 from erp.job_months m where m.job_id = j.id and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 > v_date) then
    raise exception 'That month already has its work in progress calculated: date the invoice later';
  end if;
  if exists (select 1 from erp.job_bills b where b.job_id = j.id and b.bill_date > v_date) then raise exception 'Job % already has a later invoice', j.code; end if;
  select * into f from erp.wip_figures(j.company_id, v_date) w where w.job_id = j.id;
  if f.hours <= 0 then raise exception 'Job % has no hours to invoice on that date', j.code; end if;
  select account_no into v_inc from erp.gl_accounts where id = j.income_account_id;
  select account_no into v_asset from erp.gl_accounts where id = j.asset_account_id;
  v_diff := (erp.hours_bill_split(v_amount, f.posted)->>'income')::numeric;
  if f.posted > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', v_asset, 'amount', f.posted, 'tax_code', v_tax, 'description', 'Trabajo ya hecho, a tarifa estándar');
  end if;
  if v_diff <> 0 then
    v_lines := v_lines || jsonb_build_object('account_no', v_inc, 'amount', abs(v_diff), 'tax_code', v_tax, 'discount', v_diff < 0,
      'description', case when v_diff < 0 then 'Descuento sobre la tarifa' when f.posted > 0 then 'Resto de las horas' else trim_scale(f.hours) || ' horas' end);
  end if;
  if v_out > 0 then v_lines := v_lines || jsonb_build_object('outlay', true, 'amount', v_out, 'description', 'Suplidos'); end if;
  perform set_config('erp.job_engine', j.asset_account_id::text, true);
  select * into r from erp.post_invoice(jsonb_build_object('company_id', j.company_id, 'invoice_type', 'sale', 'document_kind', 'invoice', 'partner_id', j.partner_id,
    'invoice_date', v_date, 'withholding_code', p->>'withholding_code', 'description', coalesce(nullif(btrim(p->>'description'), ''), j.name || ' · ' || trim_scale(f.hours) || ' horas'),
    'lines', v_lines));
  perform set_config('erp.job_engine', '', true);
  insert into erp.job_bills (company_id, job_id, invoice_id, bill_date, hours, standard_amount, wip_amount, amount)
  values (j.company_id, j.id, r.invoice_id, v_date, f.hours, f.standard, f.posted, v_amount) returning id into v_bill;
  update erp.timesheets set bill_id = v_bill where job_id = j.id and billable and bill_id is null and work_date <= v_date;
  select * into i from erp.invoices where id = r.invoice_id;
  return jsonb_build_object('invoice_id', i.id, 'invoice_no', i.invoice_no, 'entry_no', r.entry_no, 'hours', f.hours, 'standard', f.standard, 'wip', f.posted, 'amount', v_amount,
    'income', v_diff, 'realization', erp.realization(v_amount, f.standard), 'tax', i.total_tax, 'to_collect', i.total_amount - i.withholding_amount - i.retention_amount + i.outlay_amount);
end $$;

-- Lo que enseña «Partes de horas»: personas, trabajos con lo que tienen sin facturar, las horas del mes y lo ya facturado
create or replace function erp.timesheets_month(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_from date; v_to date;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  return jsonb_build_object('year', p_year, 'month', p_month,
    'grades', (select coalesce(jsonb_agg(jsonb_build_object('code', g.code, 'name', g.name, 'name_en', g.name_en, 'monthly_cost', g.monthly_cost, 'monthly_hours', g.monthly_hours,
        'standard_rate', g.standard_rate) order by g.sort, g.code), '[]'::jsonb)
      from (select distinct on (code) * from erp.rate_cards where company_id = p_company and valid_from <= v_to order by code, valid_from desc) g),
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'name', s.name, 'grade', s.grade, 'grade_name', r.name, 'grade_name_en', r.name_en,
        'available', r.monthly_hours, 'rate', r.standard_rate, 'billable', coalesce(h.bill, 0), 'other', coalesce(h.rest, 0),
        'utilization', round(coalesce(h.bill, 0) / r.monthly_hours * 100, 2)) order by r.sort, s.code), '[]'::jsonb)
      from erp.service_staff s cross join lateral erp.rate_at(p_company, s.grade, v_to) r
      left join lateral (select sum(t.hours) filter (where t.billable) as bill, sum(t.hours) filter (where not t.billable) as rest
        from erp.timesheets t where t.staff_id = s.id and t.work_date between v_from and v_to) h on true
      where s.company_id = p_company and s.start_date <= v_to and coalesce(s.end_date, v_to) >= v_from),
    'jobs', (select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'code', j.code, 'name', j.name, 'name_en', j.name_en, 'kind', j.kind, 'partner_id', j.partner_id, 'customer', bp.name,
        'tax_code', j.tax_code, 'status', case when c.status = 'closed' then 'closed' else j.status end, 'hours', coalesce(h.hours, 0),
        'by_staff', coalesce(h.by_staff, '{}'::jsonb), 'pending_hours', w.hours, 'pending_standard', w.standard, 'posted', w.posted,
        'done', exists (select 1 from erp.job_months m where m.job_id = j.id and m.year = p_year and m.month = p_month)) order by j.sort, j.code), '[]'::jsonb)
      from erp.service_jobs j left join erp.business_partners bp on bp.id = j.partner_id left join erp.contracts c on c.id = j.contract_id
      left join erp.wip_figures(p_company, v_to) w on w.job_id = j.id
      left join lateral (select sum(q.h) as hours, jsonb_object_agg(q.code, q.h) as by_staff from (select s.code, sum(t.hours) as h from erp.timesheets t join erp.service_staff s on s.id = t.staff_id
        where t.job_id = j.id and t.work_date between v_from and v_to group by s.code) q) h on true
      where j.company_id = p_company),
    'bills', (select coalesce(jsonb_agg(jsonb_build_object('job', j.name, 'job_en', j.name_en, 'invoice_no', i.invoice_no, 'date', b.bill_date, 'hours', b.hours, 'standard', b.standard_amount,
        'wip', b.wip_amount, 'amount', b.amount, 'realization', erp.realization(b.amount, b.standard_amount)) order by b.bill_date, i.invoice_no), '[]'::jsonb)
      from erp.job_bills b join erp.service_jobs j on j.id = b.job_id join erp.invoices i on i.id = b.invoice_id where b.company_id = p_company and b.bill_date between v_from and v_to),
    'last_entries', (select coalesce(jsonb_agg(to_jsonb(q) order by q.date desc, q.person), '[]'::jsonb) from (
        select t.id, t.work_date as date, s.name as person, j.name as job, j.name_en as job_en, bp.name as customer, t.hours, t.billable, t.note, t.bill_id is not null as billed
        from erp.timesheets t join erp.service_staff s on s.id = t.staff_id left join erp.service_jobs j on j.id = t.job_id left join erp.business_partners bp on bp.id = t.partner_id
        where t.company_id = p_company and t.work_date between v_from and v_to order by t.created_at desc, t.work_date desc, t.id limit 20) q),
    'entries', (select count(*) from erp.timesheets t where t.company_id = p_company and t.work_date between v_from and v_to),
    'later', exists (select 1 from erp.job_months m where m.company_id = p_company and (m.year, m.month) > (p_year, p_month)),
    'to_post', (select coalesce(sum(abs(w.standard - w.posted)), 0) from erp.wip_figures(p_company, v_to) w));
end $$;

-- ---------------------------------------------------------------------
-- 4) P2 · Facturas periódicas
-- ---------------------------------------------------------------------
-- { company_id, partner_id, job_id, description, account_no, amount, tax_code, withholding_code, day, start_date, end_date }
--   Con «id» cambia lo que vale desde el próximo mes: importe, concepto, impuesto, retención, día y fin. Lo ya facturado no cambia.
create or replace function erp.save_recurring(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_id uuid := nullif(btrim(p->>'id'), '')::uuid; v_desc text := nullif(btrim(p->>'description'), '');
  v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2); v_day int := coalesce(nullif(btrim(p->>'day'), '')::int, 1);
  v_from date := nullif(btrim(p->>'start_date'), '')::date; v_to date := nullif(btrim(p->>'end_date'), '')::date;
  v_tax text := nullif(btrim(p->>'tax_code'), ''); v_wh text := nullif(btrim(p->>'withholding_code'), ''); j erp.service_jobs; g erp.gl_accounts; v erp.recurring_invoices;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_desc is null then raise exception 'Write what is invoiced every month'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The monthly amount must be greater than zero'; end if;
  if v_day not between 1 and 31 then raise exception 'The day goes from 1 to 31 (31 is the last day of the month)'; end if;
  if v_from is null or v_to < v_from then raise exception 'Write the first day of the recurring invoice (the last one cannot be earlier)'; end if;
  if v_tax is null or not exists (select 1 from erp.tax_setup where company_id = v_company and tax_code = v_tax and not blocked) then
    raise exception 'Tax code % is not set up for this company (Taxes tab)', coalesce(v_tax, '');
  end if;
  if v_wh is not null and not exists (select 1 from erp.withholding_setup where company_id = v_company and withholding_code = v_wh and not blocked) then
    raise exception 'Withholding % is not set up for this company (Taxes tab)', v_wh;
  end if;
  if v_id is not null then
    update erp.recurring_invoices set description = v_desc, amount = v_amount, tax_code = v_tax, withholding_code = v_wh, day = v_day, end_date = v_to
    where id = v_id and company_id = v_company and coalesce(v_to, start_date) >= start_date returning * into v;
    if v.id is null then raise exception 'Recurring invoice not found (or no permission)'; end if;
    return jsonb_build_object('id', v.id, 'amount', v.amount);
  end if;
  if not exists (select 1 from erp.business_partners where id = nullif(btrim(p->>'partner_id'), '')::uuid and company_id = v_company and partner_type in ('customer', 'debtor')) then
    raise exception 'Choose the customer of the recurring invoice';
  end if;
  if nullif(btrim(p->>'job_id'), '') is not null then
    select * into j from erp.service_jobs where id = (p->>'job_id')::uuid and company_id = v_company;
    if j.id is null then raise exception 'Job not found (or no permission)'; end if;
    if j.kind in ('hourly', 'contract') then raise exception 'Job % is invoiced from its own screen', j.code; end if;
    if j.partner_id <> (p->>'partner_id')::uuid then raise exception 'Job % belongs to another customer', j.code; end if;
    select * into g from erp.gl_accounts where id = j.income_account_id;
  else
    select * into g from erp.gl_accounts where company_id = v_company and account_no = btrim(p->>'account_no') and account_type = 'posting';
  end if;
  if g.id is null or g.account_no not like '7%' then raise exception 'Choose the income account of the recurring invoice (group 7)'; end if;
  insert into erp.recurring_invoices (company_id, partner_id, job_id, description, gl_account_id, amount, tax_code, withholding_code, day, start_date, end_date)
  values (v_company, (p->>'partner_id')::uuid, j.id, v_desc, g.id, v_amount, v_tax, v_wh, v_day, v_from, v_to) returning * into v;
  return jsonb_build_object('id', v.id, 'amount', v.amount);
end $$;

-- Las que tocan en un mes, con su fecha: el día elegido o el último del mes (interna)
create or replace function erp.recurring_due(p_company uuid, p_year int, p_month int)
returns table (recurring_id uuid, invoice_date date, invoice_id uuid)
language sql stable security definer set search_path = erp, public as $$
  select r.id, d.at, x.invoice_id
  from erp.recurring_invoices r
  cross join lateral (select least(make_date(p_year, p_month, 1) + r.day - 1, (make_date(p_year, p_month, 1) + interval '1 month')::date - 1) as at) d
  left join erp.recurring_runs x on x.recurring_id = r.id and x.year = p_year and x.month = p_month
  where r.company_id = p_company and (x.invoice_id is not null or d.at between r.start_date and coalesce(r.end_date, d.at));
$$;
revoke all on function erp.recurring_due(uuid, int, int) from public, anon, authenticated;

-- Facturar el mes: una factura por cada una que toca y que aún no está hecha
create or replace function erp.run_recurring(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare x record; r erp.recurring_invoices; v_inv uuid; i erp.invoices; v_n int := 0; v_done int := 0; v_base numeric := 0; v_tax numeric := 0; v_wh numeric := 0; v_total numeric := 0; v_first text; v_last text;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  perform erp.open_month_of(p_company, make_date(p_year, p_month, 1));
  perform pg_advisory_xact_lock(hashtext('recurring/' || p_company));
  for x in select d.*, b.name from erp.recurring_due(p_company, p_year, p_month) d join erp.recurring_invoices q on q.id = d.recurring_id
             join erp.business_partners b on b.id = q.partner_id order by d.invoice_date, b.name, d.recurring_id loop
    if x.invoice_id is not null then v_done := v_done + 1; continue; end if;
    select * into r from erp.recurring_invoices where id = x.recurring_id;
    select q.invoice_id into v_inv from erp.post_invoice(jsonb_build_object('company_id', p_company, 'invoice_type', 'sale', 'document_kind', 'invoice', 'partner_id', r.partner_id,
      'invoice_date', x.invoice_date, 'description', r.description || ' · ' || to_char(x.invoice_date, 'MM/YYYY'), 'withholding_code', r.withholding_code,
      'lines', jsonb_build_array(jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = r.gl_account_id), 'amount', r.amount, 'tax_code', r.tax_code)))) q;
    insert into erp.recurring_runs (company_id, recurring_id, year, month, invoice_id) values (p_company, r.id, p_year, p_month, v_inv);
    select * into i from erp.invoices where id = v_inv;
    v_n := v_n + 1; v_base := v_base + i.total_base; v_tax := v_tax + i.total_tax; v_wh := v_wh + i.withholding_amount; v_total := v_total + i.total_amount - i.withholding_amount;
    v_first := coalesce(v_first, i.invoice_no); v_last := i.invoice_no;
  end loop;
  return jsonb_build_object('invoices', v_n, 'already', v_done, 'base', v_base, 'tax', v_tax, 'withholding', v_wh, 'to_collect', v_total, 'first', v_first, 'last', v_last);
end $$;

-- Lo que enseña «Facturas periódicas»: lo que toca en el mes, por trabajo, y qué está hecho
create or replace function erp.recurring_month(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_rows jsonb; v_t jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'customer', b.name, 'partner_id', b.id, 'description', r.description, 'account_no', g.account_no, 'job', j.name, 'job_en', j.name_en,
      'amount', r.amount, 'tax_code', r.tax_code, 'withholding_code', r.withholding_code, 'day', r.day, 'start_date', r.start_date, 'end_date', r.end_date, 'date', d.invoice_date,
      'invoice_no', i.invoice_no) order by j.sort nulls last, b.name, r.id), '[]'::jsonb),
    jsonb_build_object('count', count(*), 'done', count(d.invoice_id), 'amount', coalesce(sum(r.amount), 0), 'pending', coalesce(sum(r.amount) filter (where d.invoice_id is null), 0))
  into v_rows, v_t
  from erp.recurring_due(p_company, p_year, p_month) d join erp.recurring_invoices r on r.id = d.recurring_id join erp.business_partners b on b.id = r.partner_id
  join erp.gl_accounts g on g.id = r.gl_account_id left join erp.service_jobs j on j.id = r.job_id left join erp.invoices i on i.id = d.invoice_id;
  return jsonb_build_object('year', p_year, 'month', p_month, 'rows', v_rows, 'totals', v_t, 'any', exists (select 1 from erp.recurring_invoices where company_id = p_company),
    'jobs', (select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'code', j.code, 'name', j.name, 'name_en', j.name_en, 'partner_id', j.partner_id, 'tax_code', j.tax_code) order by j.sort, j.code), '[]'::jsonb)
      from erp.service_jobs j where j.company_id = p_company and j.kind in ('retainer', 'other') and j.status = 'open'));
end $$;

-- ---------------------------------------------------------------------
-- 5) P3 · Suplidos
-- ---------------------------------------------------------------------
-- Pagar algo en nombre y por cuenta del cliente: 440 D / 572 H.
--   { company_id, partner_id, date, amount, description, document_no, client_named, bank_account_no }
--   client_named: la factura está a nombre del cliente. Si está a nombre de la empresa, no es un suplido: es un gasto suyo.
create or replace function erp.post_outlay(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(btrim(p->>'date'), '')::date; v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_desc text := nullif(btrim(p->>'description'), ''); b erp.business_partners; v_fy erp.fiscal_years; v_acc uuid; v_bank erp.gl_accounts; v_entry uuid; v_no int; v uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into b from erp.business_partners where id = nullif(btrim(p->>'partner_id'), '')::uuid and company_id = v_company;
  if b.id is null or b.partner_type not in ('customer', 'debtor') then raise exception 'Choose the customer of the outlay'; end if;
  if v_date is null then raise exception 'Write the date of the payment'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The amount must be greater than zero'; end if;
  if v_desc is null then raise exception 'Write what was paid for the customer'; end if;
  if not coalesce((p->>'client_named')::boolean, false) then
    raise exception 'It is not an outlay if the invoice is not in the customer''s name: record it as your own expense and invoice it with its tax';
  end if;
  v_fy := erp.open_month_of(v_company, v_date);
  select * into v_bank from erp.gl_accounts where company_id = v_company and account_type = 'posting' and account_no = erp.bank_account_of(v_company, p->>'bank_account_no');
  if v_bank.id is null or v_bank.account_no not like '57%' then raise exception 'Choose a cash or bank account (57)'; end if;
  perform pg_advisory_xact_lock(hashtext('outlays/' || v_company));
  -- una sola subcuenta de la 440 para todos: el detalle por cliente lo lleva erp.outlays
  select account_id into v_acc from erp.outlays where company_id = v_company limit 1;
  v_acc := coalesce(v_acc, erp.retail_account(v_company, null, '440', 'Suplidos pagados por cuenta de clientes'));
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_date, left('Suplido por cuenta de ' || b.name || ' · ' || v_desc, 250), nullif(btrim(p->>'document_no'), '')) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
    (v_entry, v_company, 1, v_acc, v_amount, 0, b.id, 'Pagado en nombre del cliente'), (v_entry, v_company, 2, v_bank.id, 0, v_amount, null, null);
  v_no := erp.post_entry(v_entry);
  insert into erp.outlays (company_id, partner_id, outlay_date, amount, description, document_no, account_id, entry_id)
  values (v_company, b.id, v_date, v_amount, v_desc, nullif(btrim(p->>'document_no'), ''), v_acc, v_entry) returning id into v;
  return jsonb_build_object('id', v, 'entry_no', v_no, 'amount', v_amount, 'pending', erp.outlay_pending(v_company, b.id, null));
end $$;

-- Los suplidos de un cliente que aún no se le han pedido, a una fecha (o todos)
create or replace function erp.outlay_pending(p_company uuid, p_partner uuid, p_date date)
returns numeric language sql stable set search_path = erp, public as $$
  select coalesce(sum(o.amount - coalesce((select sum(x.amount) from erp.outlay_bills x where x.outlay_id = o.id), 0)), 0)
  from erp.outlays o where o.company_id = p_company and o.partner_id = p_partner and o.outlay_date <= coalesce(p_date, o.outlay_date);
$$;

-- Reparte los suplidos de una factura recién registrada, del más antiguo al más nuevo (solo desde erp.post_invoice)
create or replace function erp.outlay_register(p_invoice uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare i erp.invoices; o record; v_left numeric; v_take numeric;
begin
  select * into i from erp.invoices where id = p_invoice;
  if i.id is null or not erp.can_write(i.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  v_left := i.outlay_amount;
  for o in select q.id, q.amount - coalesce((select sum(x.amount) from erp.outlay_bills x where x.outlay_id = q.id), 0) as rest from erp.outlays q
           where q.company_id = i.company_id and q.partner_id = i.partner_id and q.outlay_date <= i.posting_date order by q.outlay_date, q.created_at, q.id for update loop
    exit when v_left <= 0;
    v_take := least(o.rest, v_left);
    if v_take > 0 then
      insert into erp.outlay_bills (company_id, outlay_id, invoice_id, amount) values (i.company_id, o.id, i.id, v_take);
      v_left := v_left - v_take;
    end if;
  end loop;
end $$;

-- La lista: cada suplido, con la factura en la que se pidió, y lo pendiente
create or replace function erp.outlays_list(p_company uuid)
returns jsonb language plpgsql stable security definer set search_path = erp, public as $$
begin
  if not erp.can_read(p_company) then return null; end if;
  return jsonb_build_object(
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'partner_id', o.partner_id, 'customer', b.name, 'date', o.outlay_date, 'amount', o.amount, 'description', o.description,
        'document_no', o.document_no, 'entry_no', e.entry_no, 'billed', coalesce(x.amount, 0), 'pending', o.amount - coalesce(x.amount, 0), 'invoices', x.invoices) order by o.outlay_date desc, o.created_at desc), '[]'::jsonb)
      from erp.outlays o join erp.business_partners b on b.id = o.partner_id join erp.journal_entries e on e.id = o.entry_id
      left join lateral (select sum(y.amount) as amount, string_agg(i.invoice_no, ', ' order by i.invoice_no) as invoices from erp.outlay_bills y join erp.invoices i on i.id = y.invoice_id where y.outlay_id = o.id) x on true
      where o.company_id = p_company),
    'pending', (select coalesce(sum(o.amount - coalesce((select sum(y.amount) from erp.outlay_bills y where y.outlay_id = o.id), 0)), 0) from erp.outlays o where o.company_id = p_company));
end $$;

-- ---------------------------------------------------------------------
-- 6) P4 · Rentabilidad por trabajo y por cliente, y ficha de asesoría
-- ---------------------------------------------------------------------
-- El mes de una empresa de servicios. Es gestión: reparte el coste del mes (el de la PyG) entre las horas de cada trabajo.
--   Estructura = gastos de explotación del mes que no son de las personas que apuntan horas. Capacidad ociosa = lo que queda sin repartir.
--   Ingreso de un trabajo = lo que se ha movido en su cuenta (705). Resultado = márgenes − capacidad ociosa + lo demás de la PyG.
create or replace function erp.service_profitability(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_from date; v_to date; v_op numeric; v_result numeric; v_staff numeric; v_hours numeric; v_over numeric; v_grades jsonb; v_jobs jsonb; v_clients jsonb; t record; v_bill numeric;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select coalesce(sum(l.debit - l.credit) filter (where g.account_no ~ '^(60|61|62|631|64|68)'), 0), coalesce(sum(l.credit - l.debit), 0) into v_op, v_result
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to and g.account_no ~ '^[67]';
  select coalesce(sum(r.monthly_cost), 0), coalesce(sum(r.monthly_hours), 0) into v_staff, v_hours
  from erp.service_staff s cross join lateral erp.rate_at(p_company, s.grade, v_to) r
  where s.company_id = p_company and s.start_date <= v_to and coalesce(s.end_date, v_to) >= v_from;
  v_over := greatest(v_op - v_staff, 0);

  -- por puesto: coste por hora y utilización
  select coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'name', q.name, 'name_en', q.name_en, 'people', q.people, 'cost', q.cost, 'available', q.available, 'billable', q.billable, 'other', q.other,
      'rate', q.standard_rate, 'direct_hour', round(q.monthly_cost / q.monthly_hours, 2), 'overhead_hour', round(case when v_hours > 0 then v_over / v_hours else 0 end, 2),
      'cost_hour', round(erp.hour_cost(q.monthly_cost, q.monthly_hours, v_over, v_hours), 2), 'utilization', round(q.billable / q.available * 100, 2)) order by q.sort, q.code), '[]'::jsonb), coalesce(sum(q.billable), 0)
    into v_grades, v_bill
  from (select r.code, r.name, r.name_en, r.sort, r.monthly_cost, r.monthly_hours, r.standard_rate, count(*) as people, sum(r.monthly_cost) as cost, sum(r.monthly_hours) as available,
          coalesce(sum(h.bill), 0) as billable, coalesce(sum(h.rest), 0) as other
        from erp.service_staff s cross join lateral erp.rate_at(p_company, s.grade, v_to) r
        left join lateral (select sum(x.hours) filter (where x.billable) as bill, sum(x.hours) filter (where not x.billable) as rest from erp.timesheets x
          where x.staff_id = s.id and x.work_date between v_from and v_to) h on true
        where s.company_id = p_company and s.start_date <= v_to and coalesce(s.end_date, v_to) >= v_from
        group by r.code, r.name, r.name_en, r.sort, r.monthly_cost, r.monthly_hours, r.standard_rate) q;

  -- las horas facturables del mes, con su coste y su valor a tarifa, por trabajo y cliente; y el ingreso, igual
  with h as (
    select x.job_id, x.partner_id, s.grade, sum(x.hours) as hours, sum(x.hours * erp.hour_cost(m.monthly_cost, m.monthly_hours, v_over, v_hours)) as cost, sum(round(x.hours * d.standard_rate, 2)) as std
    from erp.timesheets x join erp.service_staff s on s.id = x.staff_id cross join lateral erp.rate_at(p_company, s.grade, v_to) m cross join lateral erp.rate_at(p_company, s.grade, x.work_date) d
    where x.company_id = p_company and x.billable and x.work_date between v_from and v_to group by x.job_id, x.partner_id, s.grade),
  i as (
    select b.id as job_id, coalesce(b.partner_id, l.partner_id) as partner_id, sum(l.credit - l.debit) as income
    from erp.service_jobs b join erp.journal_lines l on l.gl_account_id = b.income_account_id join erp.journal_entries e on e.id = l.entry_id
    where b.company_id = p_company and e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal' and e.posting_date between v_from and v_to group by 1, 2),
  k as (select coalesce(a.job_id, i.job_id) as job_id, coalesce(a.partner_id, i.partner_id) as partner_id, coalesce(i.income, 0) as income, coalesce(a.hours, 0) as hours, coalesce(a.cost, 0) as cost, coalesce(a.std, 0) as std
        from (select h.job_id, h.partner_id, sum(h.hours) as hours, sum(h.cost) as cost, sum(h.std) as std from h group by 1, 2) a full join i on i.job_id = a.job_id and i.partner_id is not distinct from a.partner_id),
  j as (select k.job_id, sum(k.income) as income, sum(k.hours) as hours, round(sum(k.cost), 2) as cost, sum(k.std) as std, count(distinct k.partner_id) as customers from k group by 1),
  c as (select k.partner_id, sum(k.income) as income, sum(k.hours) as hours, round(sum(k.cost), 2) as cost, sum(k.std) as std, string_agg(b.name, ', ' order by b.sort, b.code) as jobs,
          string_agg(coalesce(b.name_en, b.name), ', ' order by b.sort, b.code) as jobs_en from k join erp.service_jobs b on b.id = k.job_id group by 1)
  select (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'code', b.code, 'name', b.name, 'name_en', b.name_en, 'kind', b.kind, 'customers', j.customers, 'income', j.income, 'hours', j.hours,
        'hours_by', (select jsonb_object_agg(g.grade, g.hours) from (select h.grade, sum(h.hours) as hours from h where h.job_id = j.job_id group by 1) g),
        'cost', j.cost, 'standard', j.std, 'margin', j.income - j.cost, 'margin_pct', case when j.income > 0 then round((j.income - j.cost) / j.income * 100, 2) end, 'realization', erp.realization(j.income, j.std),
        -- lo facturado este mes frente a las horas que cubre, aunque sean de meses anteriores
        'billed', (select jsonb_build_object('amount', sum(z.amount), 'standard', sum(z.standard_amount), 'realization', erp.realization(sum(z.amount), sum(z.standard_amount))) from erp.job_bills z
          where z.job_id = j.job_id and z.bill_date between v_from and v_to having count(*) > 0)) order by b.sort, b.code), '[]'::jsonb) from j join erp.service_jobs b on b.id = j.job_id),
    (select coalesce(jsonb_agg(jsonb_build_object('partner_id', c.partner_id, 'customer', bp.name, 'jobs', c.jobs, 'jobs_en', c.jobs_en, 'income', c.income, 'hours', c.hours, 'cost', c.cost, 'standard', c.std,
        'margin', c.income - c.cost, 'margin_pct', case when c.income > 0 then round((c.income - c.cost) / c.income * 100, 2) end, 'realization', erp.realization(c.income, c.std)) order by c.income - c.cost desc, bp.name), '[]'::jsonb)
      from c left join erp.business_partners bp on bp.id = c.partner_id)
  into v_jobs, v_clients;
  select coalesce(sum(x.income), 0) as income, coalesce(sum(x.cost), 0) as cost, coalesce(sum(x.standard), 0) as std, coalesce(sum(x.income) filter (where x.kind = 'retainer'), 0) as retainers into t
  from jsonb_to_recordset(v_jobs) x(income numeric, cost numeric, standard numeric, kind text);

  return jsonb_build_object('year', p_year, 'month', p_month, 'grades', v_grades, 'jobs', v_jobs, 'clients', v_clients,
    'totals', jsonb_build_object('income', t.income, 'retainers', t.retainers, 'cost', t.cost, 'margin', t.income - t.cost, 'margin_pct', case when t.income > 0 then round((t.income - t.cost) / t.income * 100, 2) end,
      'standard', t.std, 'realization', erp.realization(t.income, t.std), 'available', v_hours, 'billable', v_bill, 'utilization', case when v_hours > 0 then round(v_bill / v_hours * 100, 2) end,
      'staff_cost', v_staff, 'overhead', v_over, 'operating_cost', v_staff + v_over, 'idle', v_staff + v_over - t.cost,
      'idle_share', case when t.income - t.cost > 0 then round((v_staff + v_over - t.cost) / (t.income - t.cost) * 100, 2) end,
      'others', v_result - t.income + v_staff + v_over, 'result', v_result,
      -- el coste de las personas aún no está en los libros: la estructura saldría negativa
      'missing_cost', v_op < v_staff));
end $$;

create or replace function erp.advisory_kpis(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare s jsonb; t jsonb; v_to date; v_fy uuid; v_wip numeric; v_income numeric; v_bill numeric;
begin
  if not erp.can_read(p_company) then return null; end if;
  s := erp.service_profitability(p_company, p_year, p_month); t := s->'totals';
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  select id into v_fy from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date;
  select coalesce(sum(erp.account_balance_in_year(a.id, v_fy, v_to)), 0) into v_wip
  from (select asset_account_id as id from erp.service_jobs where company_id = p_company and asset_account_id is not null) a;
  v_income := (t->>'income')::numeric; v_bill := (t->>'billable')::numeric;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', extract(day from v_to)::int, 'template', 'advisory', 'counted', true,
    'facts', jsonb_build_object('income', v_income, 'result', t->'result', 'margin', t->'margin', 'idle', t->'idle', 'idle_share', t->'idle_share', 'others', t->'others', 'missing_cost', t->'missing_cost',
      'grades', s->'grades', 'jobs', s->'jobs', 'totals', t),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'utilization', 'unit', 'pct', 'value', t->'utilization', 'parts', jsonb_build_object('billable', v_bill, 'available', t->'available')),
      jsonb_build_object('code', 'realization', 'unit', 'pct', 'value', t->'realization', 'parts', jsonb_build_object('income', v_income, 'standard', t->'standard')),
      jsonb_build_object('code', 'income_hour', 'unit', 'eur', 'value', case when v_bill > 0 then round(v_income / v_bill, 2) end, 'parts', jsonb_build_object('income', v_income, 'billable', v_bill)),
      jsonb_build_object('code', 'retainer_share', 'unit', 'pct', 'value', case when v_income > 0 then round((t->>'retainers')::numeric / v_income * 100, 2) end,
        'parts', jsonb_build_object('retainers', t->'retainers', 'income', v_income)),
      jsonb_build_object('code', 'job_margin', 'unit', 'pct', 'value', t->'margin_pct', 'parts', jsonb_build_object('margin', t->'margin', 'income', v_income)),
      jsonb_build_object('code', 'idle_cost', 'unit', 'eur', 'value', t->'idle', 'parts', jsonb_build_object('cost', t->'operating_cost', 'used', t->'cost')),
      jsonb_build_object('code', 'wip', 'unit', 'eur', 'value', v_wip, 'parts', '{}'::jsonb)));
end $$;

do $$ declare f text; begin
  foreach f in array array['save_rate_card(jsonb)', 'save_service_staff(jsonb)', 'save_service_job(jsonb)', 'save_timesheet(jsonb)', 'delete_timesheet(jsonb)', 'wip_month_end(uuid, int, int)',
    'bill_hours(jsonb)', 'timesheets_month(uuid, int, int)', 'save_recurring(jsonb)', 'run_recurring(uuid, int, int)', 'recurring_month(uuid, int, int)', 'post_outlay(jsonb)',
    'outlay_pending(uuid, uuid, date)', 'outlay_register(uuid)', 'outlays_list(uuid)', 'service_profitability(uuid, int, int)', 'advisory_kpis(uuid, int, int)'] loop
    execute format('revoke all on function erp.%s from public, anon', f);
    execute format('grant execute on function erp.%s to authenticated', f);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 7) Funciones de antes que cambian (copia de la vigente con el cambio marcado «0135»)
-- ---------------------------------------------------------------------
-- 0135 · v0.96.0 · el avance en horas (con su trabajo) y las dos preguntas de la inversión del sujeto pasivo (AF-142)
CREATE OR REPLACE FUNCTION erp.save_contract(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_id uuid := nullif(btrim(p->>'id'), '')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_name text := btrim(p->>'name');
  v_price numeric := nullif(btrim(p->>'price'), '')::numeric;
  v_cost numeric := nullif(btrim(p->>'estimated_cost'), '')::numeric;
  v_start date := nullif(btrim(p->>'start_date'), '')::date;
  v_end date := nullif(btrim(p->>'end_date'), '')::date;
  v_ret numeric := coalesce(nullif(btrim(p->>'retention_pct'), '')::numeric, 0);
  v_war int := coalesce(nullif(btrim(p->>'warranty_months'), '')::int, 12);
  v_cert numeric := nullif(btrim(p->>'certification_amount'), '')::numeric;
  v_partner erp.business_partners; tc erp.tax_codes; v erp.contracts; v_dept uuid; c text; v_acc uuid; v_label text; v_n int := 0;
  v_measure text := coalesce(nullif(btrim(p->>'measure'), ''), 'cost'); v_tax text := nullif(btrim(p->>'tax_code'), '');   -- 0135
  v_promoter boolean := coalesce((p->>'customer_promoter')::boolean, false); v_building boolean := coalesce((p->>'building_work')::boolean, false);
  a_income uuid; a_asset uuid; a_liab uuid; a_prov uuid; a_exp uuid; a_rev uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the contract'; end if;
  if v_ret < 0 or v_ret >= 100 then raise exception 'The guarantee retention is a percentage from 0 to 99.99'; end if;
  if v_war not between 0 and 240 then raise exception 'The warranty lasts from 0 to 240 months'; end if;
  if v_cert is not null and v_cert <= 0 then raise exception 'The certification amount must be greater than zero'; end if;
  if v_start is null or v_end is null or v_end < v_start then raise exception 'Write the start and the end of the contract (the end cannot be earlier)'; end if;
  if v_id is not null then
    select * into v from erp.contracts where id = v_id and company_id = v_company for update;
    if not found then raise exception 'Contract not found (or no permission)'; end if;
    if v.status = 'closed' then raise exception 'Contract % is closed', v.code; end if;
    update erp.contracts set name = v_name, name_en = coalesce(nullif(btrim(p->>'name_en'), ''), name_en), end_date = greatest(v_end, v.start_date),
      retention_pct = v_ret, warranty_months = v_war, certification_amount = v_cert where id = v_id;
    return jsonb_build_object('id', v_id, 'code', v.code);
  end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Contract code: up to 8 letters or digits'; end if;
  if exists (select 1 from erp.contracts where company_id = v_company and code = v_code)
     or exists (select 1 from erp.departments where company_id = v_company and code = v_code) then
    raise exception 'Code % is already used by a contract or a department', v_code;
  end if;
  if v_price is null or v_price <= 0 then raise exception 'The price of the contract must be greater than zero'; end if;
  if v_measure not in ('cost', 'hours') then raise exception 'Progress is measured in cost or in hours'; end if;   -- 0135
  if v_measure = 'hours' then v_cost := coalesce(nullif(btrim(p->>'estimated_hours'), '')::numeric, v_cost); end if;
  if v_measure = 'hours' and (v_cost is null or v_cost <= 0) then raise exception 'The estimated hours must be greater than zero'; end if;
  if v_measure = 'hours' and exists (select 1 from erp.service_jobs where company_id = v_company and code = v_code) then raise exception 'Code % is already used by another job', v_code; end if;
  if v_cost is null or v_cost <= 0 then raise exception 'The estimated cost must be greater than zero'; end if;
  select * into v_partner from erp.business_partners where id = nullif(btrim(p->>'partner_id'), '')::uuid and company_id = v_company;
  if v_partner.id is null or v_partner.partner_type not in ('customer', 'debtor') then raise exception 'Choose the customer of the contract'; end if;
  -- 0135 · AF-142: la inversión del sujeto pasivo pide las dos cosas: cliente promotor o contratista y obra de edificación
  --   (Ley 20/1991, art. 19.1.2.º h). Con dos síes es obligatoria; si falta una, el IGIC normal.
  if v_promoter and v_building and (select tax_territory from erp.companies where id = v_company) = 'canary_islands' then
    v_tax := 'IGIC_ISP_V';
  elsif v_tax = 'IGIC_ISP_V' then
    raise exception 'The reverse charge needs a customer who is the developer or main contractor and building work: use the normal IGIC';
  end if;
  select * into tc from erp.tax_codes where code = v_tax;
  if tc.code is null then raise exception 'Choose the tax code of the contract'; end if;
  if tc.rate_category = 'reverse_charge_sale' then perform erp.enable_reverse_charge_sale(v_company); end if;
  if not exists (select 1 from erp.tax_setup where company_id = v_company and tax_code = tc.code and not blocked) then
    raise exception 'Tax code % is not set up for this company (Taxes tab)', tc.code;
  end if;

  v_dept := (erp.save_department(jsonb_build_object('company_id', v_company, 'code', v_code, 'name', left(v_name, 60), 'name_en', p->>'name_en',
    'kind', 'operating', 'sort', (select coalesce(max(sort), 0) + 10 from erp.departments where company_id = v_company and kind = 'operating')))->>'id')::uuid;
  a_income := erp.retail_account(v_company, null, '705', left(case v_measure when 'hours' then 'Servicios · ' else 'Obra ejecutada · ' end || v_name, 80));
  a_asset  := erp.retail_account(v_company, null, '4309', left(case v_measure when 'hours' then 'Trabajo hecho y sin facturar · ' else 'Pendiente de certificar · ' end || v_name, 80));
  a_liab   := erp.retail_account(v_company, null, '4999', left('Facturado de más · ' || v_name, 80));
  a_prov   := erp.retail_account(v_company, null, erp.onerous_prefix('provision'), left('Provisión por contrato con pérdidas · ' || v_name, 80));
  a_exp    := erp.retail_account(v_company, null, erp.onerous_prefix('expense'), left('Dotación por contrato con pérdidas · ' || v_name, 80));
  a_rev    := erp.retail_account(v_company, null, erp.onerous_prefix('reversal'), left('Exceso de provisión por contrato con pérdidas · ' || v_name, 80));
  insert into erp.account_departments (company_id, gl_account_id, department_id)
  select v_company, x, v_dept from unnest(array[a_income, a_exp, a_rev]) x
  on conflict (company_id, gl_account_id) do update set department_id = excluded.department_id;

  insert into erp.contracts (company_id, code, name, name_en, partner_id, department_id, price, start_date, end_date, tax_code, retention_pct,
    measure, customer_promoter, building_work,   -- 0135
    warranty_months, certification_amount, income_account_id, asset_account_id, liability_account_id, provision_account_id, expense_account_id, reversal_account_id)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''), v_partner.id, v_dept, v_price, v_start, v_end, tc.code, v_ret,
    v_measure, v_promoter, v_building,
    v_war, v_cert, a_income, a_asset, a_liab, a_prov, a_exp, a_rev) returning * into v;
  insert into erp.contract_revisions (company_id, contract_id, revision_date, estimated_cost) values (v_company, v.id, v_start, v_cost);

  -- 0135 · medido en horas: su trabajo, para apuntar los partes
  if v_measure = 'hours' then
    insert into erp.service_jobs (company_id, code, name, name_en, kind, partner_id, contract_id, tax_code, sort, income_account_id, asset_account_id)
    values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''), 'contract', v_partner.id, v.id, tc.code, coalesce(nullif(p->>'sort', '')::int, 0), a_income, a_asset);
  end if;

  -- una subcuenta de gasto por obra y por clase de coste, ya asignada a su departamento
  for c in select distinct btrim(x) from jsonb_array_elements_text(coalesce(p->'cost_accounts', '[]'::jsonb)) x order by 1 loop
    if c !~ '^6[0-9]{2}$' or c like '69%' then raise exception 'Cost accounts are 3-digit groups of expenses (601, 607, 640…): %', c; end if;
    v_label := coalesce((select g.name from erp.gl_accounts g where g.company_id = v_company and g.account_no = c), 'Gasto ' || c);
    v_acc := erp.retail_account(v_company, null, c, left(v_label || ' · ' || v_name, 80));
    insert into erp.account_departments (company_id, gl_account_id, department_id) values (v_company, v_acc, v_dept)
    on conflict (company_id, gl_account_id) do update set department_id = excluded.department_id;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('id', v.id, 'code', v.code, 'cost_accounts', v_n);
end $function$
;

-- 0135 · v0.96.0 · un contrato medido en horas avanza con sus partes, y no lleva provisión (no se conoce su coste en euros)
CREATE OR REPLACE FUNCTION erp.contract_figures(p_company uuid, p_year integer, p_month integer)
 RETURNS TABLE(contract_id uuid, estimated numeric, first_estimate numeric, cost_month numeric, cost numeric, income numeric, income_month numeric, certified_month numeric, certified numeric, balance numeric, provision numeric, provision_move numeric, posted_income numeric, posted_balance numeric, posted_provision numeric, posted_move numeric, done boolean, later boolean, to_post numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with d as (select make_date(p_year, p_month, 1) as d0, (make_date(p_year, p_month, 1) + interval '1 month')::date - 1 as d1),
  c as (select k.* from erp.contracts k, d where k.company_id = p_company and k.start_date <= d.d1 and (k.closed_on is null or k.closed_on >= d.d0)),
  x as (
    select c.id, c.price, c.asset_account_id, c.measure,
      coalesce((select r.estimated_cost from erp.contract_revisions r where r.contract_id = c.id and r.revision_date <= d.d1 order by r.revision_date desc limit 1), 0) as est,
      (select r.estimated_cost from erp.contract_revisions r where r.contract_id = c.id order by r.revision_date limit 1) as est0,
      -- el coste incurrido: los gastos del departamento (sin las provisiones, 69x)
      case c.measure when 'hours' then th.total else cm.total end as cost, case c.measure when 'hours' then th.this else cm.this end as cost_m,   -- 0135
       ct.total as cert, ct.this as cert_m,
      -- el último mes calculado hasta este (si es este mismo, está hecho) y el anterior
      l as last, pr as prev
    from c cross join d
    cross join lateral (select coalesce(sum(jl.debit - jl.credit), 0) as total, coalesce(sum(jl.debit - jl.credit) filter (where j.posting_date >= d.d0), 0) as this
      from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id and g.account_no like '6%' and g.account_no not like '69%'
      join erp.journal_lines jl on jl.gl_account_id = g.id and jl.company_id = p_company join erp.journal_entries j on j.id = jl.entry_id
      where ad.company_id = p_company and ad.department_id = c.department_id and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date <= d.d1) cm
    -- 0135 · en horas: las de sus partes
    cross join lateral (select coalesce(sum(t.hours), 0) as total, coalesce(sum(t.hours) filter (where t.work_date >= d.d0), 0) as this
      from erp.service_jobs sj join erp.timesheets t on t.job_id = sj.id where sj.contract_id = c.id and t.work_date <= d.d1) th
    -- lo certificado: lo facturado contra la 4309 del contrato
    cross join lateral (select coalesce(sum(il.amount * il.sign), 0) as total, coalesce(sum(il.amount * il.sign) filter (where i.posting_date >= d.d0), 0) as this
      from erp.invoices i join erp.invoice_lines il on il.invoice_id = i.id and il.gl_account_id = c.asset_account_id
      where i.contract_id = c.id and i.invoice_type = 'sale' and i.posting_date <= d.d1) ct
    left join lateral (select m.* from erp.contract_months m where m.contract_id = c.id and (m.year, m.month) <= (p_year, p_month) order by m.year desc, m.month desc limit 1) l on true
    left join lateral (select m.* from erp.contract_months m where m.contract_id = c.id and (m.year, m.month) < (p_year, p_month) order by m.year desc, m.month desc limit 1) pr on true),
  y as (select x.*, erp.contract_income(x.price, x.cost, x.est) as inc from x),
  z as (select y.*, case y.measure when 'hours' then 0 else erp.contract_provision(y.price, y.est, y.cost, y.inc) end as prov from y)
  select z.id, z.est, z.est0, z.cost_m, z.cost, z.inc, z.inc - coalesce((z.prev).income, 0), z.cert_m, z.cert, z.inc - z.cert,
    z.prov, z.prov - coalesce((z.prev).provision, 0),
    coalesce((z.last).income, 0), coalesce((z.last).balance, 0), coalesce((z.last).provision, 0),
    case when ((z.last).year, (z.last).month) = (p_year, p_month) then (z.last).provision_move else 0 end,
    coalesce(((z.last).year, (z.last).month) = (p_year, p_month), false),
    exists (select 1 from erp.contract_months m where m.contract_id = z.id and (m.year, m.month) > (p_year, p_month)),
    abs(z.inc - coalesce((z.last).income, 0)) + abs(z.prov - coalesce((z.last).provision, 0))
      + abs(greatest(z.cert - z.inc, 0) - greatest(-coalesce((z.last).balance, 0), 0))
  from z;
$function$
;

-- 0135 · v0.96.0 · los mensajes, también para los contratos en horas
CREATE OR REPLACE FUNCTION erp.contract_month_end(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_to date; v_fy erp.fiscal_years; x record; k erp.contracts; v_entry uuid; v_n int; v_ids int[] := '{}'; v_lab text;
  v_a numeric; v_l numeric; v_i numeric; v_dot numeric; v_rev numeric; v_inc numeric := 0; v_mov numeric := 0; v_ct int := 0;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  v_fy := erp.open_year_of(p_company, v_to);
  v_lab := lpad(p_month::text, 2, '0') || '/' || p_year;
  if (select status from erp.accounting_periods where fiscal_year_id = v_fy.id and v_to between starting_date and ending_date) <> 'open' then
    raise exception 'The month % is closed: reopen it first', v_lab;
  end if;
  perform pg_advisory_xact_lock(hashtext('contracts/' || p_company));
  if exists (select 1 from erp.contract_months m where m.company_id = p_company and (m.year, m.month) > (p_year, p_month)) then
    raise exception 'A later month already has its contracts calculated';
  end if;
  for x in select f.* from erp.contract_figures(p_company, p_year, p_month) f join erp.contracts c on c.id = f.contract_id
           where c.status = 'open' order by c.code loop
    select * into k from erp.contracts where id = x.contract_id;
    if x.cost > x.estimated and k.measure = 'hours' then   -- 0135
      raise exception 'Contract % already has % hours of the % estimated: revise its hours first', k.code, x.cost, x.estimated;
    end if;
    if x.cost > x.estimated then
      raise exception 'Contract % has already spent % of the % estimated: revise its cost first', k.code, x.cost, x.estimated;
    end if;
    -- cuánto se mueve cada cuenta. La 4309 ya bajó con las certificaciones: antes = ingreso apuntado − certificado + pasivo apuntado
    v_l := greatest(-x.balance, 0) - greatest(-x.posted_balance, 0);
    v_a := greatest(x.balance, 0) - (x.posted_income - x.certified + greatest(-x.posted_balance, 0));
    v_i := x.income - x.posted_income;
    v_dot := greatest(x.provision_move, 0) - greatest(x.posted_move, 0);
    v_rev := greatest(-x.provision_move, 0) - greatest(-x.posted_move, 0);
    v_entry := null; v_n := 0;
    if v_a <> 0 or v_l <> 0 or v_i <> 0 or v_dot <> 0 or v_rev <> 0 then
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
      values (p_company, v_fy.id, v_to, 'Grado de avance de ' || v_lab || ' · ' || k.name, k.code || '-' || p_year || '-' || lpad(p_month::text, 2, '0'))
      returning id into v_entry;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
      select v_entry, p_company, row_number() over (order by q.o), q.acc, greatest(q.d, 0), greatest(-q.d, 0), q.txt
      from (values (1, k.asset_account_id, v_a, 'Hecho y sin certificar'), (2, k.liability_account_id, -v_l, 'Certificado de más: se debe obra al cliente'),
                   (3, k.income_account_id, -v_i, 'Ingreso por el avance del mes'), (4, k.expense_account_id, v_dot, 'Pérdida prevista del contrato'),
                   (5, k.provision_account_id, v_rev - v_dot, 'Provisión por contrato con pérdidas'), (6, k.reversal_account_id, -v_rev, 'La pérdida ya está en los costes: se devuelve la provisión')
           ) q(o, acc, d, txt) where q.d <> 0;
      v_ids := v_ids || erp.post_entry(v_entry);
    end if;
    insert into erp.contract_months (company_id, contract_id, year, month, estimated_cost, cost, income, income_month, certified, balance, provision, provision_move, entry_ids)
    values (p_company, k.id, p_year, p_month, x.estimated, x.cost, x.income, x.income_month, x.certified, x.balance, x.provision, x.provision_move,
            case when v_entry is null then '{}' else array[v_entry] end)
    on conflict (contract_id, year, month) do update set estimated_cost = excluded.estimated_cost, cost = excluded.cost, income = excluded.income,
      income_month = excluded.income_month, certified = excluded.certified, balance = excluded.balance, provision = excluded.provision,
      provision_move = excluded.provision_move, entry_ids = erp.contract_months.entry_ids || excluded.entry_ids, updated_at = now();
    v_inc := v_inc + x.income_month; v_mov := v_mov + x.provision_move; v_ct := v_ct + 1;
  end loop;
  if v_ct = 0 then raise exception 'There is no open contract in that month'; end if;
  return jsonb_build_object('contracts', v_ct, 'income', v_inc, 'provision_move', v_mov, 'entries', to_jsonb(v_ids));
end $function$
;

-- 0135 · v0.96.0 · revisar las horas previstas de un contrato medido en horas
CREATE OR REPLACE FUNCTION erp.contract_revise(p_contract uuid, p_cost numeric, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare k erp.contracts; v_last erp.contract_revisions; v_spent numeric;
begin
  select * into k from erp.contracts where id = p_contract for update;
  if k.id is null or not erp.can_write(k.company_id) then raise exception 'Contract not found (or no permission)'; end if;
  if k.status = 'closed' then raise exception 'Contract % is closed: its cost cannot be revised', k.code; end if;
  if p_cost is null or p_cost <= 0 then raise exception 'The estimated cost must be greater than zero'; end if;
  if p_date is null then raise exception 'Write the date of the revision'; end if;
  select * into v_last from erp.contract_revisions where contract_id = k.id order by revision_date desc limit 1;
  if p_date <= v_last.revision_date then raise exception 'The revision must be later than the last one (%)', v_last.revision_date; end if;
  if p_cost = v_last.estimated_cost then raise exception 'The estimated cost has not changed'; end if;
  if exists (select 1 from erp.contract_months m where m.contract_id = k.id
             and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 >= p_date) then
    raise exception 'That month already has its contracts calculated: date the revision in the next one';
  end if;
  select coalesce(sum(jl.debit - jl.credit), 0) into v_spent
  from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id and g.account_no like '6%' and g.account_no not like '69%'
  join erp.journal_lines jl on jl.gl_account_id = g.id join erp.journal_entries j on j.id = jl.entry_id
  where ad.company_id = k.company_id and ad.department_id = k.department_id and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date <= p_date;
  if k.measure = 'hours' then   -- 0135
    select coalesce(sum(t.hours), 0) into v_spent from erp.service_jobs sj join erp.timesheets t on t.job_id = sj.id where sj.contract_id = k.id and t.work_date <= p_date;
  end if;
  if p_cost < v_spent then raise exception 'Contract % has already spent %: the estimated cost cannot be lower', k.code, v_spent; end if;
  insert into erp.contract_revisions (company_id, contract_id, revision_date, estimated_cost) values (k.company_id, k.id, p_date, round(p_cost, 2));
  return jsonb_build_object('contract', k.code, 'before', v_last.estimated_cost, 'after', round(p_cost, 2), 'loss', case k.measure when 'hours' then 0 else greatest(round(p_cost, 2) - k.price, 0) end);
end $function$
;

-- 0135 · v0.96.0 · la factura de un contrato puede llevar retención de IRPF y suplidos
CREATE OR REPLACE FUNCTION erp.contract_certify(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare k erp.contracts; r record; v_date date := nullif(btrim(p->>'date'), '')::date; v_amount numeric := nullif(btrim(p->>'amount'), '')::numeric; v_n int; i erp.invoices;
  v_out numeric := nullif(btrim(p->>'outlay'), '')::numeric;   -- 0135
begin
  select * into k from erp.contracts where id = nullif(btrim(p->>'contract_id'), '')::uuid;
  if k.id is null or not erp.can_write(k.company_id) then raise exception 'Contract not found (or no permission)'; end if;
  if v_date is null then raise exception 'Write the date of the certification'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The certification amount must be greater than zero'; end if;
  select count(*) + 1 into v_n from erp.invoices x where x.contract_id = k.id and x.invoice_type = 'sale' and x.document_kind = 'invoice';
  select * into r from erp.post_invoice(jsonb_build_object('company_id', k.company_id, 'invoice_type', 'sale', 'document_kind', 'invoice',
    'partner_id', k.partner_id, 'invoice_date', v_date, 'contract_id', k.id, 'retention_pct', case when k.retention_pct > 0 then k.retention_pct end,
    'description', coalesce(nullif(btrim(p->>'description'), ''), case k.measure when 'hours' then 'Factura ' else 'Certificación ' end || v_n || ' · ' || k.name),
    'withholding_code', p->>'withholding_code',   -- 0135
    'lines', jsonb_build_array(jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = k.asset_account_id),
      'amount', v_amount, 'tax_code', k.tax_code, 'description', case k.measure when 'hours' then 'Trabajo facturado' else 'Obra certificada' end))
      || case when v_out > 0 then jsonb_build_array(jsonb_build_object('outlay', true, 'amount', v_out, 'description', 'Suplidos')) else '[]'::jsonb end));   -- 0135
  if nullif(btrim(p->>'due_date'), '') is not null then
    update erp.invoices set due_date = (p->>'due_date')::date where id = r.invoice_id;
  end if;
  select * into i from erp.invoices where id = r.invoice_id;
  return jsonb_build_object('invoice_id', i.id, 'invoice_no', i.invoice_no, 'entry_no', r.entry_no, 'base', i.total_base, 'tax', i.total_tax,
    'total', i.total_amount, 'retention', i.retention_amount, 'outlay', i.outlay_amount, 'to_collect', i.total_amount - i.withholding_amount - i.retention_amount + i.outlay_amount);
end $function$
;

-- 0135 · v0.96.0 · en qué se mide cada contrato; con horas no hay margen en euros (lo da la rentabilidad por trabajo)
CREATE OR REPLACE FUNCTION erp.contracts_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_c jsonb; v_t jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'name', c.name, 'name_en', c.name_en, 'customer', bp.name, 'price', c.price,
      'start_date', c.start_date, 'end_date', c.end_date, 'tax_code', c.tax_code, 'retention_pct', c.retention_pct, 'warranty_months', c.warranty_months,
      'certification_amount', c.certification_amount, 'measure', c.measure, 'customer_promoter', c.customer_promoter, 'building_work', c.building_work,   -- 0135
      'status', c.status, 'closed_on', c.closed_on,
      'estimated', f.estimated, 'first_estimate', f.first_estimate, 'cost', f.cost, 'cost_month', f.cost_month,
      'progress', erp.contract_progress(f.cost, f.estimated), 'income', f.income, 'income_month', f.income_month, 'certified', f.certified,
      'certified_month', f.certified_month, 'balance', f.balance, 'provision', f.provision, 'provision_move', f.provision_move,
      'expected_margin', case c.measure when 'cost' then c.price - f.estimated end, 'expected_margin_pct', case c.measure when 'cost' then round((c.price - f.estimated) / c.price * 100, 2) end,
      'actual_margin', case c.measure when 'cost' then f.income - f.cost - f.provision end, 'cost_to_finish', f.estimated - f.cost, 'backlog', c.price - f.income,
      'done', f.done, 'later', f.later, 'to_post', f.to_post, 'over', f.cost > f.estimated,
      'retained', coalesce((select sum(r.amount - r.released) from erp.retentions r where r.contract_id = c.id and r.side = 'sale'
        and r.posting_date <= (make_date(p_year, p_month, 1) + interval '1 month')::date - 1), 0),
      'revisions', (select jsonb_agg(jsonb_build_object('date', r.revision_date, 'cost', r.estimated_cost, 'margin', case c.measure when 'cost' then c.price - r.estimated_cost end) order by r.revision_date)
        from erp.contract_revisions r where r.contract_id = c.id),
      'months', coalesce((select jsonb_agg(jsonb_build_object('year', m.year, 'month', m.month, 'estimated', m.estimated_cost, 'cost', m.cost,
          'income', m.income, 'income_month', m.income_month, 'certified', m.certified, 'balance', m.balance, 'provision', m.provision,
          'provision_move', m.provision_move) order by m.year, m.month) from erp.contract_months m where m.contract_id = c.id), '[]'::jsonb),
      'accounts', (select jsonb_agg(g.account_no || ' · ' || g.name order by g.account_no) from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id
        where ad.department_id = c.department_id and g.account_no like '6%' and g.account_no not like '69%')) order by c.code), '[]'::jsonb),
    jsonb_build_object('income_month', coalesce(sum(f.income_month), 0), 'to_certify', coalesce(sum(greatest(f.balance, 0)), 0),
      'over_certified', coalesce(sum(greatest(-f.balance, 0)), 0), 'provision', coalesce(sum(f.provision), 0), 'backlog', coalesce(sum(c.price - f.income), 0),
      'to_post', coalesce(sum(f.to_post) filter (where c.status = 'open'), 0), 'done', coalesce(bool_and(f.done) filter (where c.status = 'open'), false),
      'later', coalesce(bool_or(f.later), false))
    into v_c, v_t
  from erp.contract_figures(p_company, p_year, p_month) f join erp.contracts c on c.id = f.contract_id join erp.business_partners bp on bp.id = c.partner_id;
  return jsonb_build_object('year', p_year, 'month', p_month, 'contracts', v_c, 'totals', v_t,
    'any', exists (select 1 from erp.contracts where company_id = p_company),
    -- el último mes calculado: la pantalla se abre en él
    'last', (select jsonb_build_object('year', x.year, 'month', x.month) from erp.contract_months x where x.company_id = p_company order by x.year desc, x.month desc limit 1));
end $function$
;

-- 0135 · v0.96.0 · solo los contratos medidos en costes
CREATE OR REPLACE FUNCTION erp.construction_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m jsonb; r jsonb; t record; v_result numeric; v_to date;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  m := erp.contracts_month(p_company, p_year, p_month); r := erp.retentions_list(p_company, v_to);
  select coalesce(sum(x.price), 0) as price, coalesce(sum(x.estimated), 0) as estimated, coalesce(sum(x.cost), 0) as cost, coalesce(sum(x.income), 0) as income,
         coalesce(sum(x.provision), 0) as provision, coalesce(sum(x.certified), 0) as certified, count(*) as n into t
  from jsonb_to_recordset(m->'contracts') x(price numeric, estimated numeric, cost numeric, income numeric, provision numeric, certified numeric, measure text)
  where x.measure = 'cost';   -- 0135
  -- el resultado del año hasta el mes (con la estructura)
  select coalesce(sum(l.credit - l.debit), 0) into v_result from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between make_date(p_year, 1, 1) and v_to and g.account_no ~ '^[67]';
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', extract(day from v_to)::int, 'template', 'construction', 'counted', true,
    'facts', jsonb_build_object('n', t.n, 'price', t.price, 'income', t.income, 'result', v_result, 'done', m#>'{totals,done}',
      'contracts', (select coalesce(jsonb_agg(x - 'months' - 'revisions' - 'accounts' order by x->>'code'), '[]'::jsonb) from jsonb_array_elements(m->'contracts') x where x->>'measure' = 'cost')),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'backlog', 'unit', 'eur', 'value', t.price - t.income, 'parts', jsonb_build_object('price', t.price, 'income', t.income)),
      jsonb_build_object('code', 'cost_to_finish', 'unit', 'eur', 'value', t.estimated - t.cost, 'parts', jsonb_build_object('estimated', t.estimated, 'cost', t.cost)),
      jsonb_build_object('code', 'expected_margin', 'unit', 'pct', 'value', case when t.price > 0 then round((t.price - t.estimated) / t.price * 100, 2) end,
        'parts', jsonb_build_object('price', t.price, 'estimated', t.estimated)),
      jsonb_build_object('code', 'actual_margin', 'unit', 'pct', 'value', case when t.income > 0 then round((t.income - t.cost - t.provision) / t.income * 100, 2) end,
        'parts', jsonb_build_object('income', t.income, 'cost', t.cost, 'provision', t.provision)),
      jsonb_build_object('code', 'to_certify', 'unit', 'eur', 'value', (m#>>'{totals,to_certify}')::numeric, 'parts', '{}'::jsonb),
      jsonb_build_object('code', 'over_certified', 'unit', 'eur', 'value', (m#>>'{totals,over_certified}')::numeric, 'parts', '{}'::jsonb),
      jsonb_build_object('code', 'retained_receivable', 'unit', 'eur', 'value', (r->>'receivable')::numeric, 'parts', '{}'::jsonb),
      jsonb_build_object('code', 'retained_payable', 'unit', 'eur', 'value', (r->>'payable')::numeric, 'parts', '{}'::jsonb)));
end $function$
;

-- 0135 · v0.96.0 · la vista de facturas: con los suplidos se cobra más que el total
create or replace view erp.v_invoices with (security_invoker = true) as
select i.id, i.company_id, fy.year as fiscal_year, i.invoice_type, i.document_kind, i.invoice_no, i.external_document_no, i.invoice_date,
       i.posting_date, i.description, i.partner_id, bp.name as partner_name, bp.vat_registration_no, g.account_no as partner_account_no,
       i.total_base, i.total_tax, i.total_amount, je.entry_no, ci.invoice_no as corrected_invoice_no,
       coalesce(ci.external_document_no, i.corrected_reference) as corrected_reference,
       i.withholding_code, i.withholding_base, i.withholding_amount,
       i.total_amount - i.withholding_amount - i.retention_amount + i.outlay_amount as amount_due,
       i.total_surcharge, coalesce(i.due_date, i.invoice_date) as due_date,
       i.contract_id, k.code as contract_code, i.retention_pct, i.retention_amount, i.retention_due_date,
       exists (select 1 from erp.invoice_tax_lines t join erp.tax_codes c on c.code = t.tax_code
               where t.invoice_id = i.id and c.rate_category = 'reverse_charge_sale') as reverse_charge_sale,
       i.outlay_amount
from erp.invoices i
join erp.fiscal_years fy on fy.id = i.fiscal_year_id
join erp.business_partners bp on bp.id = i.partner_id
left join erp.gl_accounts g on g.id = bp.gl_account_id
join erp.journal_entries je on je.id = i.entry_id
left join erp.invoices ci on ci.id = i.corrected_invoice_id
left join erp.contracts k on k.id = i.contract_id;

-- 0135 · v0.96.0 · la línea de suplido (440, fuera de la base) y la factura de un trabajo por horas (4309 y su descuento)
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
  v_con_acc   uuid;                 -- 0134: la 4309 del contrato que se certifica
  v_ret_amt   numeric := 0;         -- 0134: retención de garantía
  v_outlay    numeric := 0;         -- 0135: suplidos
  v_job_acc   text := coalesce(current_setting('erp.job_engine', true), '');   -- 0135: la 4309 del trabajo que factura erp.bill_hours
begin
  -- 0134 · v0.95.0: el contrato y la retención de garantía (también los que hereda una rectificativa)
  p := erp.contract_invoice_payload(p);
  if v_type = 'sale' and nullif(p->>'contract_id', '') is not null then
    select k.asset_account_id into v_con_acc from erp.contracts k where k.id = (p->>'contract_id')::uuid;
  end if;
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
           nullif(x.l->>'advance_invoice_id', '')::uuid as adv,   -- 0103: la línea que descuenta un anticipo
           coalesce((x.l->>'outlay')::boolean, false) as outlay, coalesce((x.l->>'discount')::boolean, false) as discount   -- 0135
    from jsonb_array_elements(p->'lines') with ordinality as x(l, ord)
  loop
    -- 0135 · suplido: ni cuenta, ni impuesto, ni base. Solo cuánto se le pide al cliente de lo que se pagó por él
    if r.outlay then
      if v_type <> 'sale' or v_kind <> 'invoice' or erp.invoice_is_advance(p) then raise exception 'Line %: outlays go only in an ordinary issued invoice', r.n; end if;
      if upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR')) <> 'EUR' then raise exception 'Line %: an outlay needs an invoice in euros in this lab', r.n; end if;
      if coalesce(nullif(r.amount_txt, '')::numeric, 0) <= 0 then raise exception 'Line %: the amount must be greater than zero', r.n; end if;
      v_outlay := v_outlay + round(r.amount_txt::numeric, 2);
      continue;
    end if;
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
    -- 0134: la certificación de un contrato no es ingreso (lo pone el avance): reduce lo pendiente de certificar (4309)
    if v_con_acc is not null and r.adv is null and not erp.invoice_is_advance(p) and a.id <> v_con_acc then
      raise exception 'Line %: a certification goes to the account of its contract (%), not to %', r.n,
        (select g.account_no from erp.gl_accounts g where g.id = v_con_acc), a.account_no;
    end if;
    -- v0.35.0: la venta de un inmovilizado se factura a su cuenta (20x / 21x / 22x); la baja la hace el módulo
    if v_type = 'sale' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) <> '7' and left(a.account_no, 2) not in ('20', '21', '22')
       and a.id is distinct from v_con_acc   -- 0134
       and a.id::text <> v_job_acc           -- 0135: el trabajo en curso, solo desde erp.bill_hours
       -- 0133 · AF-138: el depósito de la apertura (su IGIC se declaró al cobrarlo), solo desde la salida de una estancia
       and not (a.account_no like '438%' and coalesce(current_setting('erp.stay_engine', true), '') = 'on') then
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
    -- 0134: la venta con inversión del sujeto pasivo, solo en facturas emitidas y a un empresario (con su NIF)
    if tc.rate_category = 'reverse_charge_sale' and v_type <> 'sale' then
      raise exception 'Line %: % (sale under the reverse charge) is only for issued invoices', r.n, r.code;
    end if;
    if tc.rate_category = 'reverse_charge_sale' and nullif(btrim(v_partner.vat_registration_no), '') is null then
      raise exception 'Line %: a sale under the reverse charge needs a business customer with its tax ID', r.n;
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
                     or (v_type = 'sale' and a.account_no like '438%' and not erp.invoice_is_advance(p))   -- 0133
                     or (r.discount and v_job_acc <> '')   -- 0135: el descuento sobre la tarifa
                     or r.adv is not null then -1 else 1 end;   -- 0103: descontar un anticipo también reduce

    v_work := v_work || jsonb_build_object(
      'n', r.n, 'gl_account_id', a.id, 'account_no', a.account_no, 'account_name', a.name,
      'amount', round(r.amount_txt::numeric, 2), 'tax_code', r.code, 'sign', v_sign, 'rate', tc.rate_pct,
      'description', r.descr,
      'cat', tc.rate_category, 're_pct', tc.equivalence_surcharge_pct, 'ttype', tc.tax_type,
      'in_acc', s.input_account_id, 'out_acc', s.output_account_id, 're_acc', s.surcharge_account_id);
  end loop;

  -- 0135 · suplidos: no más de lo pendiente de ese cliente, y siempre con algo propio que facturar
  if v_outlay > 0 then
    if jsonb_array_length(v_work) = 0 then raise exception 'An invoice needs at least one line of its own besides the outlays'; end if;
    if v_outlay > erp.outlay_pending(v_company, v_partner.id, v_posting) then
      raise exception 'Only % of outlays is pending with %: you cannot invoice %', erp.outlay_pending(v_company, v_partner.id, v_posting), v_partner.name, v_outlay;
    end if;
  end if;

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

  -- 0134 · 3 bis) Retención de garantía sobre la base: se queda en su subcuenta (4305 / 4306 · 4005 / 4006) hasta que acaba la garantía
  if nullif(p->>'retention_pct', '') is not null then
    v_ret_amt := round(v_base_total * (p->>'retention_pct')::numeric / 100, 2);
    if v_ret_amt <> 0 then
      v_n := v_n + 1;
      line_no := v_n;
      select ra.account_id into gl_account_id from erp.retention_accounts ra
      where ra.partner_id = v_partner.id and ra.is_long = (p->>'retention_long')::boolean;
      -- en la vista previa puede no existir aún: se crea al registrar la primera factura con retención
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = gl_account_id;
      account_no := coalesce(account_no, left(v_pacc.account_no, 3) || case when (p->>'retention_long')::boolean then '6' else '5' end || '…');
      account_name := coalesce(account_name, 'Retención de garantía · ' || v_partner.name);
      debit  := case when (v_type = 'purchase') = (v_ret_amt > 0) then 0 else abs(v_ret_amt) end;
      credit := case when (v_type = 'purchase') = (v_ret_amt > 0) then abs(v_ret_amt) else 0 end;
      tax_code := null; tax_base := null; line_role := 'retention';
      src_line := null; amount := null; sign := null; description := null;
      return next;
    end if;
  end if;
  v_wh_amt := v_wh_amt + v_ret_amt;   -- 0134: al tercero, ni una ni otra

  -- 0135 · 3 ter) Suplidos: se recupera lo pagado por el cliente (440 H). Suma a lo que se le cobra, no al total de la factura
  if v_outlay > 0 then
    v_n := v_n + 1;
    line_no := v_n;
    select o.account_id into gl_account_id from erp.outlays o where o.company_id = v_company limit 1;
    select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = gl_account_id;
    debit := 0; credit := v_outlay; tax_code := null; tax_base := null; line_role := 'outlay';
    src_line := null; amount := null; sign := null; description := 'Suplidos';
    return next;
    v_wh_amt := v_wh_amt - v_outlay;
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

-- 0135 · v0.96.0 · guarda los suplidos de la factura y los reparte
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
  -- 0130 · moneda extranjera
  v_cur       text;
  v_rate      numeric;
  v_base_fc   numeric;
  v_ret       numeric;   -- 0134: retención de garantía
  v_outlay    numeric;   -- 0135: suplidos
begin
  -- 0130 · v0.91.0: en divisa, cada línea se pasa a euros al tipo del día (importe en divisa / tipo, al céntimo) y desde
  -- ahí todo sigue igual: el IGIC o el IVA se calcula sobre la base en euros. En euros no cambia nada (tipo 1).
  p := erp.fx_invoice_payload(p);
  v_cur := p->>'currency_code'; v_rate := (p->>'fx_rate')::numeric;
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
      if c.currency_code <> v_cur then   -- 0130
        raise exception 'The credit memo must be in the currency of the invoice it corrects (%)', c.currency_code;
      end if;
    end if;
  end if;

  select * into v_fy from erp.fiscal_years
  where company_id = v_company and v_posting between starting_date and ending_date;
  if v_fy.id is null then
    raise exception 'No fiscal year for date %', v_posting;
  end if;

  -- 0134 · v0.95.0: el contrato y la retención de garantía, con su subcuenta creada si es la primera vez
  p := erp.contract_invoice_payload(p);
  if nullif(p->>'retention_pct', '') is not null then
    perform erp.retention_account(v_partner.id, (p->>'retention_long')::boolean);
  end if;

  -- Cálculo (valida líneas, cuentas, tipos y regla del lado)
  select jsonb_agg(to_jsonb(e)) into v_lines from erp.invoice_entry_lines(p) e;
  select e.tax_base, case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end
    into v_wh_base, v_wh_amt
  from jsonb_to_recordset(v_lines) as e(tax_base numeric, debit numeric, credit numeric, line_role text)
  where e.line_role = 'withholding';

  select case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end into v_ret   -- 0134
  from jsonb_to_recordset(v_lines) as e(debit numeric, credit numeric, line_role text) where e.line_role = 'retention';

  select e.credit into v_outlay from jsonb_to_recordset(v_lines) as e(credit numeric, line_role text) where e.line_role = 'outlay';   -- 0135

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
  -- 0130 · el total en divisa: la base tal como se escribió (con su signo) + el impuesto pasado a divisa al mismo tipo
  if v_cur <> 'EUR' then
    select sum(e.sign * nullif(p->'lines'->(e.src_line - 1)->>'amount_fc', '')::numeric) into v_base_fc
    from jsonb_to_recordset(v_lines) as e(src_line int, sign int, line_role text) where e.line_role = 'base';
    v_base_fc := round(v_base_fc + (v_tax + v_surcharge) * v_rate, 2);
  end if;

  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, external_document_no,
                            partner_id, invoice_date, posting_date, description, corrected_invoice_id, corrected_reference,
                            total_base, total_tax, total_amount, entry_id,
                            withholding_code, withholding_base, withholding_amount, total_surcharge, is_advance,
                            currency_code, fx_rate, book_fx_rate, total_amount_fc,
                            contract_id, retention_pct, retention_amount, retention_due_date, outlay_amount)   -- 0134 y 0135
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p),   -- 0103: factura de anticipo
          v_cur, v_rate, v_rate, v_base_fc,   -- 0130: divisa, tipo inicial, tipo en libros y total en divisa
          nullif(p->>'contract_id', '')::uuid, case when v_ret is not null then (p->>'retention_pct')::numeric end, coalesce(v_ret, 0),   -- 0134
          case when v_ret is not null then (p->>'retention_due_date')::date end, coalesce(v_outlay, 0))
  returning id into v_inv;

  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign,
                                 advance_invoice_id, material_id, quantity, product_id)
  select v_inv, v_company, e.src_line, e.gl_account_id, e.description, e.amount, e.tax_code, e.sign,
         case when erp.invoice_is_advance(p) then null   -- 0105 · SEG-34: la factura de anticipo no descuenta nada
              else nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid end,   -- 0103: la línea que descuenta un anticipo
         (select m.id from erp.materials m where m.company_id = v_company
           and m.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'material'))),   -- 0120: material del almacén
         nullif(p->'lines'->(e.src_line - 1)->>'quantity', '')::numeric,
         (select cp.id from erp.cost_products cp where cp.company_id = v_company
           and cp.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'product')))   -- 0125: producto vendido (cajas)
  from jsonb_to_recordset(v_lines) as e(src_line int, gl_account_id uuid, description text, amount numeric,
                                        tax_code text, sign int, line_role text)
  where e.line_role = 'base';

  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, surcharge_amount, deductible,
                                     deductible_amount)
  select v_inv, v_company, x.tax_code, x.tax_base, x.tax_amount, x.surcharge_amount, x.deductible,
         case when v_type = 'purchase' then x.deductible_amount else 0 end
  from jsonb_to_recordset(v_taxes) as x(tax_code text, tax_base numeric, tax_amount numeric, surcharge_amount numeric,
                                        deductible boolean, deductible_amount numeric);
  if v_ret is not null then perform erp.retention_register(v_inv); end if;   -- 0134
  if v_outlay > 0 then perform erp.outlay_register(v_inv); end if;   -- 0135
  -- 0120 · la factura de compra con material crea su entrada en el kárdex
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'material'), '') is not null) then
    perform erp.stock_invoice_lines(v_inv, p);
  end if;
  -- 0125 · la factura emitida con producto guarda las cajas vendidas (el pronóstico las lee)
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'product'), '') is not null) then
    perform erp.invoice_product_check(v_inv, p);
  end if;
  perform set_config('erp.invoice_engine', 'off', true);

  return query select v_inv, v_no, v_entry_no;
exception
  when unique_violation then
    raise exception 'Invoice % of % is already registered', v_ext, v_partner.name;
end $function$
;

-- 0135 · v0.96.0 · lo pendiente de cobrar incluye los suplidos
CREATE OR REPLACE FUNCTION erp.open_items(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text, partner_account_no text, invoice_date date, posting_date date, due_date date, amount_due numeric, credited numeric, paid numeric, pending numeric, status text, days_overdue integer)
 LANGUAGE sql
 STABLE
AS $function$
  with d as (select coalesce(p_date, current_date) as d),
  base as (
    select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, bp.name, g.account_no,
           i.invoice_date, i.posting_date, coalesce(i.due_date, i.invoice_date) as due,
           i.total_amount - i.withholding_amount - i.retention_amount + i.outlay_amount   -- 0134 y 0135
             -- 0130 · v0.91.0: en divisa, lo que el cierre puso al día (en euros no hay filas)
             + coalesce((select sum(r.amount) from erp.invoice_fx_revaluations r
                         where r.invoice_id = i.id and r.revaluation_date <= d.d), 0) as due_amount,
           coalesce((select sum(c.total_amount - c.withholding_amount - c.retention_amount) from erp.invoices c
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
$function$
;

-- 0135 · v0.96.0 · busca solo su factura (antes recorría todas las de la empresa: con 1.100 al año, cada cobro tardaba 25 milésimas)
CREATE OR REPLACE FUNCTION erp.invoice_pending(p_invoice uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
AS $function$
  select o.pending from erp.invoices i cross join lateral erp.open_items(i.company_id, '9999-12-31') o where i.id = p_invoice and o.invoice_id = i.id;
$function$
;

-- 0135 · v0.96.0 · cobra también los suplidos
CREATE OR REPLACE FUNCTION erp.case_payment(e uuid, p_type text, p_partner uuid, p_date date, p_invoice uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', p_type, 'partner_id', p_partner,
    'payment_date', p_date, 'cash_account_no', '57200001',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', p_invoice,
      'amount', (select i.total_amount - coalesce(i.withholding_amount, 0) - i.retention_amount + i.outlay_amount from erp.invoices i where i.id = p_invoice)))));
end $function$
;

-- 0135 · v0.96.0 · en cada factura, el tercero queda por el total menos las retenciones y más los suplidos
CREATE OR REPLACE FUNCTION erp.integrity_checks(p_company uuid, p_year integer)
 RETURNS TABLE(code text, sort integer, status text, expected numeric, actual numeric, detail jsonb, title text, title_en text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy    erp.fiscal_years;
  v_close erp.year_closings;
  v_n     int;
  v_a     numeric;
  v_b     numeric;
  v_c     numeric;
  v_d     numeric;
  v_det   jsonb;
  v_cf    jsonb;
begin
  select * into v_fy from erp.fiscal_years f where f.company_id = p_company and f.year = p_year;
  if not found then return; end if;
  select * into v_close from erp.year_closings y where y.company_id = p_company and y.fiscal_year_id = v_fy.id;

  -- 1) Cada asiento cuadra
  select count(*), coalesce(jsonb_agg(x.entry_no order by x.entry_no) filter (where x.rn <= 20), '[]')
    into v_n, v_det
  from (select e.entry_no, row_number() over (order by e.entry_no) rn
        from erp.journal_entries e join erp.journal_lines l on l.entry_id = e.id
        where e.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted'
        group by e.id, e.entry_no having sum(l.debit) <> sum(l.credit)) x;
  code := 'entries_balanced'; sort := 10; status := case when v_n = 0 then 'ok' else 'fail' end;
  expected := 0; actual := v_n; detail := v_det;
  title := 'Cada asiento cuadra (Debe = Haber)'; title_en := 'Every entry balances (debit = credit)';
  return next;

  -- 2) Sumas y saldos
  select coalesce(sum(t.total_debit), 0), coalesce(sum(t.total_credit), 0) into v_a, v_b
  from erp.trial_balance(p_company, p_year) t;
  code := 'trial_balance'; sort := 20; status := case when v_a = v_b then 'ok' else 'fail' end;
  expected := v_a; actual := v_b; detail := null;
  title := 'Sumas y saldos: total Debe = total Haber'; title_en := 'Trial balance: total debits = total credits';
  return next;

  -- 3) Activo = Patrimonio neto + Pasivo
  select coalesce(max(f.amount) filter (where f.code = 'ACT'), 0), coalesce(max(f.amount) filter (where f.code = 'PNP'), 0)
    into v_a, v_b
  from erp.financial_statement(p_company, p_year, 'balance') f;
  code := 'balance_sheet'; sort := 30; status := case when v_a = v_b then 'ok' else 'fail' end;
  expected := v_a; actual := v_b; detail := null;
  title := 'Activo = Patrimonio neto + Pasivo'; title_en := 'Assets = Equity + Liabilities';
  return next;

  -- 4) Tras el cierre, la 129 recibe exactamente el resultado de la PyG
  code := 'result_129'; sort := 40; title := 'La regularización lleva a la 129 el resultado de la PyG';
  title_en := 'The closing of the P&L takes the P&L result to account 129'; detail := null;
  if v_close.id is null or v_close.closing_pl_entry_id is null then
    status := 'n/a'; expected := null; actual := null;
  else
    select coalesce(max(f.amount) filter (where f.code = 'PD'), 0) into v_a from erp.financial_statement(p_company, p_year, 'pyg') f;
    select coalesce(sum(l.credit - l.debit), 0) into v_b
    from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
    where l.entry_id = v_close.closing_pl_entry_id and g.account_no like '129%';
    status := case when v_a = v_b then 'ok' else 'fail' end; expected := v_a; actual := v_b;
  end if;
  return next;

  -- 5) Apertura del año siguiente = cierre de este, cuenta a cuenta (cierre + apertura = 0)
  code := 'opening_closing'; sort := 50; title := 'La apertura del año siguiente es el cierre de este, cuenta a cuenta';
  title_en := 'Next year''s opening equals this year''s closing, account by account';
  if v_close.id is null or v_close.closing_entry_id is null or v_close.opening_entry_id is null then
    status := 'n/a'; expected := null; actual := null; detail := null;
  else
    select count(*), coalesce(jsonb_agg(x.account_no order by x.account_no) filter (where x.rn <= 20), '[]') into v_n, v_det
    from (select g.account_no, row_number() over (order by g.account_no) rn
          from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
          where l.entry_id in (v_close.closing_entry_id, v_close.opening_entry_id)
          group by g.account_no having sum(l.debit - l.credit) <> 0) x;
    status := case when v_n = 0 then 'ok' else 'fail' end; expected := 0; actual := v_n; detail := v_det;
  end if;
  return next;

  -- 6) Asiento + contraasiento = cero, cuenta a cuenta
  select count(*), coalesce(jsonb_agg(x.entry_no order by x.entry_no) filter (where x.rn <= 20), '[]') into v_n, v_det
  from (select o.entry_no, row_number() over (order by o.entry_no) rn
        from erp.journal_entries r
        join erp.journal_entries o on o.id = r.reversal_of
        where r.company_id = p_company and r.fiscal_year_id = v_fy.id and r.status = 'posted'
          and exists (select 1 from erp.journal_lines l where l.entry_id in (r.id, o.id)
                      group by l.gl_account_id having sum(l.debit - l.credit) <> 0)) x;
  code := 'reversals_zero'; sort := 60; status := case when v_n = 0 then 'ok' else 'fail' end;
  expected := 0; actual := v_n; detail := v_det;
  title := 'Un asiento y su contraasiento suman cero'; title_en := 'An entry and its reversal add up to zero';
  return next;

  -- 7) La línea del tercero de cada factura = total − retención (recibida: Haber · emitida: Debe)
  select count(*), coalesce(jsonb_agg(x.invoice_no order by x.invoice_no) filter (where x.rn <= 20), '[]') into v_n, v_det
  from (select i.invoice_no, row_number() over (order by i.invoice_no) rn
        from erp.invoices i
        join erp.business_partners bp on bp.id = i.partner_id
        where i.company_id = p_company and i.fiscal_year_id = v_fy.id
          and (select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l
               where l.entry_id = i.entry_id and l.gl_account_id = bp.gl_account_id)
              <> (i.total_amount - i.withholding_amount - i.retention_amount + i.outlay_amount) * case i.invoice_type when 'sale' then 1 else -1 end) x;
  code := 'invoice_partner'; sort := 70; status := case when v_n = 0 then 'ok' else 'fail' end;
  expected := 0; actual := v_n; detail := v_det;
  title := 'En cada factura, el tercero queda por el total menos la retención';
  title_en := 'In every invoice, the partner is posted at total minus withholding';
  return next;

  -- 8) 472 / 477 de los asientos de las facturas = cuotas del libro registro
  --    477: repercutido de las ventas + recargo de equivalencia + autorrepercusión (ISP, adquisición intracomunitaria)
  --    472: soportado deducible de las compras (con prorrata, solo la parte deducible)
  select coalesce(sum(case when g.account_no like '477%' then l.credit - l.debit else 0 end), 0),
         coalesce(sum(case when g.account_no like '472%' then l.debit - l.credit else 0 end), 0)
    into v_a, v_b
  from erp.invoices i
  join erp.journal_lines l on l.entry_id = i.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where i.company_id = p_company and i.fiscal_year_id = v_fy.id;
  select coalesce(sum(case when r.invoice_type = 'sale' then r.tax_amount + coalesce(r.surcharge_amount, 0)
                           when r.rate_category in ('reverse_charge', 'intra_eu_acquisition') then r.tax_amount
                           else 0 end), 0),
         coalesce(sum(case when r.invoice_type = 'purchase' then r.deductible_amount else 0 end), 0)
    into v_c, v_d
  from erp.v_invoice_register r where r.company_id = p_company and r.fiscal_year = p_year;
  code := 'tax_register'; sort := 80;
  status := case when v_a = v_c and v_b = v_d then 'ok' else 'fail' end;
  expected := v_c + v_d; actual := v_a + v_b;
  detail := jsonb_build_object('ledger_477', v_a, 'register_output', v_c, 'ledger_472', v_b, 'register_input', v_d);
  title := 'Las 472 / 477 de las facturas = las cuotas del libro registro';
  title_en := 'Invoice 472 / 477 postings = the VAT register amounts';
  return next;

  -- 9) Variación de la tesorería = EFE directo = EFE indirecto
  v_cf := erp.cash_flow_check(p_company, p_year);
  v_a := (v_cf->>'cash_change')::numeric;
  v_b := (v_cf->'indirect'->>'total')::numeric;
  v_c := (v_cf->'direct'->>'total')::numeric;
  code := 'cash_flow'; sort := 90; status := case when v_a = v_b and v_a = v_c then 'ok' else 'fail' end;
  expected := v_a; actual := v_b; detail := jsonb_build_object('cash_change', v_a, 'indirect', v_b, 'direct', v_c);
  title := 'Variación de la tesorería (57) = EFE directo = EFE indirecto';
  title_en := 'Change in cash (57) = direct cash flow = indirect cash flow';
  return next;

  -- 10) v0.41.0 · Gasto por impuesto en la contabilidad (630) = el de la declaración contabilizada (corriente + diferido)
  --     Con la regularización, la 129 recibe el resultado antes de impuestos menos ese gasto (invariante 4).
  select (r.result->>'tax_expense')::numeric into v_c from erp.corporate_tax_returns r
  where r.fiscal_year_id = v_fy.id and r.status = 'posted';
  code := 'corporate_tax'; sort := 100;
  if v_c is null then
    status := 'n/a'; expected := null; actual := null; detail := null;
  else
    select coalesce(sum(l.debit - l.credit), 0) into v_a
    from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = p_company and l.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted'
      and e.entry_type not in ('closing_pl', 'closing') and g.account_no like '630%';
    status := case when v_a = v_c then 'ok' else 'fail' end; expected := v_c; actual := v_a;
    detail := jsonb_build_object('ledger_630', v_a, 'return_tax_expense', v_c);
  end if;
  title := 'Gasto por impuesto (630) = el de la declaración del Impuesto sobre Sociedades';
  title_en := 'Income tax expense (630) = the corporate income tax return';
  return next;
end $function$
;

-- 0135 · v0.96.0 · el trabajo en curso y los suplidos son del motor (no son asientos a mano)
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
     and not exists (select 1 from erp.settlements sl where sl.entry_id = e.id)   -- v0.94.0: liquidaciones de intermediarios
     and not exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))   -- v0.94.0: devoluciones
     and not exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))   -- v0.94.0: devoluciones esperadas
     and not exists (select 1 from erp.contract_months cm2 where e.id = any (cm2.entry_ids))   -- v0.95.0: grado de avance de los contratos
     and not exists (select 1 from erp.retention_moves rmv where rmv.entry_id = e.id)   -- v0.95.0: retenciones de garantía
     and not exists (select 1 from erp.job_months jm where e.id = any (jm.entry_ids))   -- v0.96.0: trabajo en curso por horas
     and not exists (select 1 from erp.outlays ol where ol.entry_id = e.id)   -- v0.96.0: suplidos
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- 0135 · v0.96.0 · las comprobaciones saben que el trabajo en curso y los suplidos vienen de su módulo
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
    -- 0133 · v0.94.0: el recuento del comercio, la mercancía devuelta, las devoluciones esperadas y las liquidaciones de intermediarios
    union all select x, 7, 'inventory' from erp.goods_counts gc, unnest(array[gc.entry_id, gc.undo_entry_id]) x where gc.company_id = p_company
    union all select sr.stock_entry_id, 7, 'inventory' from erp.sales_returns sr where sr.company_id = p_company
    union all select x, 6, 'provision' from erp.return_months rm, unnest(rm.entry_ids) x where rm.company_id = p_company
    -- 0134 · v0.95.0: el grado de avance de los contratos y las retenciones de garantía
    union all select x, 4, 'accrual' from erp.contract_months cm, unnest(cm.entry_ids) x where cm.company_id = p_company
    union all select rv.entry_id, 13, 'payment' from erp.retention_moves rv where rv.company_id = p_company
    -- 0135 · v0.96.0: el trabajo en curso por horas y los suplidos
    union all select x, 4, 'accrual' from erp.job_months jm, unnest(jm.entry_ids) x where jm.company_id = p_company
    union all select ol.entry_id, 13, 'payment' from erp.outlays ol where ol.company_id = p_company
    union all select sl.entry_id, 13, 'payment' from erp.settlements sl where sl.company_id = p_company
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
$function$
;

-- 0135 · v0.96.0 · las comprobaciones saben que el trabajo en curso y los suplidos vienen de su módulo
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
    -- 0133 · v0.94.0: el recuento del comercio, la mercancía devuelta, las devoluciones esperadas y las liquidaciones de intermediarios
    union all select x, 7, 'inventory' from erp.goods_counts gc, unnest(array[gc.entry_id, gc.undo_entry_id]) x where gc.company_id = p_company
    union all select sr.stock_entry_id, 7, 'inventory' from erp.sales_returns sr where sr.company_id = p_company
    union all select x, 6, 'provision' from erp.return_months rm, unnest(rm.entry_ids) x where rm.company_id = p_company
    -- 0134 · v0.95.0: el grado de avance de los contratos y las retenciones de garantía
    union all select x, 4, 'accrual' from erp.contract_months cm, unnest(cm.entry_ids) x where cm.company_id = p_company
    union all select rv.entry_id, 13, 'payment' from erp.retention_moves rv where rv.company_id = p_company
    -- 0135 · v0.96.0: el trabajo en curso por horas y los suplidos
    union all select x, 4, 'accrual' from erp.job_months jm, unnest(jm.entry_ids) x where jm.company_id = p_company
    union all select ol.entry_id, 13, 'payment' from erp.outlays ol where ol.company_id = p_company
    union all select sl.entry_id, 13, 'payment' from erp.settlements sl where sl.company_id = p_company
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
$function$
;

-- 0135 · v0.96.0 · la 4309 de los trabajos por horas cuadra con su módulo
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
        union all
        -- 0134 · v0.95.0: lo pendiente de certificar de cada contrato (ingreso apuntado − certificado + lo que ya está en el pasivo)
        select k.asset_account_id, coalesce(cm.income, 0) + greatest(-coalesce(cm.balance, 0), 0)
               - coalesce((select sum(il.amount * il.sign) from erp.invoices ci join erp.invoice_lines il on il.invoice_id = ci.id and il.gl_account_id = k.asset_account_id
                           where ci.contract_id = k.id and ci.invoice_type = 'sale' and ci.posting_date <= v_to), 0)
        from erp.contracts k left join lateral (select m.income, m.balance from erp.contract_months m where m.contract_id = k.id
          and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 <= v_to order by m.year desc, m.month desc limit 1) cm on true
        where k.company_id = p_company
        union all
        -- 0135 · v0.96.0: el trabajo hecho y sin facturar de cada trabajo por horas (lo apuntado − lo que ya salió en sus facturas)
        select sj.asset_account_id,
               coalesce((select sum(jm.move) from erp.job_months jm where jm.job_id = sj.id and (make_date(jm.year, jm.month, 1) + interval '1 month')::date - 1 <= v_to), 0)
               - coalesce((select sum(jb.wip_amount) from erp.job_bills jb where jb.job_id = sj.id and jb.bill_date <= v_to), 0)
        from erp.service_jobs sj where sj.company_id = p_company and sj.kind = 'hourly'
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
                       or exists (select 1 from erp.stays st join erp.payments sp on sp.id = st.applied_payment_id where sp.entry_id = e.id)
                       -- v0.94.0: la factura de salida que descuenta un depósito, las devoluciones y su ajuste de fin de mes
                       or exists (select 1 from erp.stays st join erp.invoices si on si.id = st.invoice_id where si.entry_id = e.id and st.deposit > 0)
                       or exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))
                       or exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))
                       or exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))
                       -- v0.95.0: el grado de avance de los contratos (4999 y 4994)
                       or exists (select 1 from erp.contract_months cm where e.id = any (cm.entry_ids))) as module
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

-- 0135 · v0.96.0 · P4 · la plantilla de asesoría
CREATE OR REPLACE FUNCTION erp.sector_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
  -- 0133 · v0.94.0: y la de tienda online (erp.online_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'online' then
    return erp.online_kpis(p_company, p_year, p_month);
  end if;
  -- 0134 · v0.95.0: y la de constructora (erp.construction_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'construction' then
    return erp.construction_kpis(p_company, p_year, p_month);
  end if;
  -- 0135 · v0.96.0: y la de asesoría (erp.advisory_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'advisory' then
    return erp.advisory_kpis(p_company, p_year, p_month);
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
end $function$
;

-- 0135 · v0.96.0 · P4 · la plantilla «advisory» en los datos del negocio
CREATE OR REPLACE FUNCTION erp.save_business_facts(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
  if v_template not in ('retail', 'hotel', 'online', 'construction', 'advisory') then raise exception 'Unknown sector template: %', v_template; end if;
  if v_template = 'hotel' and v_rooms is null then raise exception 'Write the number of rooms of the hotel'; end if;
  insert into erp.business_facts (company_id, year, month, surface_m2, staff, template, rooms, available_nights, occupied_nights)
  select v_company, v_year, m, v_surface, v_staff, v_template, v_rooms,
         nullif(btrim(p->>'available_nights'), '')::int, nullif(btrim(p->>'occupied_nights'), '')::int
  from generate_series(coalesce(v_month, 1), coalesce(v_month, 12)) m
  on conflict (company_id, year, month) do update set surface_m2 = excluded.surface_m2, staff = excluded.staff, template = excluded.template,
    rooms = excluded.rooms, available_nights = excluded.available_nights, occupied_nights = excluded.occupied_nights;
  get diagnostics v_n = row_count;
  return jsonb_build_object('months', v_n);
end $function$
;

-- 0135 · v0.96.0 · AF-142 · la nave: el cliente promueve su propia nave y la obra es de edificación
CREATE OR REPLACE FUNCTION erp.construction_case_jable(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare k jsonb := erp.construction_case_data(); c text; v_entry uuid; v_a uuid; v_b uuid; v uuid;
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

  -- Los terceros (todos ficticios)
  select partner_id into v_a from erp.create_partner(e, 'customer', 'Almacenes Ficticios del Sureste SL', 'B38241014');
  select partner_id into v_b from erp.create_partner(e, 'customer', 'Particular de la vivienda (ficticio)', '87654321X');
  update erp.business_partners set payment_days = 60 where id in (v_a, v_b);
  select partner_id into v from erp.create_partner(e, 'vendor', 'Materiales Ficticios de Obra SL', 'B38241022');
  update erp.business_partners set payment_days = 30 where id = v;
  select partner_id into v from erp.create_partner(e, 'vendor', 'Estructuras Ficticias del Norte SL', 'B38241030');
  update erp.business_partners set payment_days = 30 where id = v;
  perform erp.create_partner(e, 'creditor', 'Oficinas Ficticias del Puerto SL', 'B38241048');

  -- 2. Los dos contratos, con su departamento y sus cuentas de gasto
  perform erp.save_contract(jsonb_build_object('company_id', e, 'code', 'OBRAA', 'name', 'Nave industrial', 'name_en', 'Industrial warehouse', 'partner_id', v_a,
    'price', 1200000, 'estimated_cost', 1000000, 'start_date', '2026-03-01', 'end_date', '2027-06-30', 'tax_code', 'IGIC7', 'customer_promoter', true, 'building_work', true, 'retention_pct', k->'retention',
    'warranty_months', 12, 'certification_amount', k->'cert_a', 'cost_accounts', '["601", "607", "640", "642"]'::jsonb));
  perform erp.save_contract(jsonb_build_object('company_id', e, 'code', 'OBRAB', 'name', 'Vivienda unifamiliar', 'name_en', 'Single-family house', 'partner_id', v_b,
    'price', 300000, 'estimated_cost', 270000, 'start_date', '2026-06-01', 'end_date', '2027-03-31', 'tax_code', 'IGIC7', 'customer_promoter', false, 'building_work', true, 'retention_pct', k->'retention',
    'warranty_months', 12, 'certification_amount', k->'cert_b', 'cost_accounts', '["601", "640", "642"]'::jsonb));

  foreach c in array array['57200001:Banco', '21300001:Maquinaria de obra', '28130001:Amortización acumulada de maquinaria', '10000001:Capital social', '11300001:Reservas voluntarias',
    '64000003:Sueldos y salarios · Oficina', '64200003:Seguridad Social a cargo de la empresa · Oficina', '62100001:Alquiler de la oficina', '62600001:Comisión del aval',
    '68100001:Amortización del inmovilizado material', '46500001:Remuneraciones pendientes de pago', '47600001:Organismos de la Seguridad Social, acreedores'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  perform erp.save_department(jsonb_build_object('company_id', e, 'code', 'ESTR', 'name', 'Estructura', 'name_en', 'Overhead', 'kind', 'undistributed', 'sort', 90));
  foreach c in array array['64000003', '64200003', '62100001', '62600001', '68100001'] loop
    perform erp.assign_account_department(jsonb_build_object('company_id', e, 'account_no', c, 'department', 'ESTR'));
  end loop;
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'template', 'construction'));

  -- 1. El balance de apertura (01-01-2026)
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select v_entry, e, x.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x.acc), x.d, x.c
  from (values (1, '21300001', 240000::numeric, 0::numeric), (2, '28130001', 0, 48000), (3, '57200001', 260000, 0),
               (4, '10000001', 0, 150000), (5, '11300001', 0, 302000)) x(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  perform erp.retail_case_mark(e, 1, 0);

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.construction_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'jable_oscuro', p_mode, 2)
  on conflict (company_id) do update set case_key = excluded.case_key, next_month = 2, mode = excluded.mode, updated_at = now();
end $function$
;

-- ---------------------------------------------------------------------
-- 8) El caso «Asesores Mareta Alta, S. L. (ficticio)»: una asesoría, Tenerife, año 2026
-- ---------------------------------------------------------------------
--   Enero exacto (§3.1 a §3.3 del diseño): 6 personas que apuntan horas y una de administración; 60 igualas de pymes (18.000) y 20 de
--   autónomos (1.800); una revisión por horas (9.900 a tarifa, sin facturar) y la constitución de una empresa a precio cerrado
--   (3.000, 60 h previstas: la mitad hecha). Ingresos 31.200, costes 26.000, resultado 5.200. Capacidad ociosa 11.210.
--   Febrero exacto (§3.4): la revisión se factura por 9.000 (−900), la constitución termina y un cliente de iguala entra en concurso.
--   Marzo a diciembre: las igualas, un cliente por horas (7.000 a tarifa, facturado al 95 % el último día) y, en mayo y junio, 40
--   declaraciones de la renta de particulares cada mes, a 80 € con IGIC.
--   Sin retención de IRPF en las ventas: la asesoría es una S. L. (RD 439/2007, arts. 75 y 95; ADR 0107). El dato «withholding» del
--   caso lo decide: con 'IRPF15', las facturas a empresas y autónomos la llevarían.
--   De 2025 solo se cargan las dos cuotas (noviembre y diciembre) del cliente que entra en concurso; el año se cierra.
--   En «hasta el cierre», la factura por horas de diciembre y el IGIC del 4.º trimestre los haces tú.
insert into erp.cases (key, sort, title, title_en, description, description_en, tax_territory, legal_form, year, company_name) values
('mareta_alta', 80, 'Asesores Mareta Alta, S. L. (ficticio) · una asesoría por dentro',
 'Asesores Mareta Alta, S. L. (fictitious) · an advisory firm from the inside',
 'Asesoría en Tenerife (IGIC), año 2026. Vende horas de personas: su almacén es el tiempo del equipo. Vive de 80 cuotas fijas al mes y de algunos trabajos por horas. Cada trabajo deja más de la mitad de lo que ingresa, pero las horas que nadie factura se comen el 68 % de ese margen en enero. También verás los suplidos: dinero que se cobra y no es ingreso.',
 'An advisory firm in Tenerife (IGIC), year 2026. It sells people''s hours: its stock is the team''s time. It lives on 80 fixed monthly fees and some jobs by the hour. Every job leaves more than half of its income, but the hours nobody invoices eat 68 % of that margin in January. You will also see outlays: money that is collected and is not income.',
 'canary_islands', 'sl', 2026, 'Asesores Mareta Alta, S. L. (ficticio)')
on conflict (key) do update set sort = excluded.sort, title = excluded.title, title_en = excluded.title_en, description = excluded.description,
  description_en = excluded.description_en, tax_territory = excluded.tax_territory, legal_form = excluded.legal_form, year = excluded.year,
  company_name = excluded.company_name;

delete from erp.case_steps where case_key = 'mareta_alta';
insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('mareta_alta', 1, 'year', '1 de enero', '1 January', 'Balance de apertura', 'Opening balance sheet',
 '217, 430 y 572 a 281, 100, 113, 129 y 4750', 'Una asesoría necesita pocas cosas: ordenadores, mesas y dinero para pagar las nóminas. En clientes hay dos cuotas de 2025 sin cobrar: guárdate el dato para febrero.',
 'An advisory firm needs few things: computers, desks and money to pay salaries. Customers owe two fees from 2025: remember them in February.', 'entries', null),
('mareta_alta', 2, 'year', 'Día 1 de cada mes', 'Day 1 of every month', 'Las 80 igualas', 'The 80 monthly fees',
 '430 a 705 y 477 · 19.800 + 1.386', 'Una iguala es una cuota fija por un servicio de todo el mes. Se factura sola, desde «Facturas periódicas»: 60 pymes a 300 y 20 autónomos a 90. Un mes no se factura dos veces.',
 'A retainer is a fixed fee for a month of service. It is invoiced automatically, from «Recurring invoices»: 60 small companies at 300 and 20 self-employed at 90. A month is not invoiced twice.', 'recurring', null),
('mareta_alta', 3, 'year', 'Cada día', 'Every day', 'Los partes de horas', 'Timesheets',
 'Sin asiento', 'Cada persona apunta sus horas, el trabajo y el cliente. No es un asiento: es el dato que falta para saber qué cliente deja dinero.',
 'Each person records their hours, the job and the customer. It is not an entry: it is the missing figure to know which customer leaves money.', 'timesheets', null),
('mareta_alta', 4, 'year', '20 de enero', '20 January', 'Los suplidos', 'The outlays',
 '440 a 572 · 600', 'La asesoría paga la notaría y el registro de un cliente. La factura está a nombre del cliente: no es un gasto suyo, es dinero que le adelanta.',
 'The firm pays the notary and the registry for a customer. The invoice is in the customer''s name: it is not its own expense, it is money advanced.', 'outlays', null),
('mareta_alta', 5, 'year', '31 de enero', '31 January', 'La constitución de una empresa, a precio cerrado', 'Setting up a company, at a fixed price',
 '430 a 4309, 477 y 440 · 1.000 + 70 + 600', 'Precio 3.000 y 60 horas previstas. En enero se han hecho 30: la mitad. El ingreso es 1.500, aunque solo se facturen 1.000. Los 600 de suplidos se cobran en la misma factura, sin IGIC y fuera del ingreso.',
 'Price 3,000 and 60 estimated hours. In January 30 were worked: half. Income is 1,500, although only 1,000 is invoiced. The 600 of outlays is collected in the same invoice, without IGIC and outside income.', 'contracts', null),
('mareta_alta', 6, 'year', '31 de enero', '31 January', 'La revisión: hecha y sin facturar', 'The review: done and not invoiced',
 '4309 a 705 · 9.900', '170 horas de trabajo que se facturarán en febrero. El trabajo es de enero, así que el ingreso también: a la tarifa de cada persona.',
 '170 hours of work that will be invoiced in February. The work belongs to January, so the income does too: at each person''s rate.', 'timesheets', null),
('mareta_alta', 7, 'year', 'Fin de mes', 'Month end', 'La nómina', 'Payroll',
 '640 y 642 a 4751, 476 y 465 · 22.400', 'El gran coste de una asesoría: 6.000 el socio, 7.040 el equipo sénior, 7.200 el júnior y 2.160 la administración. Se paga igual, se facturen o no las horas.',
 'The big cost of an advisory firm: 6,000 the partner, 7,040 the senior team, 7,200 the junior team and 2,160 administration. It is paid just the same, whether the hours are invoiced or not.', 'entries', null),
('mareta_alta', 8, 'year', 'Cada mes', 'Every month', 'El resto de la estructura', 'The rest of the overhead',
 '621, 625, 629 y 472 a 410 · 681 a 281', 'Local, programa, seguro de responsabilidad civil, otros y amortización: 3.600. Con la administración, 5.760 al mes: 6 euros por cada hora del equipo.',
 'Office, software, liability insurance, others and depreciation: 3,600. With administration, 5,760 a month: 6 euros for each hour of the team.', 'invoices', null),
('mareta_alta', 9, 'year', 'Día 15', 'Day 15', 'Cobrar las igualas', 'Collecting the fees',
 '572 a 430', 'Se cobran a los 14 días. Todas menos una: ese cliente ya no pagó noviembre ni diciembre.',
 'They are collected after 14 days. All but one: that customer did not pay November or December either.', 'payments', null),
('mareta_alta', 10, 'year', '28 de febrero', '28 February', 'La revisión se factura con descuento', 'The review is invoiced at a discount',
 '430 y 705 a 4309 y 477 · 9.000', 'Valía 9.900 a tarifa y se cobra 9.000. Los 900 de menos bajan el ingreso de febrero. La realización se queda en el 90,91 %.',
 'It was worth 9,900 at standard rate and 9,000 is charged. The missing 900 lowers February income. Realization stays at 90.91 %.', 'timesheets', null),
('mareta_alta', 11, 'year', '28 de febrero', '28 February', 'La constitución termina', 'The company set-up ends',
 '4309 a 705 · 1.500 · 430 a 4309 y 477', 'Se hacen las otras 30 horas y se facturan los 2.000 que faltaban. La 4309 queda a cero: ya no hay nada hecho y sin facturar.',
 'The other 30 hours are worked and the remaining 2,000 is invoiced. Account 4309 goes to zero: nothing is left done and not invoiced.', 'contracts', null),
('mareta_alta', 12, 'year', '28 de febrero', '28 February', 'Un cliente entra en concurso', 'A customer goes insolvent',
 '694 a 490', 'Debe tres cuotas: noviembre, diciembre y enero. El juez lo declara en concurso y la asesoría da por perdido lo que le debe. Al estar en concurso, el gasto es deducible ya, sin esperar seis meses.',
 'It owes three fees: November, December and January. The court declares it insolvent and the firm writes down what it is owed. Because of the insolvency, the expense is deductible at once, without waiting six months.', 'adjustments', null),
('mareta_alta', 13, 'year', 'Desde marzo', 'From March', 'Trabajo por horas, facturado al 95 %', 'Work by the hour, invoiced at 95 %',
 '430 a 705 y 477 · 6.650', '120 horas al mes que valen 7.000 a tarifa. Se factura el mismo mes por 6.650: no queda nada en la 4309 y la realización es del 95 %.',
 '120 hours a month worth 7,000 at standard rate. It is invoiced in the same month for 6,650: nothing is left in 4309 and realization is 95 %.', 'timesheets', null),
('mareta_alta', 14, 'year', 'Mayo y junio', 'May and June', 'La campaña de la renta', 'The income tax season',
 '430 a 705 y 477 · 40 × 80', '40 declaraciones al mes para particulares, a 80 € más IGIC. Usan horas del equipo júnior que en otros meses nadie factura: el margen del mes sube casi todo lo que se ingresa.',
 '40 tax returns a month for private persons, at 80 € plus IGIC. They use hours of the junior team that nobody invoices in other months: almost all of that income goes to profit.', 'invoices', null),
('mareta_alta', 15, 'year', 'Cada trimestre', 'Every quarter', 'Liquidación del IGIC y retenciones', 'IGIC settlement and withholdings',
 '477 a 472 y 4750', 'Una asesoría compra poco y vende mucho servicio: casi siempre le toca pagar IGIC. También ingresa el IRPF de la nómina y del alquiler.',
 'An advisory firm buys little and sells a lot of service: it almost always pays IGIC. It also pays the income tax withheld from payroll and rent.', 'settlement', null),
('mareta_alta', 16, 'closing', '31 de diciembre', '31 December', 'Las horas de diciembre', 'The hours of December',
 '430 a 705 y 477 · 6.650', 'La última factura por horas del año. En «hasta el cierre» la haces tú, desde «Partes de horas», y después el IGIC del 4.º trimestre.',
 'The last invoice by the hour of the year. In «until closing» you do it, from «Timesheets», and then the 4th quarter IGIC.', 'timesheets', null);

-- Los datos fijos del caso (interna)
create or replace function erp.advisory_case_data()
returns jsonb language sql immutable as $$
  select jsonb_build_object(
    -- la retención de IRPF de las ventas a empresas y autónomos: null (una S. L. no la lleva) o 'IRPF15'
    'withholding', null,
    'fee_company', 300, 'fee_self', 90, 'review', 9000, 'setup_price', 3000, 'setup_hours', 60, 'setup_first', 1000, 'outlays', 600,
    'hourly_pct', 95, 'return_fee', 80, 'returns', 40,
    'wages', '[["64000001", 6000], ["64000002", 7040], ["64000003", 7200], ["64000004", 2160]]'::jsonb,   -- con la Seguridad Social de la empresa
    'rent', 1800, 'software', 400, 'insurance', 300, 'other', 700, 'depreciation', 400);
$$;
revoke all on function erp.advisory_case_data() from public, anon, authenticated;

-- Las horas de un mes: [[puesto, persona, trabajo, cliente, horas], …] repartidas en partes de 3 horas como mucho por los días laborables (interna)
create or replace function erp.advisory_case_hours(e uuid, m int, p_rows jsonb)
returns void language sql security definer set search_path = erp, public set jit = off as $$
  with days as (
    select d::date as d, row_number() over (order by d) - 1 as n, count(*) over () as total
    from generate_series(make_date(2026, m, 1)::timestamp, (make_date(2026, m, 1) + interval '1 month - 1 day'), interval '1 day') d
    where extract(isodow from d) < 6 and to_char(d, 'MM-DD') not in ('01-01', '01-06', '05-01', '10-12', '12-08', '12-25')),
  r as (select x.v->>0 as person, (x.v->>1)::uuid as job, (x.v->>2)::uuid as client, (x.v->>3)::numeric as hours, x.n from jsonb_array_elements(p_rows) with ordinality x(v, n)),
  c as (select r.person, r.job, r.client, least(3, r.hours - 3 * g) as hours, md5(r.person || r.n || '/' || g || '/' || m) as o
        from r cross join lateral generate_series(0, ceil(r.hours / 3)::int - 1) g),
  a as (select c.*, sum(c.hours) over w - c.hours as before, sum(c.hours) over (partition by c.person) as total from c window w as (partition by c.person order by c.o))
  insert into erp.timesheets (company_id, staff_id, work_date, job_id, partner_id, hours)
  select e, s.id, d.d, a.job, a.client, a.hours
  from a join erp.service_staff s on s.company_id = e and s.code = a.person join days d on d.n = floor(a.before / a.total * d.total);
$$;
revoke all on function erp.advisory_case_hours(uuid, int, jsonb) from public, anon, authenticated;

-- Un mes del caso
create or replace function erp.advisory_case_month(e uuid, m int, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  k jsonb := erp.advisory_case_data(); v_from date := make_date(2026, m, 1); v_to date; v_fy uuid; v_mk int; r record; f uuid; v_wh text; v_rows jsonb; v_lines jsonb; v_due numeric;
  j_pyme uuid; j_self uuid; j_rev uuid; j_set uuid; j_hour uuid; j_tax uuid; c_rev uuid; c_set uuid; c_hour uuid; c_bad uuid; ct uuid; v_set numeric[];
  landlord uuid; soft uuid; insurer uuid; office uuid; v_ss numeric; v_g numeric; v_irpf numeric; v_ssw numeric; v_ss_prev numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_to := (v_from + interval '1 month')::date - 1; v_wh := k->>'withholding';
  select id into v_fy from erp.fiscal_years where company_id = e and year = 2026;
  select id into j_pyme from erp.service_jobs where company_id = e and code = 'IGPYME';
  select id into j_self from erp.service_jobs where company_id = e and code = 'IGAUTO';
  select id, partner_id into j_rev, c_rev from erp.service_jobs where company_id = e and code = 'REVIS';
  select id, partner_id, contract_id into j_set, c_set, ct from erp.service_jobs where company_id = e and code = 'CONST';
  select id, partner_id into j_hour, c_hour from erp.service_jobs where company_id = e and code = 'HORAS';
  select id into j_tax from erp.service_jobs where company_id = e and code = 'RENTA';
  select id into c_bad    from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860060);
  select id into landlord from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3861001);
  select id into soft     from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3861002);
  select id into insurer  from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3861003);
  select id into office   from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3861004);
  select coalesce(max(entry_no), 0) into v_mk from erp.journal_entries where fiscal_year_id = v_fy;

  -- 2. Las igualas, el día 1
  perform erp.run_recurring(e, 2026, m);
  v_mk := erp.retail_case_mark(e, 2, v_mk);

  -- 3. Las horas del mes. Una pyme: media hora del socio, hora y media sénior y cuatro júnior. Un autónomo: una hora júnior
  select jsonb_agg(q.v) into v_rows from (
    select jsonb_build_array(h.person, fee.job_id, fee.partner_id, h.hours) as v
    from (select x.job_id, x.partner_id, row_number() over (partition by x.job_id order by b.vat_registration_no) as n from erp.recurring_invoices x join erp.business_partners b on b.id = x.partner_id
          where x.company_id = e) fee
    cross join lateral (
      select * from (values ('S1', 0.5), ('T' || (fee.n - 1) % 2 + 1, 1.5), ('J' || (fee.n - 1) % 3 + 1, 4.0)) p(person, hours) where fee.job_id = j_pyme
      union all select 'J' || (fee.n - 1) % 3 + 1, 1.0 where fee.job_id = j_self) h
    union all select jsonb_build_array(p.person, j_rev, c_rev, p.hours) from (values ('S1', 30), ('T1', 40), ('T2', 40), ('J1', 20), ('J2', 20), ('J3', 20)) p(person, hours) where m = 1
    union all select jsonb_build_array(p.person, j_set, c_set, p.hours) from (values ('T1', 10), ('J1', 20)) p(person, hours) where m in (1, 2)
    union all select jsonb_build_array(p.person, j_hour, c_hour, p.hours) from (values ('S1', 20), ('T1', 30), ('T2', 30), ('J2', 20), ('J3', 20)) p(person, hours) where m >= 3
    union all select jsonb_build_array('J' || (b.n - 1) % 3 + 1, j_tax, b.id, 1.5)
      from (select id, row_number() over (order by name) as n from erp.business_partners where company_id = e and name like 'Particular %') b
      where m in (5, 6) and (b.n - 1) / (k->>'returns')::int = m - 5) q;
  perform erp.advisory_case_hours(e, m, v_rows);

  -- 8. El local, el día 1, y lo demás de la estructura
  f := erp.case_invoice(e, 'purchase', landlord, v_from, 'ALQ-' || to_char(v_from, 'MM'), 'Alquiler del despacho',
         jsonb_build_array(jsonb_build_object('account_no', '62100001', 'amount', k->'rent', 'tax_code', 'IGIC7')), 'IRPF19');
  perform erp.case_payment(e, 'payment', landlord, v_from, f);
  f := erp.case_invoice(e, 'purchase', soft, v_from + 4, 'PRO-' || to_char(v_from, 'MM'), 'Cuota del programa de gestión',
         jsonb_build_array(jsonb_build_object('account_no', '62900001', 'amount', k->'software', 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', soft, v_from + 4, f);
  f := erp.case_invoice(e, 'purchase', office, v_from + 9, 'OTR-' || to_char(v_from, 'MM'), 'Suministros, material y limpieza',
         jsonb_build_array(jsonb_build_object('account_no', '62900002', 'amount', k->'other', 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', office, v_from + 9, f);
  perform erp.case_entry(e, v_from + 4, 'Seguro de responsabilidad civil de ' || to_char(v_from, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('62500001', k->'insurance', 0), jsonb_build_array('57200001', 0, k->'insurance')));
  v_mk := erp.retail_case_mark(e, 8, v_mk);

  -- 14. La campaña de la renta: particulares, con IGIC, cobradas en el momento
  if m in (5, 6) then
    for r in select q.id, q.n from (select id, row_number() over (order by name) as n from erp.business_partners where company_id = e and name like 'Particular %') q
             where (q.n - 1) / (k->>'returns')::int = m - 5 order by q.n loop
      f := erp.case_invoice(e, 'sale', r.id, v_from + 10 + ((r.n - 1) % (k->>'returns')::int / 4)::int, null, 'Declaración de la renta',
             jsonb_build_array(jsonb_build_object('account_no', (select g.account_no from erp.service_jobs s join erp.gl_accounts g on g.id = s.income_account_id where s.id = j_tax),
               'amount', k->'return_fee', 'tax_code', 'IGIC7')));
      perform erp.case_payment(e, 'collection', r.id, v_from + 10 + ((r.n - 1) % (k->>'returns')::int / 4)::int, f);
    end loop;
    v_mk := erp.retail_case_mark(e, 14, v_mk);
  end if;

  -- 9. Lo que vence este mes. El cliente del concurso no paga ninguna cuota hasta febrero
  for r in select i.id, i.partner_id, i.due_date from erp.invoices i
           where i.company_id = e and i.invoice_type = 'sale' and i.due_date between v_from and v_to and i.partner_id not in (c_set)
             and not (i.partner_id = c_bad and i.invoice_date < '2026-02-01')
             and not exists (select 1 from erp.payment_applications x where x.invoice_id = i.id and x.unapplied_on is null) order by i.due_date, i.invoice_no loop
    perform erp.case_payment(e, 'collection', r.partner_id, r.due_date, r.id);
  end loop;
  -- la empresa nueva paga su primera factura, con los suplidos, el 14 de febrero; y la última, en marzo
  if m in (2, 3) then
    select id into f from erp.invoices where company_id = e and partner_id = c_set and invoice_type = 'sale' order by invoice_date desc limit 1;
    perform erp.case_payment(e, 'collection', c_set, v_from + 13, f);
  end if;
  v_mk := erp.retail_case_mark(e, 9, v_mk);

  -- 15. El 20 del mes siguiente al trimestre: modelos 420, 111 y 115
  if m in (1, 4, 7, 10) then
    v_due := erp.case_balance(e, '4750', v_from + 19);
    if v_due > 0 then
      perform erp.case_entry(e, v_from + 19, 'Pago del modelo 420 · ' || case m when 1 then '4T de 2025' else (m / 3) || 'T' end, jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
    end if;
    for r in select g.account_no, erp.case_balance(e, g.account_no, v_from + 19) as due from erp.gl_accounts g
             where m > 1 and g.company_id = e and g.account_type = 'posting' and g.account_no like '4751%' order by g.account_no loop
      if r.due > 0 then
        perform erp.case_entry(e, v_from + 19, 'Pago del modelo ' || case when r.account_no = '47510001' then '111' else '115' end || ' · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array(r.account_no, r.due, 0), jsonb_build_array('57200001', 0, r.due)));
      end if;
    end loop;
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;

  -- 4. Los suplidos de la empresa nueva: la notaría y el registro, a nombre del cliente
  if m = 1 then
    perform erp.post_outlay(jsonb_build_object('company_id', e, 'partner_id', c_set, 'date', '2026-01-20', 'amount', 380, 'description', 'Notaría: escritura de constitución', 'document_no', 'NOT-114', 'client_named', true));
    perform erp.post_outlay(jsonb_build_object('company_id', e, 'partner_id', c_set, 'date', '2026-01-20', 'amount', (k->>'outlays')::numeric - 380, 'description', 'Registro Mercantil: inscripción', 'document_no', 'REG-207', 'client_named', true));
    v_mk := erp.retail_case_mark(e, 4, v_mk);
  end if;

  -- 7. La nómina (asiento resumen): el coste incluye la Seguridad Social de la empresa, el 24 % del total
  select sum(round((x->>1)::numeric * 0.24, 2)), sum((x->>1)::numeric) into v_ss, v_g from jsonb_array_elements(k->'wages') x;
  v_g := v_g - v_ss; v_irpf := round(v_g * 0.15, 2); v_ssw := round(v_g * 0.0635, 2); v_ss_prev := erp.case_balance(e, '476', v_to);
  select jsonb_agg(jsonb_build_array(q.acc, q.v, 0) order by q.acc) into v_lines from (
    select x->>0 as acc, (x->>1)::numeric - round((x->>1)::numeric * 0.24, 2) as v from jsonb_array_elements(k->'wages') x
    union all select '642' || right(x->>0, 5), round((x->>1)::numeric * 0.24, 2) from jsonb_array_elements(k->'wages') x) q;
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' (asiento resumen)', v_lines || jsonb_build_array(jsonb_build_array('4751', 0, v_irpf),
    jsonb_build_array('47600001', 0, v_ss + v_ssw), jsonb_build_array('46500001', 0, v_g - v_irpf - v_ssw)));
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_g - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_g - v_irpf - v_ssw)));
  if v_ss_prev > 0 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_ss_prev, 0), jsonb_build_array('57200001', 0, v_ss_prev)));
  end if;
  v_mk := erp.retail_case_mark(e, 7, v_mk);
  -- 8. La amortización
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('68100001', k->'depreciation', 0), jsonb_build_array('28170001', 0, k->'depreciation')));
  v_mk := erp.retail_case_mark(e, 8, v_mk);

  -- 5 y 11. La constitución: 1.000 con los suplidos en enero y el resto en febrero
  if m in (1, 2) then
    perform erp.contract_certify(jsonb_build_object('contract_id', ct, 'date', v_to, 'withholding_code', v_wh,
      'amount', case m when 1 then (k->>'setup_first')::numeric else (k->>'setup_price')::numeric - (k->>'setup_first')::numeric end) || case m when 1 then jsonb_build_object('outlay', k->'outlays') else '{}'::jsonb end);
    perform erp.contract_month_end(e, 2026, m);
    if m = 2 then perform erp.contract_close(ct, v_to); end if;
    v_mk := erp.retail_case_mark(e, case m when 1 then 5 else 11 end, v_mk);
  end if;
  -- 6. En enero, la revisión queda hecha y sin facturar
  if m = 1 then
    perform erp.wip_month_end(e, 2026, 1);
    v_mk := erp.retail_case_mark(e, 6, v_mk);
  end if;
  -- 10 y 12. En febrero se factura con descuento, y un cliente entra en concurso
  if m = 2 then
    perform erp.bill_hours(jsonb_build_object('job_id', j_rev, 'date', v_to, 'amount', k->'review', 'withholding_code', v_wh));
    v_mk := erp.retail_case_mark(e, 10, v_mk);
    for r in select i.id from erp.invoices i where i.company_id = e and i.partner_id = c_bad and i.invoice_date < '2026-02-01' order by i.invoice_date loop
      perform erp.impair_receivable(jsonb_build_object('invoice_id', r.id, 'impair_date', v_to));
    end loop;
    v_mk := erp.retail_case_mark(e, 12, v_mk);
  end if;
  -- 13 y 16. Desde marzo, el trabajo por horas se factura el último día (en «hasta el cierre», el de diciembre lo haces tú)
  if m >= 3 and (m < 12 or p_mode = 'full') then
    perform erp.bill_hours(jsonb_build_object('job_id', j_hour, 'date', v_to, 'withholding_code', v_wh,
      'amount', round((select w.standard from erp.wip_figures(e, v_to) w where w.job_id = j_hour) * (k->>'hourly_pct')::numeric / 100, 2)));
    v_mk := erp.retail_case_mark(e, case m when 12 then 16 else 13 end, v_mk);
  end if;
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- y el IGIC del 4.º trimestre
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $$;
revoke all on function erp.advisory_case_month(uuid, int, text) from public, anon, authenticated;

-- El cargador (lo llama erp.load_case): la preparación, 2025, la apertura y enero. Febrero a diciembre, con erp.case_continue.
create or replace function erp.advisory_case_mareta(e uuid, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare k jsonb := erp.advisory_case_data(); c text; v_entry uuid; v uuid; v_pyme uuid; v_self uuid; v_bad uuid; n int; v_inc text; v_wh text := k->>'withholding';
  kinds text[] := array['Panadería', 'Ferretería', 'Librería', 'Peluquería', 'Carpintería', 'Frutería', 'Floristería', 'Cafetería', 'Lavandería', 'Papelería'];
  zones text[] := array['del Norte', 'del Sur', 'del Puerto', 'del Valle', 'de la Costa', 'del Mirador'];
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  -- La nómina va como asiento resumen y la amortización como asiento del mes: modo guiado
  update erp.companies set control_mode = 'guided' where id = e;
  perform erp.create_fiscal_year(e, y) from generate_series(2025, 2026) y where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = y);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '21700001:Equipos informáticos y mobiliario', '28170001:Amortización acumulada de equipos', '10000001:Capital social', '11300001:Reservas voluntarias',
    '64000001:Sueldos y salarios · Socio', '64000002:Sueldos y salarios · Sénior', '64000003:Sueldos y salarios · Júnior', '64000004:Sueldos y salarios · Administración',
    '64200001:Seguridad Social a cargo de la empresa · Socio', '64200002:Seguridad Social a cargo de la empresa · Sénior', '64200003:Seguridad Social a cargo de la empresa · Júnior',
    '64200004:Seguridad Social a cargo de la empresa · Administración', '62100001:Alquiler del despacho', '62500001:Seguro de responsabilidad civil', '62900001:Programa de gestión',
    '62900002:Otros gastos del despacho', '68100001:Amortización del inmovilizado material', '46500001:Remuneraciones pendientes de pago', '47600001:Organismos de la Seguridad Social, acreedores'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;

  -- Los terceros (todos ficticios, con NIF inventados)
  perform erp.create_partner(e, 'creditor', 'Locales Ficticios del Centro SL', erp.syn_cif('B', 3861001));
  perform erp.create_partner(e, 'creditor', 'Programas Ficticios de Gestión SL', erp.syn_cif('B', 3861002));
  perform erp.create_partner(e, 'creditor', 'Seguros Ficticios de la Isla SL', erp.syn_cif('B', 3861003));
  perform erp.create_partner(e, 'creditor', 'Suministros Ficticios de Oficina SL', erp.syn_cif('B', 3861004));
  perform erp.create_partner(e, 'customer', kinds[(x - 1) % 10 + 1] || ' Ficticia ' || zones[(x - 1) / 10 + 1] || ' SL', erp.syn_cif('B', 3860000 + x)) from generate_series(1, 60) x;
  perform erp.create_partner(e, 'customer', 'Autónomo ' || lpad(x::text, 2, '0') || ' (ficticio)', erp.syn_nif(100 + x)) from generate_series(1, 20) x;
  perform erp.create_partner(e, 'customer', 'Particular ' || lpad(x::text, 2, '0') || ' (ficticio)', erp.syn_nif(200 + x)) from generate_series(1, 2 * (k->>'returns')::int) x;
  perform erp.create_partner(e, 'customer', 'Bodegas Ficticias del Barranco SL', erp.syn_cif('B', 3860101));
  perform erp.create_partner(e, 'customer', 'Empresa Nueva Ficticia SL', erp.syn_cif('B', 3860102));
  perform erp.create_partner(e, 'customer', 'Transportes Ficticios del Teno SL', erp.syn_cif('B', 3860103));
  update erp.business_partners set payment_days = 14 where company_id = e and partner_type = 'customer' and name not like 'Particular %';

  -- P1 · los puestos, con su coste y su tarifa, y las personas
  perform erp.save_rate_card(jsonb_build_object('company_id', e, 'code', q.c, 'name', q.n, 'name_en', q.en, 'valid_from', '2025-01-01', 'monthly_cost', q.cost, 'monthly_hours', 160, 'standard_rate', q.rate, 'sort', q.s))
  from (values ('SOCIO', 'Socio', 'Partner', 6000, 90, 10), ('SENIOR', 'Técnico sénior', 'Senior', 3520, 60, 20), ('JUNIOR', 'Técnico júnior', 'Junior', 2400, 40, 30)) q(c, n, en, cost, rate, s);
  perform erp.save_service_staff(jsonb_build_object('company_id', e, 'code', q.c, 'name', q.n, 'grade', q.g, 'start_date', '2025-01-01'))
  from (values ('S1', 'Socio 1 (ficticio)', 'SOCIO'), ('T1', 'Sénior 1 (ficticio)', 'SENIOR'), ('T2', 'Sénior 2 (ficticio)', 'SENIOR'),
               ('J1', 'Júnior 1 (ficticio)', 'JUNIOR'), ('J2', 'Júnior 2 (ficticio)', 'JUNIOR'), ('J3', 'Júnior 3 (ficticio)', 'JUNIOR')) q(c, n, g);

  -- los trabajos, cada uno con su cuenta de ingresos
  v_pyme := (erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'IGPYME', 'name', 'Igualas de pymes', 'name_en', 'Retainers · small companies', 'kind', 'retainer', 'tax_code', 'IGIC7', 'sort', 10))->>'id')::uuid;
  v_self := (erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'IGAUTO', 'name', 'Igualas de autónomos', 'name_en', 'Retainers · self-employed', 'kind', 'retainer', 'tax_code', 'IGIC7', 'sort', 20))->>'id')::uuid;
  perform erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'REVIS', 'name', 'Revisión contable por horas', 'name_en', 'Accounting review by the hour', 'kind', 'hourly', 'tax_code', 'IGIC7', 'sort', 30,
    'partner_id', (select id from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860101))));
  perform erp.save_contract(jsonb_build_object('company_id', e, 'code', 'CONST', 'name', 'Constitución de una empresa', 'name_en', 'Setting up a company', 'sort', 40, 'measure', 'hours', 'price', k->'setup_price',
    'estimated_hours', k->'setup_hours', 'start_date', '2026-01-01', 'end_date', '2026-02-28', 'tax_code', 'IGIC7', 'customer_promoter', false, 'building_work', false, 'warranty_months', 0,
    'partner_id', (select id from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860102))));
  perform erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'HORAS', 'name', 'Apoyo contable por horas', 'name_en', 'Accounting support by the hour', 'kind', 'hourly', 'tax_code', 'IGIC7', 'sort', 50,
    'partner_id', (select id from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860103))));
  perform erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'RENTA', 'name', 'Declaraciones de la renta', 'name_en', 'Income tax returns', 'kind', 'other', 'tax_code', 'IGIC7', 'sort', 60));

  -- P2 · las 80 igualas
  perform erp.save_recurring(jsonb_build_object('company_id', e, 'partner_id', b.id, 'job_id', case when b.vat_registration_no like 'B%' then v_pyme else v_self end, 'description', 'Iguala mensual',
    'amount', case when b.vat_registration_no like 'B%' then k->'fee_company' else k->'fee_self' end, 'tax_code', 'IGIC7', 'withholding_code', v_wh, 'day', 1, 'start_date', '2026-01-01'))
  from erp.business_partners b where b.company_id = e and (b.name like 'Autónomo %' or b.vat_registration_no in (select erp.syn_cif('B', 3860000 + x) from generate_series(1, 60) x));

  -- 2025: el balance de partida y las dos cuotas sin cobrar del cliente que entrará en concurso
  select id into v_bad from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860060);
  select g.account_no into v_inc from erp.service_jobs s join erp.gl_accounts g on g.id = s.income_account_id where s.id = v_pyme;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2025), '2025-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select v_entry, e, x.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x.acc), x.d, x.c
  from (values (1, '21700001', 24000::numeric, 0::numeric), (2, '28170001', 0, 4800), (3, '57200001', 60000, 0), (4, '10000001', 0, 30000), (5, '11300001', 0, 49200)) x(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  for n in 11..12 loop
    perform erp.case_invoice(e, 'sale', v_bad, make_date(2025, n, 1), null, 'Iguala mensual · ' || n || '/2025', jsonb_build_array(jsonb_build_object('account_no', v_inc, 'amount', k->'fee_company', 'tax_code', 'IGIC7')), v_wh);
  end loop;
  perform erp.post_tax_settlement(e, 'IGIC', 2025, 4);
  perform erp.close_fiscal_year(e, 2025, true);   -- genera la apertura de 2026
  perform erp.retail_case_mark(e, 1, 0);
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'template', 'advisory'));

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.advisory_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'mareta_alta', p_mode, 2)
  on conflict (company_id) do update set case_key = excluded.case_key, next_month = 2, mode = excluded.mode, updated_at = now();
end $$;
revoke all on function erp.advisory_case_mareta(uuid, text) from public, anon;
grant execute on function erp.advisory_case_mareta(uuid, text) to authenticated;


-- 0135 · v0.96.0 · la asesoría tiene su cargador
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

  -- v0.96.0 · la asesoría (Asesores Mareta Alta) tiene su propio cargador, por meses
  if p_case = 'mareta_alta' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'services' where id = e;
    perform erp.advisory_case_mareta(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
  end if;

  -- v0.95.0 · la constructora (Construcciones Jable Oscuro) tiene su propio cargador, por meses
  if p_case = 'jable_oscuro' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'services' where id = e;
    perform erp.construction_case_jable(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
  end if;

  -- v0.94.0 · la tienda online (Malpaís Cosmética) tiene su propio cargador, por meses
  if p_case = 'malpais_cosmetica' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'ecommerce' where id = e;
    perform erp.online_case_malpais(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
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

-- 0135 · v0.96.0 · la asesoría también se carga por meses
CREATE OR REPLACE FUNCTION erp.case_continue(p_company uuid, p_months integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare l erp.case_loads; i int := 0;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  select * into l from erp.case_loads where company_id = p_company;
  if not found then raise exception 'This company has no case being loaded'; end if;
  while l.next_month <= l.last_month and i < greatest(coalesce(p_months, 1), 1) loop
    if l.case_key = 'tajinaste_rojo' then perform erp.retail_case_month(p_company, l.next_month, l.mode);
    elsif l.case_key = 'cardon_azul' then perform erp.hotel_case_month(p_company, l.next_month, l.mode);   -- v0.93.0
    elsif l.case_key = 'malpais_cosmetica' then perform erp.online_case_month(p_company, l.next_month, l.mode);   -- v0.94.0
    elsif l.case_key = 'jable_oscuro' then perform erp.construction_case_month(p_company, l.next_month, l.mode);   -- v0.95.0
    elsif l.case_key = 'mareta_alta' then perform erp.advisory_case_month(p_company, l.next_month, l.mode);   -- v0.96.0
    else raise exception 'Case % does not load by months', l.case_key; end if;
    l.next_month := l.next_month + 1; i := i + 1;
  end loop;
  update erp.case_loads set next_month = l.next_month, updated_at = now() where company_id = p_company;
  return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
    'left', greatest(l.last_month - l.next_month + 1, 0), 'done', l.next_month > l.last_month,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
end $function$
;
