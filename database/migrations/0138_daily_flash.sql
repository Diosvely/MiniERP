-- =====================================================================
-- 0138 · v0.99.0 · «CADA DÍA ES FIN DE MES»: plan diario, flash y previsión de cierre (ADR 0110)
-- ---------------------------------------------------------------------
-- Diseño v0.99.0 (24-12-2026). Es GESTIÓN: no hay norma contable y ninguna función genera asientos.
--   · EL CALENDARIO (erp.work_calendars): cada día, laborable o no, y su peso. Un domingo con peso 0 no cuenta como día
--     hecho ni como día que queda. Sin calendario guardado se usa la plantilla del negocio (erp.calendar_template).
--   · EL PLAN DIARIO (erp.daily_plan): el plan del mes que ya existe, repartido por pesos. No se escribe a mano.
--       fábrica          el plan operativo del mes (erp.operating_plan_lines) o, si no hay, el presupuesto por cajas (v0.85.0)
--       los otros cinco  el presupuesto por motores (v0.97.0)
--   · EL REAL: lo que el ERP ya recoge cada día (caja diaria, estancias, partes de horas, contratos) y, nuevo, el parte
--     diario de producción (erp.production_reports) con los demás costes del día (erp.daily_costs).
--   · EL FLASH (erp.daily_flash): con datos hasta ayer, plan hasta ayer, cumplimiento, ritmo real, ritmo necesario, dos
--     previsiones de cierre y su brecha. LA CASCADA (erp.flash_cascade) la explica por causas. LA PREVISIÓN DEL MARGEN
--     (erp.flash_margin_forecast) suma lo real hasta ayer y el plan de los días que quedan.
--   · Cada motor es una función interna (erp.flash_factory, erp.flash_retail…) que devuelve sus filas. Lo demás es común.
--   · Un dato que solo se conoce a fin de mes sale con su fecha y marcado: nunca se hace pasar por un dato de ayer.
-- Pruebas: fase 122. Las fases 1 a 121 no cambian. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.work_calendars (
  company_id   uuid not null references erp.companies (id) on delete cascade,
  day          date not null,
  working      boolean not null default true,
  weight       numeric(5, 2) not null default 1 check (weight between 0 and 10),
  note         text check (length(note) <= 100),
  primary key (company_id, day),
  check (working = (weight > 0))
);
comment on table erp.work_calendars is 'Working days of a company and their weight (management: it spreads the monthly plan over the days)';

create table if not exists erp.flash_settings (
  company_id   uuid primary key references erp.companies (id) on delete cascade,
  green_min    numeric(6, 2) not null default 98,
  amber_min    numeric(6, 2) not null default 90,
  cost_green   numeric(6, 2) not null default 102,
  cost_red     numeric(6, 2) not null default 110,
  check (amber_min > 0 and amber_min < green_min and green_min <= 100),
  check (cost_green >= 100 and cost_green < cost_red and cost_red <= 1000)
);
comment on table erp.flash_settings is 'Traffic light thresholds of the daily flash, as % of the plan to date';

-- El plan operativo de un mes de fábrica: cajas y precio, horas por caja, kilos por caja, coste variable por caja y fijos
create table if not exists erp.operating_plan_lines (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  year         int  not null check (year between 2000 and 2100),
  month        int  not null check (month between 1 and 12),
  kind         text not null check (kind in ('product', 'labour', 'material', 'variable', 'fixed')),
  product_id   uuid references erp.cost_products (id) on delete cascade,   -- vacío: vale para todos
  concept      text not null,
  concept_en   text,
  unit         text not null default 'eur',
  qty          numeric(14, 6) not null check (qty >= 0),    -- product: cajas del mes; fixed: 1; lo demás: cantidad por caja
  price        numeric(14, 4) not null check (price >= 0),
  sort         int  not null default 0,
  check (kind <> 'product' or product_id is not null),
  unique nulls not distinct (company_id, year, month, kind, product_id, concept)
);
comment on table erp.operating_plan_lines is 'Operating plan of a factory month: boxes, hours and kilos per box, variable and fixed costs (management)';
create index if not exists operating_plan_lines_product_idx on erp.operating_plan_lines (product_id);

create table if not exists erp.production_reports (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  report_date  date not null,
  product_id   uuid not null references erp.cost_products (id) on delete cascade,
  boxes        numeric(14, 3) not null check (boxes >= 0),
  hours        numeric(10, 2) not null default 0 check (hours >= 0),
  hour_cost    numeric(10, 4) not null default 0 check (hour_cost >= 0),
  sale_price   numeric(14, 4) check (sale_price >= 0),          -- vacío: el del plan
  materials    jsonb not null default '[]' check (jsonb_typeof(materials) = 'array'),   -- [{concept, kg, price}]
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now(),
  unique (company_id, report_date, product_id)
);
comment on table erp.production_reports is 'Daily factory report: boxes, hours and kilos (management, no entries)';
create index if not exists production_reports_product_idx on erp.production_reports (product_id);
create index if not exists production_reports_user_idx on erp.production_reports (created_by);

-- Los demás costes del día: energía, publicidad… Con fecha posterior al dato, es un gasto comprometido
create table if not exists erp.daily_costs (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  cost_date    date not null,
  concept      text not null check (length(btrim(concept)) between 1 and 60),
  amount       numeric(15, 2) not null check (amount >= 0),
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now(),
  unique (company_id, cost_date, concept)
);
comment on table erp.daily_costs is 'Other costs of the day in the factory report; a later date means committed (management, no entries)';
create index if not exists daily_costs_user_idx on erp.daily_costs (created_by);

-- Un modelo de presupuesto puede ser solo la base del plan diario (el plan de 2026 de los casos): no sale en «Presupuesto»,
-- porque no tiene balance de partida. daily: lo que el plan diario necesita y el presupuesto no lleva (tiques, horas por puesto…)
alter table erp.budget_models add column if not exists purpose text not null default 'budget';
alter table erp.budget_models add column if not exists daily jsonb not null default '{}';
alter table erp.budget_models drop constraint if exists budget_models_purpose_check;
alter table erp.budget_models add constraint budget_models_purpose_check check (purpose in ('budget', 'daily'));

do $$ declare t text; begin
  foreach t in array array['work_calendars', 'flash_settings', 'operating_plan_lines', 'production_reports', 'daily_costs'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) Las fórmulas (funciones puras; Vitest comprueba lo mismo en src/daily.js)
-- ---------------------------------------------------------------------
-- Ritmo y previsiones. Los días son días con su peso: sin pesos, días laborables
create or replace function erp.flash_pace(p_plan numeric, p_done numeric, p_elapsed numeric, p_left numeric)
returns jsonb language sql immutable set search_path = erp, public as $$
  select jsonb_build_object(
    'to_date', round(p_plan * p_elapsed / nullif(p_elapsed + p_left, 0), 2),
    'compliance', round(100 * p_done / nullif(p_plan * p_elapsed / nullif(p_elapsed + p_left, 0), 0), 2),
    'pace', round(p_done / nullif(p_elapsed, 0), 2),
    'needed', case when p_left > 0 then round(greatest(p_plan - p_done, 0) / p_left, 2) end,
    'at_pace', round(p_done + p_done / nullif(p_elapsed, 0) * p_left, 2),
    'at_plan', round(p_done + p_plan * p_left / nullif(p_elapsed + p_left, 0), 2),
    'gap', round(p_done + p_done / nullif(p_elapsed, 0) * p_left - p_plan, 2),
    'gap_at_plan', round(p_done + p_plan * p_left / nullif(p_elapsed + p_left, 0) - p_plan, 2));
$$;

-- El semáforo: p_ratio es real ÷ plan, en %. Si más es mejor (up) o si es un coste (down)
create or replace function erp.flash_light(p_direction text, p_ratio numeric, p_green numeric default 98, p_amber numeric default 90, p_cost_green numeric default 102, p_cost_red numeric default 110)
returns text language sql immutable set search_path = erp, public as $$
  select case when p_ratio is null then 'none'
              when p_direction = 'down' then case when p_ratio > p_cost_red then 'red' when p_ratio > p_cost_green then 'amber' else 'green' end
              else case when p_ratio < p_amber then 'red' when p_ratio < p_green then 'amber' else 'green' end end;
$$;

-- La cascada de un coste: volumen, cantidad (a precio del plan) y precio (con la cantidad real)
create or replace function erp.flash_variance(p_plan_units numeric, p_units numeric, p_norm numeric, p_price numeric, p_qty numeric, p_paid numeric)
returns table (volume numeric, quantity numeric, price numeric) language sql immutable set search_path = erp, public as $$
  select round((p_units - p_plan_units) * p_norm * p_price, 2), round((p_qty - p_units * p_norm) * p_price, 2), round((p_paid - p_price) * p_qty, 2);
$$;
revoke all on function erp.flash_pace(numeric, numeric, numeric, numeric), erp.flash_light(text, numeric, numeric, numeric, numeric, numeric),
  erp.flash_variance(numeric, numeric, numeric, numeric, numeric, numeric) from public, anon;
grant execute on function erp.flash_pace(numeric, numeric, numeric, numeric), erp.flash_light(text, numeric, numeric, numeric, numeric, numeric),
  erp.flash_variance(numeric, numeric, numeric, numeric, numeric, numeric) to authenticated;

-- Una causa de la cascada. p_calc: [a, b, c…] se lee (a − b) × c × …  (interna)
create or replace function erp.flash_cause(p_cause text, p_amount numeric, p_calc numeric[] default null, p_label text default null)
returns jsonb language sql immutable set search_path = erp, public as $$
  select jsonb_strip_nulls(jsonb_build_object('cause', p_cause, 'amount', round(p_amount, 2), 'calc', to_jsonb(p_calc), 'label', p_label));
$$;
revoke all on function erp.flash_cause(text, numeric, numeric[], text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) El calendario
-- ---------------------------------------------------------------------
-- Las fiestas de Canarias comunes a todas las islas: 2026, Decreto 61/2025 (BOC 88, de 5-05-2025); 2027, Decreto 115/2026
-- (BOC 133, de 3-07-2026). Faltan las insulares y las locales: se marcan a mano. Otros años: solo las de fecha fija.
create or replace function erp.calendar_holidays(p_year int)
returns table (day date, name text) language sql immutable set search_path = erp, public as $$
  select make_date(p_year, h.m, h.d), h.name
  from (values
    (null, 1, 1, 'Año Nuevo'), (null, 1, 6, 'Epifanía del Señor'), (null, 5, 1, 'Fiesta del Trabajo'), (null, 10, 12, 'Fiesta Nacional de España'),
    (null, 12, 8, 'Inmaculada Concepción'), (null, 12, 25, 'Natividad del Señor'),
    (2026, 4, 2, 'Jueves Santo'), (2026, 4, 3, 'Viernes Santo'), (2026, 5, 30, 'Día de Canarias'), (2026, 8, 15, 'Asunción de la Virgen'), (2026, 11, 2, 'Todos los Santos (traslado)'),
    (2027, 3, 25, 'Jueves Santo'), (2027, 3, 26, 'Viernes Santo'), (2027, 8, 16, 'Asunción de la Virgen (traslado)'), (2027, 11, 1, 'Todos los Santos'), (2027, 12, 6, 'Día de la Constitución')
  ) h(y, m, d, name) where h.y is null or h.y = p_year;
$$;

-- La plantilla de un negocio. Fábrica, servicios y obra: de lunes a viernes sin fiestas. Comercio: todos los días menos el 1
-- de enero y el 25 de diciembre, y el sábado vale 1,3. Tienda online y hotel: todos los días.
create or replace function erp.calendar_template(p_template text, p_year int)
returns table (day date, working boolean, weight numeric, note text) language sql immutable set search_path = erp, public as $$
  select q.d, q.w > 0, q.w, case when q.w = 0 or p_template = 'retail' then q.name end
  from (select g::date as d, h.name,
          case when p_template in ('online', 'hotel') then 1.0
               when p_template = 'retail' then case when to_char(g, 'MM-DD') in ('01-01', '12-25') then 0.0 when extract(isodow from g) = 6 then 1.3 else 1.0 end
               when extract(isodow from g) > 5 or h.day is not null then 0.0 else 1.0 end as w
        from generate_series(make_date(p_year, 1, 1)::timestamp, make_date(p_year, 12, 31)::timestamp, interval '1 day') g
        left join erp.calendar_holidays(p_year) h on h.day = g::date) q;
$$;
revoke all on function erp.calendar_holidays(int), erp.calendar_template(text, int) from public, anon;
grant execute on function erp.calendar_holidays(int), erp.calendar_template(text, int) to authenticated;

-- El motor de una empresa en un año: el de su presupuesto; si no, el de su ficha del sector; si no, fábrica (interna)
create or replace function erp.flash_engine_of(p_company uuid, p_year int)
returns text language sql stable security definer set search_path = erp, public as $$
  select coalesce((select b.engine from erp.budget_models b where b.company_id = p_company and b.year = p_year),
                  (select case f.template when 'advisory' then 'services' else f.template end from erp.business_facts f where f.company_id = p_company order by f.year desc, f.month desc limit 1), 'factory');
$$;
revoke all on function erp.flash_engine_of(uuid, int) from public, anon, authenticated;

-- Los días de un periodo: lo guardado o, si falta, la plantilla (interna)
create or replace function erp.calendar_days(p_company uuid, p_from date, p_to date)
returns table (day date, working boolean, weight numeric, note text, saved boolean) language sql stable security definer set search_path = erp, public set jit = off as $$
  select t.day, coalesce(w.working, t.working), coalesce(w.weight, t.weight), case when w.day is null then t.note else w.note end, w.day is not null
  from generate_series(extract(year from p_from)::int, extract(year from p_to)::int) y
  cross join lateral erp.calendar_template(erp.flash_engine_of(p_company, y), y) t
  left join erp.work_calendars w on w.company_id = p_company and w.day = t.day
  where t.day between p_from and p_to;
$$;
revoke all on function erp.calendar_days(uuid, date, date) from public, anon, authenticated;

-- Poner el calendario de un año con una plantilla (por defecto, la de su negocio). Sustituye lo que hubiera ese año
create or replace function erp.calendar_default(p_company uuid, p_year int, p_template text default null)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_template text := coalesce(nullif(btrim(p_template), ''), erp.flash_engine_of(p_company, p_year)); n int;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_year is null or p_year not between 2000 and 2100 then raise exception 'Choose the year'; end if;
  if v_template not in ('factory', 'retail', 'online', 'hotel', 'services', 'construction') then raise exception 'Unknown calendar template: %', v_template; end if;
  delete from erp.work_calendars where company_id = p_company and day between make_date(p_year, 1, 1) and make_date(p_year, 12, 31);
  insert into erp.work_calendars (company_id, day, working, weight, note) select p_company, t.day, t.working, t.weight, t.note from erp.calendar_template(v_template, p_year) t;
  select count(*) into n from erp.work_calendars where company_id = p_company and working and day between make_date(p_year, 1, 1) and make_date(p_year, 12, 31);
  return jsonb_build_object('year', p_year, 'template', v_template, 'working_days', n);
end $$;

-- Cambiar un día: {company_id, date, weight, note}. Peso 0: no se trabaja
create or replace function erp.save_calendar_day(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(p->>'date', '')::date; v_weight numeric := nullif(btrim(p->>'weight'), '')::numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'Choose the day'; end if;
  if v_weight is null or v_weight < 0 or v_weight > 10 then raise exception 'The weight of a day goes from 0 to 10'; end if;
  insert into erp.work_calendars (company_id, day, working, weight, note) values (v_company, v_date, round(v_weight, 2) > 0, round(v_weight, 2), left(nullif(btrim(p->>'note'), ''), 100))
  on conflict (company_id, day) do update set working = excluded.working, weight = excluded.weight, note = excluded.note;
  return jsonb_build_object('date', v_date, 'weight', round(v_weight, 2));
end $$;

create or replace function erp.save_flash_settings(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; s erp.flash_settings;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  s.green_min := (p->>'green_min')::numeric; s.amber_min := (p->>'amber_min')::numeric; s.cost_green := (p->>'cost_green')::numeric; s.cost_red := (p->>'cost_red')::numeric;
  if s.green_min is null or s.amber_min is null or s.cost_green is null or s.cost_red is null or s.amber_min <= 0 or s.amber_min >= s.green_min or s.green_min > 100
     or s.cost_green < 100 or s.cost_green >= s.cost_red or s.cost_red > 1000 then
    raise exception 'The thresholds are not in order: amber below green, and green below red for costs'; end if;
  insert into erp.flash_settings (company_id, green_min, amber_min, cost_green, cost_red) values (v_company, s.green_min, s.amber_min, s.cost_green, s.cost_red)
  on conflict (company_id) do update set green_min = excluded.green_min, amber_min = excluded.amber_min, cost_green = excluded.cost_green, cost_red = excluded.cost_red;
  return jsonb_build_object('green_min', s.green_min, 'amber_min', s.amber_min, 'cost_green', s.cost_green, 'cost_red', s.cost_red);
end $$;

-- Los umbrales de una empresa (interna)
create or replace function erp.flash_settings_of(p_company uuid)
returns jsonb language sql stable security definer set search_path = erp, public as $$
  select coalesce((select to_jsonb(s) - 'company_id' from erp.flash_settings s where s.company_id = p_company),
                  '{"green_min": 98, "amber_min": 90, "cost_green": 102, "cost_red": 110}'::jsonb);
$$;
revoke all on function erp.flash_settings_of(uuid) from public, anon, authenticated;

-- El calendario de un año, para la pantalla
create or replace function erp.calendar_year(p_company uuid, p_year int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_year is null or p_year not between 2000 and 2100 then raise exception 'Choose the year'; end if;
  return (select jsonb_build_object('year', p_year, 'template', erp.flash_engine_of(p_company, p_year), 'settings', erp.flash_settings_of(p_company),
      'saved', bool_or(d.saved), 'days', jsonb_agg(jsonb_build_object('day', d.day, 'weight', d.weight, 'note', d.note) order by d.day))
    from erp.calendar_days(p_company, make_date(p_year, 1, 1), make_date(p_year, 12, 31)) d);
end $$;
revoke all on function erp.calendar_default(uuid, int, text), erp.save_calendar_day(jsonb), erp.save_flash_settings(jsonb), erp.calendar_year(uuid, int) from public, anon;
grant execute on function erp.calendar_default(uuid, int, text), erp.save_calendar_day(jsonb), erp.save_flash_settings(jsonb), erp.calendar_year(uuid, int) to authenticated;

-- ---------------------------------------------------------------------
-- 4) El plan del mes
-- ---------------------------------------------------------------------
-- FÁBRICA. El plan operativo del mes o, si no hay, el presupuesto por cajas de la v0.85.0 con la ficha estándar del año (interna)
create or replace function erp.flash_factory_plan(p_company uuid, p_year int, p_month int)
returns table (kind text, product_id uuid, concept text, concept_en text, unit text, qty numeric, price numeric, sort int)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
begin
  if exists (select 1 from erp.operating_plan_lines o where o.company_id = p_company and o.year = p_year and o.month = p_month) then
    return query select o.kind, o.product_id, o.concept, o.concept_en, o.unit, o.qty, o.price, o.sort from erp.operating_plan_lines o
      where o.company_id = p_company and o.year = p_year and o.month = p_month;
    return;
  end if;
  return query
  select 'product', s.product_id, p.name, p.name_en, 'box', s.boxes, s.price, p.sort
  from erp.budgets b join erp.budget_sales s on s.budget_id = b.id join erp.cost_products p on p.id = s.product_id
  where b.company_id = p_company and b.year = p_year and s.month = p_month and s.boxes > 0
  union all
  select 'material', c.product_id, c.concept, null, min(c.unit), sum(c.norm), round(sum(c.norm * c.std_price) / nullif(sum(c.norm), 0), 4), 100 + min(c.sort)
  from erp.cost_standards c where c.company_id = p_company and c.year = p_year and c.kind = 'material' and c.norm > 0
    and exists (select 1 from erp.budgets b where b.company_id = p_company and b.year = p_year) group by c.product_id, c.concept
  union all
  select 'variable', c.product_id, 'Costes variables de fábrica', 'Variable factory costs', 'eur', 1, round(sum(c.norm * r.variable_rate), 4), 200
  from erp.cost_standards c join erp.cost_standard_rates r on r.company_id = c.company_id and r.year = c.year and r.center_id = c.center_id
  where c.company_id = p_company and c.year = p_year and c.kind = 'conversion' and exists (select 1 from erp.budgets b where b.company_id = p_company and b.year = p_year) group by c.product_id
  union all
  select 'fixed', null, coalesce((select a.name from erp.gl_accounts a where a.company_id = p_company and a.account_no = f.account limit 1), f.account), null, 'eur', 1, sum(f.amount), 300
  from erp.budgets b join erp.budget_fixed f on f.budget_id = b.id where b.company_id = p_company and b.year = p_year and f.month = p_month and f.amount > 0 group by f.account;
end $$;
revoke all on function erp.flash_factory_plan(uuid, int, int) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 5) Los motores: una fila por métrica (metric) y por concepto de la previsión del margen (margin). Internas
-- ---------------------------------------------------------------------
-- p_date: hoy; d: el último día con datos (ayer); f: el día 1 del mes; s: la parte del mes que ya ha pasado, por pesos.
--   mode: flow (se acumula con los días) · month (lo gastado y comprometido frente al plan del mes) · level (un nivel: un
--         precio, un porcentaje o un acumulado, frente a su plan)
--   basis (en el margen): real (dato diario) · plan (aún no hay dato: el del plan)

-- FÁBRICA: los partes diarios y los demás costes del día
create or replace function erp.flash_factory(p_company uuid, p_date date, d date, f date, s numeric)
returns table (kind text, metric text, item text, label text, label_en text, sort int, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare r record; v record; v_last date; v_end date := (f + interval '1 month')::date - 1; v_plan numeric; v_h numeric; v_paid numeric; v_std numeric; v_std_eur numeric; v_vol numeric; v_calc boolean;
  v_boxes numeric; v_boxes_td numeric; v_real numeric; v_com numeric; v_y int := extract(year from f); v_m int := extract(month from f);
begin
  select max(report_date) into v_last from erp.production_reports where company_id = p_company and report_date between f and d;
  -- las cajas de cada producto. Las ventas son las cajas hechas, al precio del parte o al del plan
  for r in select x.*, q.boxes, q.sales from erp.flash_factory_plan(p_company, v_y, v_m) x
           left join lateral (select sum(z.boxes) as boxes, sum(z.boxes * coalesce(z.sale_price, x.price)) as sales from erp.production_reports z
             where z.company_id = p_company and z.product_id = x.product_id and z.report_date between f and d) q on true
           where x.kind = 'product' order by x.sort, x.concept loop
    v_real := case when v_last is not null then coalesce(r.boxes, 0) end;
    return query select 'metric', 'boxes', r.product_id::text, r.concept, r.concept_en, 100 + r.sort, 'up', 'flow', 'box', r.qty, v_real, null::numeric, v_last, null::text,
      case when v_real is not null then jsonb_build_array(erp.flash_cause('volume', (v_real - r.qty * s) * r.price, array[v_real, round(r.qty * s, 2), r.price]),
        erp.flash_cause('sale_price', coalesce(r.sales, 0) - v_real * r.price)) end;
    return query select 'margin', 'sales', r.product_id::text, r.concept, r.concept_en, 100 + r.sort, 'up', null::text, 'eur', round(r.qty * r.price, 2), case when v_real is not null then round(coalesce(r.sales, 0), 2) end,
      round(case when v_real is null then r.qty * r.price else coalesce(r.sales, 0) + r.qty * r.price * (1 - s) end, 2), v_last, case when v_real is null then 'plan' else 'real' end, null::jsonb;
  end loop;

  -- la mano de obra: volumen, productividad (a tarifa del plan) y tarifa (con las horas reales)
  with p as (select * from erp.flash_factory_plan(p_company, v_y, v_m)),
  x as (select b.product_id, b.qty as boxes, l.qty as norm, l.price as rate, coalesce((select sum(z.boxes) from erp.production_reports z where z.company_id = p_company and z.product_id = b.product_id and z.report_date between f and d), 0) as done
        from p b join p l on l.kind = 'labour' and (l.product_id is null or l.product_id = b.product_id) where b.kind = 'product')
  select sum(x.boxes * x.norm) as hours, sum(x.boxes * x.norm * x.rate) as eur, sum(x.done * x.norm) as std, sum(x.done * x.norm * x.rate) as std_eur, sum((x.done - x.boxes * s) * x.norm * x.rate) as vol,
         min(x.norm) = max(x.norm) and min(x.rate) = max(x.rate) as same, sum(x.done) as done, sum(x.boxes) * s as td, min(x.norm) as norm, min(x.rate) as rate into r from x;
  if r.hours > 0 then
    select sum(z.hours), sum(z.hours * z.hour_cost) into v_h, v_paid from erp.production_reports z where z.company_id = p_company and z.report_date between f and d;
    v_plan := r.eur / r.hours;   -- la tarifa media del plan
    return query select 'metric', 'hours', 'all', 'Horas de fábrica', 'Factory hours', 200, 'down', 'flow', 'h', round(r.hours, 2), v_h, null::numeric, v_last, null::text,
      case when v_h is not null then jsonb_build_array(erp.flash_cause('volume', r.vol, case when r.same then array[r.done, round(r.td, 2), r.norm, r.rate] end),
        erp.flash_cause('productivity', v_h * v_plan - r.std_eur, case when r.same then array[v_h, round(r.std, 2), r.rate] end),
        erp.flash_cause('rate', v_paid - v_h * v_plan, array[round(v_paid / nullif(v_h, 0), 4), round(v_plan, 4), v_h])) end;
    return query select 'margin', 'labour', 'all', 'Mano de obra', 'Labour', 200, 'down', null::text, 'eur', round(r.eur, 2), round(v_paid, 2), round(case when v_h is null then r.eur else v_paid + r.eur * (1 - s) end, 2),
      v_last, case when v_h is null then 'plan' else 'real' end, null::jsonb;
  end if;

  -- los materiales, uno a uno: volumen, cantidad (a precio del plan) y precio (con los kilos reales)
  for r in with p as (select * from erp.flash_factory_plan(p_company, v_y, v_m))
           select m.concept, max(m.concept_en) as concept_en, max(m.unit) as unit, min(m.sort) as sort, sum(b.qty * m.qty) as kg, sum(b.qty * m.qty * m.price) as eur, sum(o.done * m.qty) as std, sum(o.done * m.qty * m.price) as std_eur,
                  sum((o.done - b.qty * s) * m.qty * m.price) as vol, count(*) = 1 as same, sum(o.done) as done, sum(b.qty) * s as td, min(m.qty) as norm, min(m.price) as price
           from p m join p b on b.kind = 'product' and (m.product_id is null or m.product_id = b.product_id)
           cross join lateral (select coalesce(sum(z.boxes), 0) as done from erp.production_reports z where z.company_id = p_company and z.product_id = b.product_id and z.report_date between f and d) o
           where m.kind = 'material' group by m.concept order by min(m.sort), m.concept loop
    select sum((y->>'kg')::numeric), sum((y->>'kg')::numeric * (y->>'price')::numeric) into v_h, v_paid
    from erp.production_reports z, jsonb_array_elements(z.materials) y where z.company_id = p_company and z.report_date between f and d and y->>'concept' = r.concept;
    v_plan := r.eur / nullif(r.kg, 0);
    if v_last is not null then v_h := coalesce(v_h, 0); v_paid := coalesce(v_paid, 0); end if;
    return query select 'metric', 'material', r.concept, r.concept, r.concept_en, 300 + r.sort, 'down', 'flow', r.unit, round(r.kg, 2), v_h, null::numeric, v_last, null::text,
      case when v_h is not null then jsonb_build_array(erp.flash_cause('volume', r.vol, case when r.same then array[r.done, round(r.td, 2), r.norm, r.price] end),
        erp.flash_cause('quantity', v_h * v_plan - r.std_eur, case when r.same then array[v_h, round(r.std, 2), r.price] end),
        erp.flash_cause('price', v_paid - v_h * v_plan, case when v_h > 0 then array[round(v_paid / v_h, 4), round(v_plan, 4), v_h] end)) end;
    return query select 'margin', 'materials', r.concept, r.concept, r.concept_en, 300 + r.sort, 'down', null::text, 'eur', round(r.eur, 2), round(v_paid, 2), round(case when v_h is null then r.eur else v_paid + r.eur * (1 - s) end, 2),
      v_last, case when v_h is null then 'plan' else 'real' end, null::jsonb;
  end loop;

  -- los demás costes variables: volumen y gasto
  for r in with p as (select * from erp.flash_factory_plan(p_company, v_y, v_m))
           select m.concept, max(m.concept_en) as concept_en, min(m.sort) as sort, sum(b.qty * m.qty * m.price) as eur, sum(o.done * m.qty * m.price) as std, sum((o.done - b.qty * s) * m.qty * m.price) as vol,
                  min(m.qty * m.price) = max(m.qty * m.price) as same, sum(o.done) as done, sum(b.qty) * s as td, min(m.qty * m.price) as price
           from p m join p b on b.kind = 'product' and (m.product_id is null or m.product_id = b.product_id)
           cross join lateral (select coalesce(sum(z.boxes), 0) as done from erp.production_reports z where z.company_id = p_company and z.product_id = b.product_id and z.report_date between f and d) o
           where m.kind = 'variable' group by m.concept order by min(m.sort), m.concept loop
    select sum(c.amount) into v_real from erp.daily_costs c where c.company_id = p_company and c.concept = r.concept and c.cost_date between f and d;
    return query select 'metric', 'variable', r.concept, r.concept, r.concept_en, 400 + r.sort, 'down', 'flow', 'eur', round(r.eur, 2), v_real, null::numeric, v_last, null::text,
      case when v_real is not null then jsonb_build_array(erp.flash_cause('volume', r.vol, case when r.same then array[r.done, round(r.td, 2), r.price] end), erp.flash_cause('spending', v_real - r.std, array[v_real, round(r.std, 2)])) end;
    return query select 'margin', 'variable', r.concept, r.concept, r.concept_en, 400 + r.sort, 'down', null::text, 'eur', round(r.eur, 2), v_real, round(case when v_real is null then r.eur else v_real + r.eur * (1 - s) end, 2),
      v_last, case when v_real is null then 'plan' else 'real' end, null::jsonb;
  end loop;

  -- los fijos: lo gastado y lo ya comprometido, frente al plan de todo el mes. Si no llega al plan, se supone que se gastará
  for r in select x.* from erp.flash_factory_plan(p_company, v_y, v_m) x where x.kind = 'fixed' order by x.sort, x.concept loop
    v_plan := round(r.qty * r.price, 2);
    select sum(c.amount) filter (where c.cost_date <= d), sum(c.amount) filter (where c.cost_date > d) into v_real, v_com
    from erp.daily_costs c where c.company_id = p_company and c.concept = r.concept and c.cost_date between f and v_end;
    return query select 'metric', 'fixed', r.concept, r.concept, r.concept_en, 500 + r.sort, 'down', 'month', 'eur', v_plan, case when v_real is not null or v_com is not null then coalesce(v_real, 0) + coalesce(v_com, 0) end,
      null::numeric, case when v_real is not null or v_com is not null then d end, null::text,
      case when v_real is not null or v_com is not null then jsonb_build_array(erp.flash_cause('spent', coalesce(v_real, 0)), erp.flash_cause('committed', coalesce(v_com, 0)), erp.flash_cause('month_plan', -v_plan)) end;
    return query select 'margin', 'fixed', r.concept, r.concept, r.concept_en, 500 + r.sort, 'down', null::text, 'eur', v_plan, v_real, greatest(v_plan, coalesce(v_real, 0) + coalesce(v_com, 0)),
      d, case when v_real is null and v_com is null then 'plan' else 'real' end, null::jsonb;
  end loop;
end $$;
revoke all on function erp.flash_factory(uuid, date, date, date, numeric) from public, anon, authenticated;

-- Las líneas del presupuesto por motores en un mes (interna)
create or replace function erp.flash_model_lines(p_company uuid, p_year int, p_month int)
returns table (section text, concept text, label text, label_en text, sort int, amount numeric) language sql stable security definer set search_path = erp, public set jit = off as $$
  select l.section, l.concept, l.label, max(l.label_en), min(l.sort), sum(l.amount)
  from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
  where b.company_id = p_company and b.year = p_year and l.month = p_month and l.section in ('income', 'variable', 'fixed') group by 1, 2, 3;
$$;
revoke all on function erp.flash_model_lines(uuid, int, int) from public, anon, authenticated;

-- COMERCIO: la caja diaria y las mermas anotadas
create or replace function erp.flash_retail(p_company uuid, p_date date, d date, f date, s numeric)
returns table (kind text, metric text, item text, label text, label_en text, sort int, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare r record; b erp.budget_models; v_y int := extract(year from f); v_m int := extract(month from f); v_last date; v_tix numeric; v_tix_plan numeric; v_ratio numeric; v_fee numeric; v_det jsonb;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y;
  select max(sale_date), sum(tickets), sum(card_fee) into v_last, v_tix, v_fee from erp.daily_sales where company_id = p_company and sale_date between f and d;
  v_tix_plan := (b.daily->'tickets'->>(v_m - 1))::numeric;
  if v_tix_plan > 0 then
    v_ratio := v_tix / nullif(v_tix_plan * s, 0);
    return query select 'metric', 'tickets', 'all', 'Tiques', 'Receipts', 300, 'up', 'flow', 'ticket', v_tix_plan, v_tix, null::numeric, v_last, null::text, null::jsonb;
  end if;
  for r in select x.label, x.label_en, min(x.sort) as sort, g.id, g.code, sum(x.amount) filter (where x.concept = 'sales') as sales, coalesce(sum(x.amount) filter (where x.concept = 'cost_of_sales'), 0) as cost,
                  coalesce(sum(x.amount) filter (where x.concept = 'shrinkage'), 0) as shrink, q.done, w.lost
           from erp.flash_model_lines(p_company, v_y, v_m) x join erp.goods_families g on g.company_id = p_company and g.name = x.label
           left join lateral (select sum(l.base) as done from erp.daily_sales_lines l join erp.daily_sales z on z.id = l.daily_sales_id where l.family_id = g.id and z.sale_date between f and d) q on true
           left join lateral (select coalesce(sum(k.amount), 0) as lost from erp.goods_shrinkage k where k.family_id = g.id and k.shrink_date between f and d) w on true
           where x.concept in ('sales', 'cost_of_sales', 'shrinkage') group by x.label, x.label_en, g.id, g.code, q.done, w.lost having sum(x.amount) filter (where x.concept = 'sales') > 0 order by 3 loop
    r.done := case when v_last is not null then coalesce(r.done, 0) end;
    return query select 'metric', 'sales', r.code, r.label, r.label_en, 100 + r.sort, 'up', 'flow', 'eur', r.sales, r.done, null::numeric, v_last, null::text,
      case when r.done is null then null when v_ratio is null then jsonb_build_array(erp.flash_cause('volume', r.done - r.sales * s, array[r.done, round(r.sales * s, 2)]))
        else jsonb_build_array(erp.flash_cause('tickets', r.sales * s * (v_ratio - 1)), erp.flash_cause('ticket_value', r.done - r.sales * s * v_ratio)) end;
    if r.shrink > 0 then
      select jsonb_agg(erp.flash_cause('reason', q.v, null, q.reason) order by q.v desc) into v_det from (select k.reason, sum(k.amount) as v from erp.goods_shrinkage k where k.family_id = r.id and k.shrink_date between f and d group by k.reason) q;
      return query select 'metric', 'shrinkage', r.code, r.label, r.label_en, 200 + r.sort, 'down', 'flow', 'eur', r.shrink, case when v_last is not null then r.lost end, null::numeric, v_last, null::text,
        case when v_last is not null then jsonb_build_array(erp.flash_cause('volume', (r.done - r.sales * s) * r.shrink / r.sales), erp.flash_cause('spending', r.lost - r.done * r.shrink / r.sales)) || coalesce(v_det, '[]') end;
      return query select 'margin', 'shrinkage', r.code, r.label, r.label_en, 300 + r.sort, 'down', null::text, 'eur', r.shrink, case when v_last is not null then r.lost end, round(case when v_last is null then r.shrink else r.lost + r.shrink * (1 - s) end, 2), v_last,
        case when v_last is null then 'plan' else 'real' end, null::jsonb;
    end if;
    return query select 'margin', 'sales', r.code, r.label, r.label_en, 100 + r.sort, 'up', null::text, 'eur', r.sales, r.done, round(case when r.done is null then r.sales else r.done + r.sales * (1 - s) end, 2), v_last, case when r.done is null then 'plan' else 'real' end, null::jsonb;
    -- el coste de lo vendido, al margen del plan: el real solo se sabe con el recuento
    return query select 'margin', 'cost_of_sales', r.code, r.label, r.label_en, 200 + r.sort, 'down', null::text, 'eur', r.cost, round(r.done * r.cost / r.sales, 2), round(case when r.done is null then r.cost else r.done * r.cost / r.sales + r.cost * (1 - s) end, 2), v_last,
      case when r.done is null then 'plan' else 'real' end, null::jsonb;
  end loop;
  return query select 'margin', 'card_fee', 'all', null::text, null::text, 400, 'down', null::text, 'eur', x.amount, v_fee, round(case when v_fee is null then x.amount else v_fee + x.amount * (1 - s) end, 2), v_last, case when v_fee is null then 'plan' else 'real' end, null::jsonb
    from erp.flash_model_lines(p_company, v_y, v_m) x where x.concept = 'card_fee';
end $$;
revoke all on function erp.flash_retail(uuid, date, date, date, numeric) from public, anon, authenticated;

-- TIENDA ONLINE: los pedidos del día. Lo que deja un pedido se calcula con lo que ya se sabe: lo cobrado, las comisiones y la
-- devolución esperada que hay en vigor. El envío y la publicidad llegan en la factura de fin de mes: van al coste del plan.
create or replace function erp.flash_online(p_company uuid, p_date date, d date, f date, s numeric)
returns table (kind text, metric text, item text, label text, label_en text, sort int, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare r record; b erp.budget_models; h jsonb; c jsonb; v_y int := extract(year from f); v_m int := extract(month from f); v_last date; v_n numeric; v_o numeric := 0; v_op numeric := 0; pol erp.return_policies; v_ads numeric;
  v_ship_unit numeric; x jsonb; p numeric[] := array_fill(0::numeric, array[7]); a numeric[] := array_fill(0::numeric, array[7]); q numeric[]; z numeric[]; k text[] := array['product', 'shipping_charged', 'returns', 'goods', 'channel_fees', 'shipping_cost', 'advertising'];
  i int; v_kpi jsonb; v_when date; v_plan_when numeric; v_sort int := 0; v_fee numeric; v_all numeric;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y; h := b.assumptions; v_ship_unit := erp.budget_at(h->'ship_cost', v_m);
  select max(sale_date), sum(card_fee) into v_last, v_fee from erp.daily_sales where company_id = p_company and sale_date between f and d;
  select coalesce(sum(l.amount), 0) into v_ads from erp.flash_model_lines(p_company, v_y, v_m) l where l.section = 'fixed' and l.label ~* 'publicidad';
  for c in select * from jsonb_array_elements(h->'channels') loop
    v_sort := v_sort + 1;
    select g.id, g.code, g.name, g.name_en into r from erp.goods_families g where g.company_id = p_company and g.code = c->>'code';
    -- el plan del canal, de las líneas del presupuesto
    select array[coalesce(sum(l.amount) filter (where l.concept = 'orders'), 0), coalesce(sum(l.amount) filter (where l.concept = 'shipping'), 0), coalesce(sum(l.amount) filter (where l.concept = 'returns'), 0),
                 -coalesce(sum(l.amount) filter (where l.concept = 'cost_of_sales'), 0), -coalesce(sum(l.amount) filter (where l.concept in ('gateway_fee', 'marketplace_fee')), 0), -coalesce(sum(l.amount) filter (where l.concept = 'shipping_cost'), 0), 0]
      into q from erp.flash_model_lines(p_company, v_y, v_m) l where l.label = r.name;
    v_n := round(q[1] / nullif(erp.budget_at(h->'price', v_m), 0), 0); v_op := v_op + v_n;
    select jsonb_build_object('orders', coalesce(sum(l.orders), 0), 'base', coalesce(sum(l.base), 0), 'shipping', coalesce(sum(l.shipping), 0)) into x
    from erp.daily_sales_lines l join erp.daily_sales t on t.id = l.daily_sales_id where l.family_id = r.id and t.sale_date between f and d;
    select * into pol from erp.return_policies y where y.family_id = r.id and y.valid_from <= d order by y.valid_from desc limit 1;
    z := array[(x->>'base')::numeric, (x->>'shipping')::numeric, -round((x->>'base')::numeric * coalesce(pol.return_rate, (c->>'returns')::numeric, 0) / 100, 2), 0, 0, 0, 0];
    -- la mercancía: la de lo vendido menos la que volverá y se puede vender
    z[4] := -round((x->>'orders')::numeric * erp.budget_at(h->'cost', v_m), 2) + case when pol.id is null then 0 else erp.return_goods_cost(-z[3], pol.cost_pct, pol.resale_pct) end;
    z[5] := -case when c->>'kind' = 'marketplace' then round(z[1] * erp.budget_at(c->'fee_pct', v_m) / 100, 2) else coalesce(v_fee, 0) end;
    z[6] := -round((x->>'orders')::numeric * v_ship_unit, 2);
    v_o := v_o + (x->>'orders')::numeric;
    for i in 1..7 loop p[i] := p[i] + q[i]; a[i] := a[i] + z[i]; end loop;
    return query select 'metric', 'orders', r.code, r.name, r.name_en, 200 + v_sort, 'up', 'flow', 'order', v_n, case when v_last is not null then (x->>'orders')::numeric end, null::numeric, v_last, null::text,
      case when v_last is not null then jsonb_build_array(erp.flash_cause('volume', ((x->>'orders')::numeric - v_n * s) * (q[1] + q[2]) / nullif(v_n, 0), array[(x->>'orders')::numeric, round(v_n * s, 2), round((q[1] + q[2]) / nullif(v_n, 0), 2)]),
        erp.flash_cause('sale_price', z[1] + z[2] - (x->>'orders')::numeric * (q[1] + q[2]) / nullif(v_n, 0))) end;
    return query select 'metric', 'return_rate', r.code, r.name, r.name_en, 300 + v_sort, 'down', 'level', 'pct', erp.budget_at(c->'returns', v_m), pol.return_rate, null::numeric, case when pol.id is not null then greatest(pol.valid_from, f) end, null::text, null::jsonb;
    for i in 1..6 loop
      if q[i] <> 0 or z[i] <> 0 then
        return query select 'margin', k[i], r.code, r.name, r.name_en, i * 100 + v_sort, case when i <= 3 then 'up' else 'down' end, null::text, 'eur', case when i <= 3 then q[i] else -q[i] end,
          case when v_last is not null then case when i <= 3 then z[i] else -z[i] end end, round(case when i <= 3 then 1 else -1 end * case when v_last is null then q[i] else z[i] + q[i] * (1 - s) end, 2), v_last, case when v_last is null or i = 6 then 'plan' else 'real' end, null::jsonb;
      end if;
    end loop;
  end loop;
  p[7] := -v_ads; a[7] := -round(v_ads * s, 2);
  -- la publicidad: la factura llega a fin de mes, así que hasta entonces se cuenta su parte del plan
  return query select 'margin', 'advertising', 'all', null::text, null::text, 750, 'down', null::text, 'eur', v_ads, null::numeric, v_ads, null::date, 'plan', null::jsonb where v_ads <> 0;
  select sum(y) into v_all from unnest(p) y;
  if v_op > 0 then
    return query select 'metric', 'contribution', 'all', 'Lo que deja cada pedido', 'What each order leaves', 100, 'up', 'level', 'eur_unit', round(v_all / v_op, 2), case when v_o > 0 then round((select sum(y) from unnest(a) y) / v_o, 2) end, null::numeric, v_last, null::text,
      case when v_o > 0 then (select jsonb_agg(erp.flash_cause(k[n], a[n] / v_o - p[n] / v_op) order by n) from generate_series(1, 7) n) end;
  end if;
  -- el envío de verdad, por pedido: solo se sabe con la factura del transporte, a fin de mes
  for i in 0..1 loop
    v_when := (f - make_interval(months => i))::date;
    if exists (select 1 from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id where e.company_id = p_company and e.status = 'posted' and g.account_no ~ '^624' and l.debit > 0
               and e.posting_date between v_when and (v_when + interval '1 month')::date - 1) then
      v_kpi := erp.online_kpis(p_company, extract(year from v_when)::int, extract(month from v_when)::int);
      return query select 'metric', 'ship_unit', 'all', 'Envío por pedido', 'Shipping per order', 400, 'down', 'level', 'eur_unit', round(erp.budget_at(h->'ship_cost', extract(month from v_when)::int), 2),
        (select (y->>'value')::numeric from jsonb_array_elements(v_kpi->'kpis') y where y->>'code' = 'shipping_per_order'), null::numeric, (v_when + interval '1 month')::date - 1, null::text, null::jsonb where extract(year from v_when) = v_y;
      exit;
    end if;
  end loop;
end $$;
revoke all on function erp.flash_online(uuid, date, date, date, numeric) from public, anon, authenticated;

-- HOTEL: las noches dormidas hasta ayer, con el precio de cada estancia repartido por su paquete, y la caja del bar
create or replace function erp.flash_hotel(p_company uuid, p_date date, d date, f date, s numeric)
returns table (kind text, metric text, item text, label text, label_en text, sort int, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; h jsonb; v_y int := extract(year from f); v_m int := extract(month from f); v_last date; v_nights numeric; v_rooms numeric; v_fb numeric; v_bar numeric; p_rooms numeric; p_fb numeric; p_nights numeric; p_food numeric; p_pct numeric;
  v_when date; v_pct numeric; v_seen date; i int; r record; v_has boolean; v_real numeric;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y; h := b.assumptions;
  select coalesce(sum(l.amount) filter (where l.concept = 'rooms'), 0), coalesce(sum(l.amount) filter (where l.concept = 'food_beverage'), 0), coalesce(sum(l.amount) filter (where l.concept = 'food_cost'), 0)
    into p_rooms, p_fb, p_food from erp.flash_model_lines(p_company, v_y, v_m) l;
  p_nights := round(p_rooms / nullif(erp.budget_at(h->'adr', v_m), 0), 0); p_pct := erp.budget_at(h->'fb_cost', v_m);
  select sum(x.n), round(sum(x.rev * x.share), 2), round(sum(x.rev * (1 - x.share)), 2) into v_nights, v_rooms, v_fb
  from (select t.rooms * erp.stay_nights_in(t.check_in, t.check_out, f, d) as n, t.rooms * erp.stay_nights_in(t.check_in, t.check_out, f, d) * t.price as rev,
               coalesce((select sum(y.standalone_price) filter (where q.role = 'rooms') / nullif(sum(y.standalone_price), 0) from erp.bundle_parts y left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = y.account_id
                         left join erp.departments q on q.id = ad.department_id where y.bundle_id = t.bundle_id), 1) as share
        from erp.stays t where t.company_id = p_company and t.status not in ('no_show', 'cancelled') and t.check_in <= d and t.check_out > f) x where x.n > 0;
  select max(z.sale_date), sum(l.base) into v_last, v_bar from erp.daily_sales z join erp.daily_sales_lines l on l.daily_sales_id = z.id where z.company_id = p_company and z.sale_date between f and d;
  v_has := v_nights is not null or v_last is not null;
  if v_has then v_nights := coalesce(v_nights, 0); v_rooms := coalesce(v_rooms, 0); v_fb := coalesce(v_fb, 0) + coalesce(v_bar, 0); v_last := d; end if;
  return query select 'metric', 'nights', 'all', 'Noches ocupadas', 'Occupied nights', 200, 'up', 'flow', 'night', p_nights, v_nights, null::numeric, v_last, null::text,
    case when v_has then jsonb_build_array(erp.flash_cause('volume', (v_nights - p_nights * s) * p_rooms / nullif(p_nights, 0), array[v_nights, round(p_nights * s, 2), round(p_rooms / nullif(p_nights, 0), 2)])) end;
  return query select 'metric', 'adr', 'all', 'Precio medio por noche', 'Average price per night', 300, 'up', 'level', 'eur_unit', round(p_rooms / nullif(p_nights, 0), 2), round(v_rooms / nullif(v_nights, 0), 2), null::numeric, v_last, null::text,
    case when v_nights > 0 then jsonb_build_array(erp.flash_cause('sale_price', v_rooms - v_nights * p_rooms / nullif(p_nights, 0), array[round(v_rooms / v_nights, 2), round(p_rooms / nullif(p_nights, 0), 2), v_nights])) end;
  return query select 'metric', 'food_beverage', 'all', 'Alimentos y bebidas', 'Food and drinks', 400, 'up', 'flow', 'eur', p_fb, v_fb, null::numeric, v_last, null::text,
    case when v_has then jsonb_build_array(erp.flash_cause('volume', (v_nights - p_nights * s) * p_fb / nullif(p_nights, 0)), erp.flash_cause('sale_price', v_fb - v_nights * p_fb / nullif(p_nights, 0))) end;
  -- el coste de la comida: solo se sabe con el recuento de fin de mes. El del mes, si ya está; si no, el del mes anterior
  for i in 0..1 loop
    v_when := (f - make_interval(months => i))::date;
    select g.count_date into v_seen from erp.goods_counts g where g.company_id = p_company and g.status = 'posted' and g.year = extract(year from v_when) and g.month = extract(month from v_when) limit 1;
    if v_seen is not null then
      select (y->>'value')::numeric into v_pct from jsonb_array_elements(erp.hotel_kpis(p_company, extract(year from v_when)::int, extract(month from v_when)::int)->'kpis') y where y->>'code' = 'fb_cost';
      exit;
    end if;
  end loop;
  return query select 'metric', 'food_cost', 'all', 'Coste de la comida sobre su venta', 'Food cost over its sales', 100, 'down', 'level', 'pct', p_pct, v_pct, null::numeric, v_seen, null::text,
    case when v_pct is not null and v_has then jsonb_build_array(erp.flash_cause('volume', (v_fb - p_fb * s) * p_pct / 100, array[v_fb, round(p_fb * s, 2), round(p_pct / 100, 4)]),
      erp.flash_cause('spending', v_fb * (v_pct - p_pct) / 100, array[round(v_pct / 100, 4), round(p_pct / 100, 4), v_fb])) end;
  -- la previsión del margen
  for r in select l.* from erp.flash_model_lines(p_company, v_y, v_m) l where l.section in ('income', 'variable') order by l.section, l.sort loop
    v_real := case r.concept when 'rooms' then v_rooms when 'food_beverage' then v_fb when 'food_cost' then round(v_fb * coalesce(v_pct, p_pct) / 100, 2)
                             when 'commission' then round(v_rooms * r.amount / nullif(p_rooms, 0), 2) when 'amenities' then round(v_nights * r.amount / nullif(p_nights, 0), 2) end;
    return query select 'margin', r.concept, 'all', null::text, null::text, case r.section when 'income' then 100 else 200 end + r.sort, case r.section when 'income' then 'up' else 'down' end, null::text, 'eur', r.amount, v_real,
      round(case when v_real is null then r.amount else v_real + r.amount * (1 - s) end, 2), v_last, case when v_real is null or r.concept in ('commission', 'amenities') then 'plan' else 'real' end, null::jsonb;
  end loop;
end $$;
revoke all on function erp.flash_hotel(uuid, date, date, date, numeric) from public, anon, authenticated;

-- SERVICIOS: los partes de horas, lo que se cobra de cada trabajo por horas y lo que los clientes no han pagado a su vencimiento
create or replace function erp.flash_services(p_company uuid, p_date date, d date, f date, s numeric)
returns table (kind text, metric text, item text, label text, label_en text, sort int, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare r record; b erp.budget_models; h jsonb; v_y int := extract(year from f); v_m int := extract(month from f); v_end date := (f + interval '1 month')::date - 1; v_last date; v_plan numeric; v_due numeric; v_det jsonb; v_std numeric; v_disc numeric;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y; h := b.assumptions;
  select max(t.work_date) into v_last from erp.timesheets t where t.company_id = p_company and t.work_date between f and d;
  for r in select distinct on (c.code) c.code, c.name, c.name_en, c.sort, (erp.rate_at(p_company, c.code, d)).standard_rate as rate from erp.rate_cards c where c.company_id = p_company order by c.code, c.valid_from desc loop
    v_plan := (b.daily->'grades'->r.code->>(v_m - 1))::numeric; continue when v_plan is null;
    return query select 'metric', 'grade_hours', r.code, r.name, r.name_en, 300 + r.sort, 'up', 'flow', 'h', v_plan, case when v_last is not null then q.n end, null::numeric, v_last, null::text,
      case when v_last is not null then jsonb_build_array(erp.flash_cause('volume', (q.n - v_plan * s) * r.rate, array[q.n, round(v_plan * s, 2), r.rate])) end
      from (select coalesce(sum(t.hours), 0) as n from erp.timesheets t join erp.service_staff w on w.id = t.staff_id where t.company_id = p_company and w.grade = r.code and t.billable and t.work_date between f and d) q;
  end loop;
  -- la realización: lo cobrado ÷ lo que valen sus horas a tarifa. Solo se sabe al facturar: la última factura del mes o, si no, la anterior
  for r in select j.code, j.name, j.name_en, j.sort, x.* from erp.service_jobs j
           join lateral (select k.bill_date, k.standard_amount, k.amount from erp.job_bills k where k.job_id = j.id and k.bill_date between f - interval '1 month' and v_end order by k.bill_date desc limit 1) x on true
           where j.company_id = p_company and j.kind = 'hourly' and x.standard_amount > 0 order by j.sort loop
    v_plan := coalesce((b.daily->'realization'->>r.code)::numeric, erp.budget_at(h->'realization', extract(month from r.bill_date)::int, 100));
    return query select 'metric', 'realization', r.code, r.name, r.name_en, 100 + r.sort, 'up', 'level', 'pct', v_plan, round(100 * r.amount / r.standard_amount, 2), null::numeric, r.bill_date, null::text,
      jsonb_build_array(erp.flash_cause('discount', r.amount - r.standard_amount * v_plan / 100, array[r.amount, round(r.standard_amount * v_plan / 100, 2)]));
  end loop;
  -- lo vencido y sin cobrar a ayer, sin lo que ya está deteriorado
  select coalesce(sum(q.v), 0), jsonb_agg(erp.flash_cause('customer', q.v, null, q.name) order by q.v desc) into v_due, v_det
  from (select o.partner_name as name, sum(o.pending) as v from erp.open_items(p_company, d) o where o.invoice_type = 'sale' and o.pending > 0 and o.due_date <= d
          and not exists (select 1 from erp.receivable_impairments z where z.invoice_id = o.invoice_id and z.impair_date <= d and (z.end_date is null or z.end_date > d)) group by o.partner_name) q;
  return query select 'metric', 'overdue', 'all', 'Vencido y sin cobrar', 'Overdue and not collected', 200, 'down', 'level', 'eur', 0::numeric, v_due, null::numeric, d, null::text, coalesce(v_det, '[]');

  select coalesce(sum(k.amount - k.standard_amount * coalesce((b.daily->'realization'->>j.code)::numeric, erp.budget_at(h->'realization', v_m, 100)) / 100), 0) into v_disc
  from erp.job_bills k join erp.service_jobs j on j.id = k.job_id where k.company_id = p_company and k.bill_date between f and v_end;
  select round(sum(t.hours * (erp.rate_at(p_company, w.grade, t.work_date)).standard_rate * coalesce((b.daily->'realization'->>j.code)::numeric, erp.budget_at(h->'realization', v_m, 100)) / 100), 2) into v_std
  from erp.timesheets t join erp.service_jobs j on j.id = t.job_id join erp.service_staff w on w.id = t.staff_id where t.company_id = p_company and j.kind = 'hourly' and t.billable and t.work_date between f and d;
  return query select 'margin', l.concept, coalesce(l.label, 'all'), l.label, l.label_en, 100 + l.sort, 'up', null::text, 'eur', l.amount, case when l.concept = 'hours' then v_std end,
    round(case when l.concept = 'hours' and v_std is not null then v_std + l.amount * (1 - s) else l.amount end, 2), v_last, case when l.concept = 'hours' and v_std is not null then 'real' else 'plan' end, null::jsonb
    from erp.flash_model_lines(p_company, v_y, v_m) l where l.section = 'income';
  if round(v_disc, 2) <> 0 then
    return query select 'margin', 'billing_difference', 'all', null::text, null::text, 300, 'up', null::text, 'eur', 0::numeric, round(v_disc, 2), round(v_disc, 2), v_end, 'real', null::jsonb;
  end if;
  -- el riesgo de no cobrar: lo vencido a ayer y lo que ya se ha deteriorado en el mes
  v_due := v_due + (select coalesce(sum(z.amount), 0) from erp.receivable_impairments z where z.company_id = p_company and z.impair_date between f and d and (z.end_date is null or z.end_date > d));
  if v_due > 0 then
    return query select 'margin', 'overdue_risk', 'all', null::text, null::text, 400, 'down', null::text, 'eur', 0::numeric, v_due, v_due, d, 'real', null::jsonb;
  end if;
end $$;
revoke all on function erp.flash_services(uuid, date, date, date, numeric) from public, anon, authenticated;

-- OBRA: se mide por meses. Coste incurrido hasta el último fin de mes calculado y coste previsto con lo que se sabe hoy
create or replace function erp.flash_construction(p_company uuid, p_date date, d date, f date, s numeric)
returns table (kind text, metric text, item text, label text, label_en text, sort int, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare r record; b erp.budget_models; v_y int := extract(year from f); v_m int := extract(month from f); v_rev record; v_first numeric; x erp.contract_months; y erp.contract_months; v_plan numeric; v_cost numeric; v_inc numeric; v_plan_inc numeric; v_cum numeric; v_prov numeric; v_to date; v_n int := 0;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y;
  for r in select c.* from erp.contracts c where c.company_id = p_company and c.start_date <= d and (c.closed_on is null or c.closed_on >= f) and c.measure = 'cost' order by c.start_date, c.code loop
    v_n := v_n + 1;
    select z.estimated_cost, z.revision_date into v_rev from erp.contract_revisions z where z.contract_id = r.id and z.revision_date <= p_date order by z.revision_date desc limit 1;
    select coalesce((select (q->>'cost')::numeric from jsonb_array_elements(b.daily->'contracts') q where q->>'code' = r.code),
                    (select z.estimated_cost from erp.contract_revisions z where z.contract_id = r.id and z.revision_date <= greatest(make_date(v_y, 1, 1), r.start_date) order by z.revision_date desc limit 1), v_rev.estimated_cost) into v_first;
    return query select 'metric', 'expected_cost', r.code, r.name, r.name_en, 100 + v_n, 'down', 'level', 'eur', v_first, v_rev.estimated_cost, null::numeric, greatest(v_rev.revision_date, r.start_date), null::text,
      jsonb_build_array(erp.flash_cause('revision', v_rev.estimated_cost - v_first, array[v_rev.estimated_cost, v_first]));
    -- lo gastado hasta el último mes calculado, frente al plan acumulado a esa misma fecha
    select * into x from erp.contract_months z where z.contract_id = r.id and (make_date(z.year, z.month, 1) + interval '1 month')::date - 1 <= d order by z.year desc, z.month desc limit 1;
    if x.id is not null then
      v_to := (make_date(x.year, x.month, 1) + interval '1 month')::date - 1;
      select coalesce(sum(l.amount), 0) + coalesce((select z.cost from erp.contract_months z where z.contract_id = r.id and z.year < v_y order by z.year desc, z.month desc limit 1), 0) into v_plan
      from erp.budget_model_lines l where l.model_id = b.id and l.concept = 'contract_cost' and l.label = r.name and l.month <= case when x.year = v_y then x.month else 0 end;
      return query select 'metric', 'incurred', r.code, r.name, r.name_en, 200 + v_n, 'down', 'level', 'eur', v_plan, x.cost, null::numeric, v_to, null::text, jsonb_build_array(erp.flash_cause('rhythm', x.cost - v_plan, array[x.cost, v_plan]));
    end if;
    -- la previsión del margen: con el coste previsto de hoy, el avance baja y la pérdida se anota entera
    select * into y from erp.contract_months z where z.contract_id = r.id and (z.year, z.month) < (v_y, v_m) order by z.year desc, z.month desc limit 1;
    select coalesce(sum(l.amount) filter (where l.concept = 'contract_cost'), 0), coalesce(sum(l.amount) filter (where l.concept = 'work'), 0) into v_cost, v_plan_inc from erp.flash_model_lines(p_company, v_y, v_m) l where l.label = r.name;
    v_cum := least(coalesce(y.cost, 0) + v_cost, v_rev.estimated_cost);
    v_inc := case when v_cost = 0 then v_plan_inc else round(r.price * v_cum / nullif(v_rev.estimated_cost, 0), 2) - coalesce(y.income, 0) end;
    v_prov := round(greatest(v_rev.estimated_cost - r.price, 0) * (1 - v_cum / nullif(v_rev.estimated_cost, 0)), 2) - coalesce(y.provision, 0);
    return query select 'margin', 'work', r.code, r.name, r.name_en, 100 + v_n, 'up', null::text, 'eur', v_plan_inc, null::numeric, v_inc, d, case when v_inc = v_plan_inc then 'plan' else 'real' end, null::jsonb;
    return query select 'margin', 'contract_cost', r.code, r.name, r.name_en, 200 + v_n, 'down', null::text, 'eur', v_cost, null::numeric, v_cost, d, 'plan', null::jsonb;
    if v_prov <> 0 then return query select 'margin', 'provision', r.code, r.name, r.name_en, 300 + v_n, 'down', null::text, 'eur', 0::numeric, null::numeric, v_prov, greatest(v_rev.revision_date, r.start_date), 'real', null::jsonb; end if;
  end loop;
end $$;
revoke all on function erp.flash_construction(uuid, date, date, date, numeric) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 6) Lo común: el marco del día, el plan diario, el flash, la cascada y la previsión del margen
-- ---------------------------------------------------------------------
-- La fecha que se propone: en los casos, el día 15 de su mes; en una empresa propia, hoy (interna)
create or replace function erp.flash_default_date(p_company uuid)
returns date language sql stable security definer set search_path = erp, public as $$
  select coalesce((select case c.case_key when 'salsas_laurisilva' then date '2027-03-15' when 'tajinaste_rojo' then date '2026-08-15' when 'cardon_azul' then date '2026-07-15'
                               when 'malpais_cosmetica' then date '2026-11-15' when 'mareta_alta' then date '2026-02-15' when 'jable_oscuro' then date '2026-09-15' end
                   from erp.companies c where c.id = p_company), current_date);
$$;
revoke all on function erp.flash_default_date(uuid) from public, anon, authenticated;

-- El marco de un día: el mes es el del último día con datos (ayer), así el día 1 se ve el mes cerrado. Los días cuentan por su peso (interna)
create or replace function erp.flash_frame(p_company uuid, p_date date)
returns table (engine text, d date, f date, t date, elapsed numeric, remaining numeric, days_done int, days_left int, share numeric)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  d := p_date - 1; f := date_trunc('month', d)::date; t := (f + interval '1 month')::date - 1; engine := erp.flash_engine_of(p_company, extract(year from f)::int);
  if not (case when engine = 'factory' then exists (select 1 from erp.flash_factory_plan(p_company, extract(year from f)::int, extract(month from f)::int) x where x.kind = 'product')
              else exists (select 1 from erp.flash_model_lines(p_company, extract(year from f)::int, extract(month from f)::int)) end) then
    raise exception 'There is no plan for %: the daily plan comes from the monthly one', to_char(f, 'MM/YYYY'); end if;
  select coalesce(sum(c.weight) filter (where c.day <= flash_frame.d), 0), coalesce(sum(c.weight) filter (where c.day > flash_frame.d), 0),
         count(*) filter (where c.weight > 0 and c.day <= flash_frame.d), count(*) filter (where c.weight > 0 and c.day > flash_frame.d)
    into elapsed, remaining, days_done, days_left from erp.calendar_days(p_company, f, t) c;
  if elapsed + remaining = 0 then raise exception 'The calendar of % has no working days', to_char(f, 'MM/YYYY'); end if;
  share := elapsed / (elapsed + remaining);
  return next;
end $$;
revoke all on function erp.flash_frame(uuid, date) from public, anon, authenticated;

-- Las filas del motor que toca, más los costes fijos del presupuesto: sin dato diario, su previsión es el plan (interna)
create or replace function erp.flash_rows(p_company uuid, p_engine text, p_date date, d date, f date, s numeric)
returns table (kind text, metric text, item text, label text, label_en text, sort int, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
begin
  if p_engine = 'factory' then return query select * from erp.flash_factory(p_company, p_date, d, f, s); return;
  elsif p_engine = 'retail' then return query select * from erp.flash_retail(p_company, p_date, d, f, s);
  elsif p_engine = 'online' then return query select * from erp.flash_online(p_company, p_date, d, f, s);
  elsif p_engine = 'hotel' then return query select * from erp.flash_hotel(p_company, p_date, d, f, s);
  elsif p_engine = 'services' then return query select * from erp.flash_services(p_company, p_date, d, f, s);
  else return query select * from erp.flash_construction(p_company, p_date, d, f, s); end if;
  return query select 'margin', 'fixed', l.label, l.label, l.label_en, 1000 + l.sort, 'down', null::text, 'eur', l.amount, null::numeric, l.amount, null::date, 'plan', null::jsonb
    from erp.flash_model_lines(p_company, extract(year from f)::int, extract(month from f)::int) l
    where l.section = 'fixed' and not (p_engine = 'online' and l.label ~* 'publicidad');
end $$;
revoke all on function erp.flash_rows(uuid, text, date, date, date, numeric) from public, anon, authenticated;

-- EL PLAN DIARIO del mes de una fecha: cada cantidad e importe del mes, repartido por pesos. El último día laborable absorbe el redondeo
create or replace function erp.daily_plan(p_company uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare z record; v jsonb;
begin
  if p_date is null then raise exception 'Choose the day'; end if;
  select * into z from erp.flash_frame(p_company, date_trunc('month', p_date)::date + 1);
  with days as (select c.day, c.weight, sum(c.weight) over () as total, c.day = max(c.day) filter (where c.weight > 0) over () as last from erp.calendar_days(p_company, z.f, z.t) c),
  rows as (select r.kind, r.metric, r.item, r.label, r.label_en, r.sort, r.unit, coalesce(r.plan, 0) as plan from erp.flash_rows(p_company, z.engine, z.d + 1, z.d, z.f, z.share) r where (r.kind = 'metric' and r.mode = 'flow') or r.kind = 'margin'),
  parts as (select r.*, x.day, case when x.last then r.plan - coalesce(sum(round(r.plan * x.weight / x.total, 2)) filter (where not x.last) over (partition by r.kind, r.metric, r.item), 0) else round(r.plan * x.weight / x.total, 2) end as v from rows r cross join days x)
  select jsonb_build_object('month', z.f, 'engine', z.engine, 'days', (select jsonb_agg(jsonb_build_object('day', x.day, 'weight', x.weight) order by x.day) from days x),
    'rows', (select jsonb_agg(q.j order by q.kind desc, q.sort, q.label) from (select p.kind, p.sort, p.label,
       jsonb_build_object('kind', p.kind, 'metric', p.metric, 'item', p.item, 'label', p.label, 'label_en', p.label_en, 'unit', p.unit, 'plan', p.plan, 'days', jsonb_agg(p.v order by p.day)) as j
       from parts p group by p.kind, p.metric, p.item, p.label, p.label_en, p.sort, p.unit, p.plan) q)) into v;
  return v;
end $$;

-- LA PREVISIÓN DEL MARGEN: concepto a concepto, lo real hasta ayer más el plan de los días que quedan
create or replace function erp.flash_margin_forecast(p_company uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare z record; v jsonb;
begin
  if p_date is null then raise exception 'Choose the day'; end if;
  select * into z from erp.flash_frame(p_company, p_date);
  with r as (select * from erp.flash_rows(p_company, z.engine, p_date, z.d, z.f, z.share) x where x.kind = 'margin'),
  c as (select r.metric, r.direction, min(r.sort) as sort, sum(r.plan) as plan, sum(r.actual) as actual, sum(r.forecast) as forecast, bool_or(r.basis = 'real') as has_real,
               jsonb_agg(jsonb_build_object('item', r.item, 'label', r.label, 'label_en', r.label_en, 'plan', r.plan, 'actual', r.actual, 'forecast', r.forecast, 'gap', r.forecast - r.plan, 'basis', r.basis, 'data_date', r.data_date) order by r.sort, r.label) as items
        from r group by r.metric, r.direction)
  select jsonb_build_object('date', p_date, 'data_date', z.d, 'month', z.f, 'engine', z.engine,
    'concepts', jsonb_agg(jsonb_build_object('metric', c.metric, 'direction', c.direction, 'plan', c.plan, 'actual', c.actual, 'forecast', c.forecast, 'gap', c.forecast - c.plan, 'basis', case when c.has_real then 'real' else 'plan' end, 'items', c.items) order by c.sort),
    'plan', sum(case c.direction when 'up' then c.plan else -c.plan end), 'forecast', sum(case c.direction when 'up' then c.forecast else -c.forecast end),
    'gap', sum(case c.direction when 'up' then c.forecast - c.plan else c.plan - c.forecast end)) into v from c;
  return v;
end $$;

-- LA CASCADA: la diferencia con el plan hasta ayer, en euros, por causas
create or replace function erp.flash_cascade(p_company uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare z record;
begin
  if p_date is null then raise exception 'Choose the day'; end if;
  select * into z from erp.flash_frame(p_company, p_date);
  return (select jsonb_build_object('date', p_date, 'data_date', z.d, 'month', z.f, 'engine', z.engine, 'metrics', coalesce(jsonb_agg(jsonb_build_object('metric', r.metric, 'item', r.item, 'label', r.label, 'label_en', r.label_en,
      'direction', r.direction, 'mode', r.mode, 'unit', r.unit, 'causes', r.causes, 'total', q.total) order by r.sort, r.label), '[]'))
    from erp.flash_rows(p_company, z.engine, p_date, z.d, z.f, z.share) r
    cross join lateral (select sum((c->>'amount')::numeric) filter (where c->>'cause' <> 'reason') as total from jsonb_array_elements(r.causes) c) q
    where r.kind = 'metric' and jsonb_array_length(coalesce(r.causes, '[]')) > 0);
end $$;

-- EL FLASH: con los datos hasta ayer. Primero lo rojo, después lo ámbar y lo verde
create or replace function erp.daily_flash(p_company uuid, p_date date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare z record; v_date date; k jsonb; v jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  v_date := coalesce(p_date, erp.flash_default_date(p_company)); k := erp.flash_settings_of(p_company);
  select * into z from erp.flash_frame(p_company, v_date);
  with r as (select * from erp.flash_rows(p_company, z.engine, v_date, z.d, z.f, z.share)),
  m as (select r.*, case r.mode when 'flow' then erp.flash_pace(r.plan, r.actual, z.elapsed, z.remaining) end as p,
               -- un coste en horas o en kilos se mira también en euros: gana la peor de las dos lecturas
               case when z.engine = 'factory' and r.metric in ('hours', 'material') then round(100 * e.actual / nullif(e.plan * z.share, 0), 2) end as eur_ratio
        from r left join r e on e.kind = 'margin' and e.item = r.item and e.metric = case r.metric when 'hours' then 'labour' when 'material' then 'materials' end where r.kind = 'metric'),
  q as (select m.*, case when m.actual is null then null when m.mode = 'flow' then (m.p->>'compliance')::numeric
                         when m.plan = 0 then case when m.actual > 0 then 999 else 100 end else round(100 * m.actual / m.plan, 2) end as ratio from m),
  w as (select q.*, erp.flash_light(q.direction, case when q.direction = 'down' then greatest(q.ratio, q.eur_ratio) else q.ratio end, (k->>'green_min')::numeric, (k->>'amber_min')::numeric, (k->>'cost_green')::numeric, (k->>'cost_red')::numeric) as light from q)
  select jsonb_agg(jsonb_build_object('metric', w.metric, 'item', w.item, 'label', w.label, 'label_en', w.label_en, 'direction', w.direction, 'mode', w.mode, 'unit', w.unit, 'plan', w.plan, 'actual', w.actual, 'pace', w.p,
      'ratio', case when w.plan <> 0 or w.actual = 0 then w.ratio end, 'eur_ratio', w.eur_ratio, 'light', w.light, 'data_date', w.data_date, 'late', w.data_date > v_date, 'old', w.data_date < z.f,
      'has_causes', jsonb_array_length(coalesce(w.causes, '[]')) > 0)
    order by array_position(array['red', 'amber', 'green', 'none'], w.light), w.sort, w.label) into v from w;
  return jsonb_build_object('date', v_date, 'data_date', z.d, 'month', z.f, 'engine', z.engine, 'default_date', erp.flash_default_date(p_company), 'settings', k,
    'days', jsonb_build_object('done', z.days_done, 'left', z.days_left, 'elapsed', z.elapsed, 'remaining', z.remaining),
    'metrics', coalesce(v, '[]'), 'lights', (select jsonb_object_agg(c.k, (select count(*) from jsonb_array_elements(coalesce(v, '[]')) y where y->>'light' = c.k)) from unnest(array['red', 'amber', 'green', 'none']) c(k)));
end $$;
revoke all on function erp.daily_plan(uuid, date), erp.flash_margin_forecast(uuid, date), erp.flash_cascade(uuid, date), erp.daily_flash(uuid, date) from public, anon;
grant execute on function erp.daily_plan(uuid, date), erp.flash_margin_forecast(uuid, date), erp.flash_cascade(uuid, date), erp.daily_flash(uuid, date) to authenticated;

-- ---------------------------------------------------------------------
-- 7) El parte diario de producción
-- ---------------------------------------------------------------------
-- p = {company_id, date, products: [{product_id, boxes, hours, hour_cost, sale_price, materials: [{concept, kg, price}]}], costs: [{concept, amount, date}]}
-- Sustituye el parte de ese día. Un coste con otra fecha (posterior) es un gasto comprometido; con importe 0 se quita.
create or replace function erp.save_production_report(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(p->>'date', '')::date; x jsonb; y jsonb; v_mat jsonb; v_warn text[] := '{}'; n int := 0; v_day date; v_y int; v_m int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'Choose the day'; end if;
  if jsonb_array_length(coalesce(p->'products', '[]')) = 0 then raise exception 'The report needs at least one product'; end if;
  v_y := extract(year from v_date); v_m := extract(month from v_date);
  if exists (select 1 from erp.calendar_days(v_company, v_date, v_date) c where c.weight = 0) then v_warn := array_append(v_warn, 'non_working_day'); end if;
  delete from erp.production_reports where company_id = v_company and report_date = v_date;
  delete from erp.daily_costs where company_id = v_company and cost_date = v_date;
  for x in select * from jsonb_array_elements(p->'products') loop
    if not exists (select 1 from erp.cost_products c where c.id = (x->>'product_id')::uuid and c.company_id = v_company) then raise exception 'This product is not of this company'; end if;
    if coalesce((x->>'boxes')::numeric, 0) < 0 or coalesce((x->>'hours')::numeric, 0) < 0 or coalesce((x->>'hour_cost')::numeric, 0) < 0 or coalesce((x->>'sale_price')::numeric, 0) < 0 then
      raise exception 'The figures of the report cannot be negative'; end if;
    v_mat := '[]';
    for y in select * from jsonb_array_elements(coalesce(x->'materials', '[]')) loop
      if coalesce(btrim(y->>'concept'), '') = '' or coalesce((y->>'kg')::numeric, 0) < 0 or coalesce((y->>'price')::numeric, 0) < 0 then raise exception 'The figures of the report cannot be negative'; end if;
      v_mat := v_mat || jsonb_build_object('concept', btrim(y->>'concept'), 'kg', round(coalesce((y->>'kg')::numeric, 0), 3), 'price', round(coalesce((y->>'price')::numeric, 0), 4));
      if not exists (select 1 from erp.flash_factory_plan(v_company, v_y, v_m) f where f.kind = 'material' and f.concept = btrim(y->>'concept')) then v_warn := array_append(v_warn, 'not_in_plan'); end if;
    end loop;
    if not exists (select 1 from erp.flash_factory_plan(v_company, v_y, v_m) f where f.kind = 'product' and f.product_id = (x->>'product_id')::uuid) then v_warn := array_append(v_warn, 'not_in_plan'); end if;
    insert into erp.production_reports (company_id, report_date, product_id, boxes, hours, hour_cost, sale_price, materials)
    values (v_company, v_date, (x->>'product_id')::uuid, coalesce((x->>'boxes')::numeric, 0), coalesce((x->>'hours')::numeric, 0), coalesce((x->>'hour_cost')::numeric, 0), (x->>'sale_price')::numeric, v_mat);
    n := n + 1;
  end loop;
  for x in select * from jsonb_array_elements(coalesce(p->'costs', '[]')) loop
    v_day := coalesce(nullif(x->>'date', '')::date, v_date);
    if coalesce(btrim(x->>'concept'), '') = '' then raise exception 'Every cost of the report needs its concept'; end if;
    if coalesce((x->>'amount')::numeric, 0) < 0 then raise exception 'The figures of the report cannot be negative'; end if;
    if v_day < v_date then raise exception 'A committed cost has a later date than the report'; end if;
    if coalesce((x->>'amount')::numeric, 0) = 0 then delete from erp.daily_costs where company_id = v_company and cost_date = v_day and concept = btrim(x->>'concept');
    else insert into erp.daily_costs (company_id, cost_date, concept, amount) values (v_company, v_day, btrim(x->>'concept'), round((x->>'amount')::numeric, 2))
         on conflict (company_id, cost_date, concept) do update set amount = excluded.amount; end if;
    if not exists (select 1 from erp.flash_factory_plan(v_company, v_y, v_m) f where f.kind in ('variable', 'fixed') and f.concept = btrim(x->>'concept')) then v_warn := array_append(v_warn, 'not_in_plan'); end if;
  end loop;
  return jsonb_build_object('date', v_date, 'products', n, 'warnings', (select coalesce(jsonb_agg(distinct w), '[]') from unnest(v_warn) w));
end $$;

create or replace function erp.delete_production_report(p_company uuid, p_date date)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare n int;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  delete from erp.production_reports where company_id = p_company and report_date = p_date; get diagnostics n = row_count;
  if n = 0 then raise exception 'There is no report for that day'; end if;
  delete from erp.daily_costs where company_id = p_company and cost_date = p_date;
  return jsonb_build_object('date', p_date, 'products', n);
end $$;

-- Los partes de un mes con lo que la pantalla necesita: productos, plan y días
create or replace function erp.production_reports_month(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date; t date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_year is null or p_month is null or p_year not between 2000 and 2100 or p_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  f := make_date(p_year, p_month, 1); t := (f + interval '1 month')::date - 1;
  return jsonb_build_object('year', p_year, 'month', p_month, 'default_date', erp.flash_default_date(p_company),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code), '[]') from erp.cost_products c where c.company_id = p_company),
    'plan', (select coalesce(jsonb_agg(to_jsonb(x) order by x.sort, x.concept), '[]') from erp.flash_factory_plan(p_company, p_year, p_month) x),
    'days', (select jsonb_agg(jsonb_build_object('day', c.day, 'weight', c.weight, 'note', c.note) order by c.day) from erp.calendar_days(p_company, f, t) c),
    'reports', (select coalesce(jsonb_agg(jsonb_build_object('date', r.report_date, 'product_id', r.product_id, 'boxes', r.boxes, 'hours', r.hours, 'hour_cost', r.hour_cost, 'sale_price', r.sale_price, 'materials', r.materials) order by r.report_date, c.sort), '[]')
                from erp.production_reports r join erp.cost_products c on c.id = r.product_id where r.company_id = p_company and r.report_date between f and t),
    'costs', (select coalesce(jsonb_agg(jsonb_build_object('date', k.cost_date, 'concept', k.concept, 'amount', k.amount) order by k.cost_date, k.concept), '[]') from erp.daily_costs k where k.company_id = p_company and k.cost_date between f and t));
end $$;

-- La comprobación: lo que suman los partes del mes frente al parte mensual de costes, las horas de la nómina y los vales del almacén
create or replace function erp.production_reports_check(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date; t date; v jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_year is null or p_month is null or p_year not between 2000 and 2100 or p_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  f := make_date(p_year, p_month, 1); t := (f + interval '1 month')::date - 1;
  with r as (select * from erp.production_reports where company_id = p_company and report_date between f and t),
  x as (
    select 1 as o, 'boxes' as kind, c.name as label, c.name_en as label_en, 'box' as unit, coalesce((select sum(r.boxes) from r where r.product_id = c.id), 0) as report,
           (select sum(w.qty_out) from erp.cost_flows w join erp.cost_months m on m.id = w.month_id join erp.cost_centers k on k.id = w.center_id and k.kind = 'finished' where w.product_id = c.id and m.year = p_year and m.month = p_month) as erp
    from erp.cost_products c where c.company_id = p_company
    union all
    select 2, 'hours', null, null, 'h', coalesce((select sum(r.hours) from r), 0),
           (select sum(h.normal_hours + h.extra_hours) from erp.payroll_hours h join erp.cost_centers k on k.id = h.center_id and k.kind = 'production' where h.company_id = p_company and h.period between f and t)
    union all
    select 3, 'material', q.concept, null, 'kg', q.kg, (select -sum(s.qty) from erp.stock_moves s join erp.materials z on z.id = s.material_id where s.company_id = p_company and lower(z.name) = lower(q.concept) and s.kind in ('issue', 'return') and s.move_date between f and t)
    from (select y->>'concept' as concept, sum((y->>'kg')::numeric) as kg from r, jsonb_array_elements(r.materials) y group by 1) q)
  select jsonb_agg(jsonb_build_object('kind', x.kind, 'label', x.label, 'label_en', x.label_en, 'unit', x.unit, 'report', x.report, 'erp', x.erp, 'difference', x.report - x.erp,
      'status', case when x.erp is null then 'pending' when round(x.report - x.erp, 2) = 0 then 'ok' else 'warning' end) order by x.o, x.label) into v
  from x where x.report <> 0 or x.erp is not null;
  return jsonb_build_object('year', p_year, 'month', p_month, 'rows', coalesce(v, '[]'), 'warnings', (select count(*) from jsonb_array_elements(coalesce(v, '[]')) y where y->>'status' = 'warning'),
    'has_reports', exists (select 1 from erp.production_reports where company_id = p_company and report_date between f and t));
end $$;
revoke all on function erp.save_production_report(jsonb), erp.delete_production_report(uuid, date), erp.production_reports_month(uuid, int, int), erp.production_reports_check(uuid, int, int) from public, anon;
grant execute on function erp.save_production_report(jsonb), erp.delete_production_report(uuid, date), erp.production_reports_month(uuid, int, int), erp.production_reports_check(uuid, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 8) El presupuesto por motores, con los modelos que solo sirven para el plan diario
-- ---------------------------------------------------------------------
-- La obra acepta un calendario de coste mes a mes; sin él, no cambia nada
CREATE OR REPLACE FUNCTION erp.budget_engine_construction(p_model uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; h jsonb; r record; m int; k int; v_inc numeric; v_cost numeric; v_cert numeric; v_prov numeric; v_mat numeric; v_sub numeric; v_sort int := 0; v_sched jsonb;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  for r in
    select q.*, greatest((q.y1 - q.y0) * 12 + q.m1 - q.m0 + 1, 1) as n from (
      select c.code, c.name, c.name_en, c.price - coalesce(x.income, 0) as income, greatest(coalesce(x.estimated_cost, (select v.estimated_cost from erp.contract_revisions v where v.contract_id = c.id order by v.revision_date desc limit 1)) - coalesce(x.cost, 0), 0) as cost,
             c.price - coalesce(x.certified, 0) as cert, coalesce(x.provision, 0) as provision, c.retention_pct as ret, coalesce(tc.rate_pct, 0) as tax,
             coalesce(round(100 * mix.mat / nullif(mix.total, 0), 6), 0) as mat, coalesce(round(100 * mix.sub / nullif(mix.total, 0), 6), 0) as sub,
             b.year as y0, case when extract(year from c.start_date) = b.year then extract(month from c.start_date)::int else 1 end as m0,
             greatest(extract(year from c.end_date)::int, b.year) as y1, case when c.end_date < make_date(b.year, 1, 1) then 1 else extract(month from c.end_date)::int end as m1, 0 as src, c.start_date as ord
      from erp.contracts c left join erp.tax_codes tc on tc.code = c.tax_code
      left join lateral (select y.* from erp.contract_months y where y.contract_id = c.id and y.year < b.year order by y.year desc, y.month desc limit 1) x on true
      left join lateral (select sum(l.debit - l.credit) as total, sum(l.debit - l.credit) filter (where g.account_no ~ '^60[0-6]') as mat, sum(l.debit - l.credit) filter (where g.account_no ~ '^607') as sub
                         from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id join erp.journal_lines l on l.gl_account_id = g.id join erp.journal_entries j on j.id = l.entry_id
                         where ad.department_id = c.department_id and g.account_no ~ '^6[0-4]' and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date < make_date(b.year, 1, 1)) mix on true
      where c.company_id = b.company_id and c.status = 'open' and c.start_date <= make_date(b.year, 12, 31)
      union all
      select x->>'code', coalesce(x->>'name', x->>'code'), x->>'name_en', (x->>'price')::numeric, (x->>'cost')::numeric, (x->>'price')::numeric, 0, coalesce((h->>'retention')::numeric, 0), coalesce((x->>'tax')::numeric, 0),
             coalesce((x->>'materials')::numeric, 0), coalesce((x->>'subcontract')::numeric, 0), b.year, (x->>'from')::int, b.year, (x->>'to')::int, 1, make_date(b.year, (x->>'from')::int, 1)
      from jsonb_array_elements(coalesce(h->'new_contracts', '[]')) x
      where not exists (select 1 from erp.contracts c where c.company_id = b.company_id and c.code = x->>'code')) q
    order by q.src, q.ord, q.code
  loop
    v_sort := v_sort + 1;
    -- v0.99.0 · con un calendario de obra (el plan de 2026 de los casos), el ingreso va por avance: lo gastado ÷ lo previsto
    select q into v_sched from jsonb_array_elements(coalesce(b.daily->'contracts', '[]')) q where q->>'code' = r.code;
    if v_sched is not null then
      v_cert := 0; v_inc := 0;
      for m in 1..12 loop
        v_cost := erp.budget_at(v_sched->'months', m); v_cert := v_cert + v_cost;
        v_prov := round(r.income * v_cert / nullif((v_sched->>'cost')::numeric, 0), 2) - v_inc; v_inc := v_inc + v_prov;
        insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, flow, item)
        select b.id, b.company_id, m, q.sec, q.con, r.name, r.name_en, v_sort, q.v, 'none', 'contracts'
        from (values ('income', 'work', v_prov), ('variable', 'contract_cost', v_cost)) q(sec, con, v) where q.v <> 0;
      end loop;
      continue;
    end if;
    for m in r.m0..least(r.m0 + r.n - 1, 12) loop
      k := m - r.m0 + 1;
      v_inc := erp.budget_part(r.income, k, r.n); v_cost := erp.budget_part(r.cost, k, r.n); v_cert := erp.budget_part(r.cert, k, r.n); v_prov := erp.budget_part(r.provision, k, r.n);
      v_mat := round(v_cost * r.mat / 100, 2); v_sub := round(v_cost * r.sub / 100, 2);
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, item, cash_date, cash_concept)
      select b.id, b.company_id, m, q.sec, q.con, r.name, r.name_en, v_sort, q.v, round(q.v * q.t / 100, 2), q.fl, q.pa, q.it, case when q.fl in ('collection', 'payment') then erp.budget_due(b.year, m, q.d, q.n) end, q.cc
      from (values
        ('income',   'work',               v_inc,  0::numeric, 'none', null, 'contracts', 1, 0, null),
        ('income',   'provision_reversal', v_prov, 0, 'none', null, 'provision', 1, 0, null),
        ('variable', 'contract_cost',      v_mat,  erp.budget_at(h->'tax', m), 'payment', 'suppliers', null, coalesce((h->>'materials_day')::int, 15), coalesce((h->>'materials_days')::int, 30), 'purchases_other'),
        ('variable', 'contract_cost',      v_sub,  0, 'payment', 'suppliers', null, coalesce((h->>'sub_day')::int, 31), coalesce((h->>'sub_days')::int, 30), 'purchases_other'),
        ('variable', 'contract_cost',      v_cost - v_mat - v_sub, 0, 'payroll', null, null, 1, 0, null),
        ('balance',  'certification',      v_cert, r.tax, 'collection', 'customers', 'contracts', 31, coalesce((h->>'collect_days')::int, 60), 'sales'),
        ('balance',  'retention',          -round(v_cert * r.ret / 100, 2), 0, 'collection', 'customers', 'retentions_in', 31, coalesce((h->>'collect_days')::int, 60), 'sales'),
        ('balance',  'retention',          -round(v_sub * coalesce((h->>'sub_retention')::numeric, 0) / 100, 2), 0, 'payment', 'suppliers', 'retentions_out', coalesce((h->>'sub_day')::int, 31), coalesce((h->>'sub_days')::int, 30), 'purchases_other')
      ) q(sec, con, v, t, fl, pa, it, d, n, cc) where q.v <> 0;
    end loop;
  end loop;
  if v_sort = 0 then raise exception 'The construction engine needs an open contract or a new one'; end if;
end $function$;

-- «Presupuesto» no enseña los modelos que solo son la base del plan diario
CREATE OR REPLACE FUNCTION erp.budget_model_get(p_company uuid, p_year integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; v_years jsonb; v_rows jsonb; v_months jsonb; v_expected text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'year', year, 'engine', engine) order by year desc), '[]') into v_years from erp.budget_models where company_id = p_company and purpose = 'budget';
  select case when template = 'advisory' then 'services' else template end into v_expected from erp.business_facts where company_id = p_company order by year desc, month desc limit 1;
  select * into b from erp.budget_models where company_id = p_company and purpose = 'budget' and (p_year is null or year = p_year) order by year desc limit 1;
  if b.id is null or b.engine = 'factory' then
    return jsonb_build_object('years', v_years, 'model', case when b.id is not null then to_jsonb(b) end, 'engine', coalesce(b.engine, v_expected), 'expected', v_expected,
      'has_boxes', exists (select 1 from erp.budgets where company_id = p_company) or exists (select 1 from erp.cost_products where company_id = p_company),
      'suggested_year', coalesce(p_year, (select max(year) + 1 from erp.fiscal_years where company_id = p_company), extract(year from current_date)::int + 1));
  end if;
  select jsonb_agg(jsonb_build_object('section', q.section, 'concept', q.concept, 'label', q.label, 'label_en', q.label_en, 'below', q.below, 'months', q.ms, 'total', q.t) order by q.s, q.o, q.concept, q.label) into v_rows
  from (select l.section, l.concept, l.label, max(l.label_en) as label_en, l.below, array_position(array['income', 'variable', 'fixed', 'tax'], l.section) as s, min(l.sort) as o, sum(l.amount) as t,
               (select jsonb_agg(coalesce((select sum(x.amount) from erp.budget_model_lines x where x.model_id = b.id and x.month = g.m and x.section = l.section and x.concept = l.concept and x.label is not distinct from l.label and x.below = l.below), 0) order by g.m)
                from generate_series(1, 12) g(m)) as ms
        from erp.budget_model_lines l where l.model_id = b.id and l.section <> 'balance' group by l.section, l.concept, l.label, l.below) q;
  select jsonb_agg(jsonb_build_object('month', q.m, 'income', q.i, 'variable', q.v, 'margin', q.i - q.v, 'fixed', q.f, 'result', q.i - q.v - q.f, 'tax_charged', q.t) order by q.m) into v_months
  from (select g.m, coalesce(sum(l.amount) filter (where l.section = 'income'), 0) as i, coalesce(sum(l.amount) filter (where l.section = 'variable'), 0) as v,
               coalesce(sum(l.amount) filter (where l.section = 'fixed'), 0) as f, coalesce(sum(case l.flow when 'collection' then l.tax else 0 end), 0) as t
        from generate_series(1, 12) g(m) left join erp.budget_model_lines l on l.model_id = b.id and l.month = g.m group by g.m) q;
  return jsonb_build_object('years', v_years, 'model', to_jsonb(b), 'engine', b.engine, 'expected', v_expected, 'rows', coalesce(v_rows, '[]'), 'months', v_months,
    'result', erp.budget_balance(b.id)->'result', 'kpis', erp.budget_model_kpis(b.id), 'cash', erp.budget_model_cash(b.id), 'balance', erp.budget_balance(b.id),
    -- el nombre de lo que las hipótesis citan por su código (familias, canales y trabajos con iguala)
    'names', (select coalesce(jsonb_object_agg(q.code, jsonb_build_object('name', q.name, 'name_en', q.name_en)), '{}')
              from (select f.code, f.name, f.name_en from erp.goods_families f where f.company_id = b.company_id
                    union all select j.code, j.name, null from erp.service_jobs j where j.company_id = b.company_id) q),
    'not_included', jsonb_build_array('corporate_tax_installments', 'interest_on_need'));
end $function$;

-- Guardar un presupuesto en un año que solo tenía plan diario lo convierte en presupuesto
CREATE OR REPLACE FUNCTION erp.save_budget_model(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_engine text := p->>'engine'; h jsonb := coalesce(p->'assumptions', '{}'); v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_year not between 2000 and 2100 then raise exception 'Choose the year'; end if;
  if v_engine is null or v_engine not in ('factory', 'retail', 'online', 'hotel', 'services', 'construction') then raise exception 'Unknown budget engine: %', coalesce(v_engine, '—'); end if;
  perform erp.budget_check_assumptions(v_engine, h);
  insert into erp.budget_models (company_id, year, engine, assumptions) values (v_company, v_year, v_engine, h)
  on conflict (company_id, year) do update set engine = excluded.engine, assumptions = excluded.assumptions,
    daily = case when erp.budget_models.purpose = 'daily' then '{}' else erp.budget_models.daily end, purpose = 'budget', updated_at = now() returning id into v_id;
  return erp.budget_build(v_id);
end $function$;

-- ---------------------------------------------------------------------
-- 9) Los casos: el plan de 2026 de los cinco negocios (sin el problema de cada uno) y marzo de 2027 de la fábrica
-- ---------------------------------------------------------------------
-- El plan de 2026 sale de los datos con los que se escribió cada caso, pero SIN su problema: ni la avería de agosto, ni el
-- buffet de julio, ni las devoluciones de noviembre, ni la revisión con descuento, ni el sobrecoste de la obra B (interna)
create or replace function erp.flash_case_plan(p_case text)
returns table (engine text, assumptions jsonb, daily jsonb) language plpgsql immutable set search_path = erp, public set jit = off as $$
declare h jsonb := erp.budget_case_assumptions(p_case); k jsonb; n jsonb; m int; i int; a jsonb := '[]'; f jsonb := '[]'; o jsonb := '[]'; v_rooms numeric; v_fb numeric; v_total numeric; v_orders numeric; v_back numeric; v_ret numeric; wp int; mp int;
begin
  if h is null then return; end if;
  -- los costes fijos de 2026, sin la subida de 2027
  h := h || jsonb_build_object('fixed', (select jsonb_agg(x.v || '{"growth": 0}' order by x.n) from jsonb_array_elements(h->'fixed') with ordinality x(v, n)));
  if p_case = 'tajinaste_rojo' then
    k := erp.retail_case_data(); engine := 'retail';
    for i in 0..4 loop
      select jsonb_agg(round((k->'sales'->>i)::numeric * x.v::numeric, 2) order by x.n) into a from jsonb_array_elements_text(k->'index') with ordinality x(v, n);
      f := f || jsonb_build_object('code', k->'code'->>i, 'sales', a, 'shrinkage', round(100 * ((k->'known'->>i)::numeric + (k->'unknown'->>i)::numeric) / (k->'sales'->>i)::numeric, 6));
    end loop;
    -- 400 tiques al día, con el mismo índice que la venta, y dos días cerrado al año
    select jsonb_agg(round(400 * x.v::numeric) * (extract(day from make_date(2026, x.n::int, 1) + interval '1 month - 1 day') - case when x.n in (1, 12) then 1 else 0 end) order by x.n) into o from jsonb_array_elements_text(k->'index') with ordinality x(v, n);
    assumptions := h || jsonb_build_object('growth', 0, 'families', f); daily := jsonb_build_object('tickets', o);
  elsif p_case = 'malpais_cosmetica' then
    k := erp.online_case_data(); engine := 'online'; v_back := ((k->'returns'->>'WEB')::numeric + (k->'returns'->>'MKT')::numeric) / (k->>'price')::numeric;
    for m in 1..12 loop
      wp := case when m = (k->>'peak_month')::int then (k->>'web_peak')::int else 1 end; mp := case when m = (k->>'peak_month')::int then (k->>'mkt_peak')::int else 1 end;
      v_orders := (k->>'web')::numeric * wp + (k->>'mkt')::numeric * mp; v_total := (k->>'web_canary')::numeric * wp + (k->>'mkt_canary')::numeric * mp;
      -- el envío por pedido: los de Canarias, los de fuera con su aduana y la vuelta de lo devuelto el mes anterior
      a := a || to_jsonb(round((v_total * (k->>'ship_canary')::numeric + (v_orders - v_total) * ((k->>'ship_out')::numeric + (k->>'customs')::numeric) + v_back * (k->>'ship_out')::numeric) / v_orders, 6));
      f := f || to_jsonb((k->>'web')::numeric * wp); o := o || to_jsonb((k->>'mkt')::numeric * mp);
      v_back := (k->>'web')::numeric * wp * (k->>'web_rate')::numeric / 100 + (k->>'mkt')::numeric * mp * (k->>'mkt_rate')::numeric / 100;
    end loop;
    assumptions := h || jsonb_build_object('ship_cost', a, 'channels', jsonb_build_array((h->'channels'->0) || jsonb_build_object('growth', 0, 'orders', f), (h->'channels'->1) || jsonb_build_object('growth', 0, 'orders', o)));
    daily := '{}';
  elsif p_case = 'cardon_azul' then
    k := erp.hotel_case_data(); engine := 'hotel';
    for m in 1..12 loop
      n := erp.hotel_case_nights(2026, m); v_total := (n->>'total')::numeric;
      -- el precio de cada paquete, repartido por el precio suelto de sus partes (130 + 100 y 130 + 30), como en el caso
      v_rooms := (n->>'tour_operator')::numeric * (k->>'price_to')::numeric * 130 / 230 + (n->>'direct')::numeric * (k->>'price_direct')::numeric * 130 / 160 + (n->>'online_agency')::numeric * (k->>'price_ota')::numeric;
      v_fb := (n->>'tour_operator')::numeric * (k->>'price_to')::numeric * 100 / 230 + (n->>'direct')::numeric * (k->>'price_direct')::numeric * 30 / 160 + (k->>'bar')::numeric * v_total / (k->>'base_nights')::numeric;
      a := a || to_jsonb(round(v_rooms / v_total, 6)); f := f || to_jsonb(round(v_fb / v_total, 6));
      o := o || to_jsonb(round(100 * (n->>'online_agency')::numeric * (k->>'price_ota')::numeric * (k->>'ota_fee_pct')::numeric / 100 / v_rooms, 6));
    end loop;
    assumptions := h || jsonb_build_object('occupancy', k->'occupancy', 'adr', a, 'fb', f, 'fb_cost', 30, 'commission', o); daily := '{}';
  elsif p_case = 'mareta_alta' then
    k := erp.advisory_case_data(); engine := 'services';
    -- enero: la revisión, a tarifa completa (9.900); desde marzo, 120 horas al mes al 95 %; en mayo y junio, la renta
    assumptions := h || jsonb_build_object('hours', '[170, 0, 120, 120, 120, 120, 120, 120, 120, 120, 120, 120]'::jsonb, 'realization', '[100, 100, 95, 95, 95, 95, 95, 95, 95, 95, 95, 95]'::jsonb,
      'rate', '[58.235294, 0, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333]'::jsonb,
      'fees', jsonb_build_array('{"code": "IGPYME", "growth": 0}'::jsonb, '{"code": "IGAUTO", "growth": 0}'::jsonb,
        jsonb_build_object('code', 'CONST', 'name', 'Constitución de la sociedad', 'name_en', 'Company set-up', 'fee', (k->>'setup_price')::numeric / 2, 'count', '[1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]'::jsonb),
        jsonb_build_object('code', 'RENTA', 'name', 'Declaraciones de la renta', 'name_en', 'Income tax returns', 'fee', k->'return_fee', 'count', jsonb_build_array(0, 0, 0, 0, k->'returns', k->'returns', 0, 0, 0, 0, 0, 0))));
    daily := '{"grades": {"SOCIO": [60, 30, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50], "SENIOR": [180, 100, 150, 150, 150, 150, 150, 150, 150, 150, 150, 150], "JUNIOR": [340, 280, 300, 300, 360, 360, 300, 300, 300, 300, 300, 300]}}';
  elsif p_case = 'jable_oscuro' then
    k := erp.construction_case_data(); engine := 'construction'; assumptions := h - 'new_contracts';
    daily := jsonb_build_object('contracts', jsonb_build_array(jsonb_build_object('code', 'OBRAA', 'cost', 1000000, 'months', k->'cost_a'), jsonb_build_object('code', 'OBRAB', 'cost', 270000, 'months', k->'cost_b')));
  else return; end if;
  return next;
end $$;
revoke all on function erp.flash_case_plan(text) from public, anon, authenticated;

-- Marzo de 2027 de la fábrica: 20 días de trabajo (el 1, parada de mantenimiento) y nueve partes, del 2 al 12 (interna)
create or replace function erp.flash_case_salsas(p_company uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare r uuid; v uuid; i int; v_day date;
  days int[] := array[2, 3, 4, 5, 8, 9, 10, 11, 12];
  rb numeric[] := array[96, 95, 94, 92, 90, 98, 95, 96, 94]; vb numeric[] := array[53, 54, 52, 55, 53, 54, 52, 53, 54];   -- cajas: 850 y 480
  rh numeric[] := array[29, 29, 29, 29, 29, 30, 29, 29, 29]; vh numeric[] := array[16, 17, 16, 17, 16, 17, 16, 17, 16];   -- horas: 262 y 148
  rk numeric[] := array[79, 78, 78, 76, 74, 81, 78, 79, 77]; vk numeric[] := array[32, 33, 31, 33, 32, 33, 32, 32, 32];   -- kilos: 700 y 290
begin
  select id into r from erp.cost_products where company_id = p_company and code = 'R'; select id into v from erp.cost_products where company_id = p_company and code = 'V';
  if r is null or v is null or exists (select 1 from erp.operating_plan_lines where company_id = p_company and year = 2027 and month = 3) then return; end if;
  insert into erp.operating_plan_lines (company_id, year, month, kind, product_id, concept, concept_en, unit, qty, price, sort) values
    (p_company, 2027, 3, 'product',  r, 'Mojo rojo', 'Red mojo', 'box', 2000, 12, 1), (p_company, 2027, 3, 'product', v, 'Mojo verde', 'Green mojo', 'box', 1000, 10, 2),
    (p_company, 2027, 3, 'labour',   null, 'Mano de obra', 'Labour', 'h', 0.32, 12, 1),
    (p_company, 2027, 3, 'material', r, 'Pimienta', 'Pepper', 'kg', 0.8, 6, 1), (p_company, 2027, 3, 'material', v, 'Hierbas', 'Herbs', 'kg', 0.6, 5, 2),
    (p_company, 2027, 3, 'variable', null, 'Energía', 'Energy', 'eur', 1, 0.5, 1),
    (p_company, 2027, 3, 'fixed',    null, 'Publicidad', 'Advertising', 'eur', 1, 1000, 1);
  insert into erp.work_calendars (company_id, day, working, weight, note) values (p_company, '2027-03-01', false, 0, 'Parada de mantenimiento') on conflict do nothing;
  for i in 1..9 loop
    v_day := make_date(2027, 3, days[i]);
    insert into erp.production_reports (company_id, report_date, product_id, boxes, hours, hour_cost, sale_price, materials) values
      (p_company, v_day, r, rb[i], rh[i], 12.5, 12, jsonb_build_array(jsonb_build_object('concept', 'Pimienta', 'kg', rk[i], 'price', 6.3))),
      (p_company, v_day, v, vb[i], vh[i], 12.5, 10, jsonb_build_array(jsonb_build_object('concept', 'Hierbas', 'kg', vk[i], 'price', 5))) on conflict do nothing;
    insert into erp.daily_costs (company_id, cost_date, concept, amount) values (p_company, v_day, 'Energía', case when i = 9 then 76 else 78 end) on conflict do nothing;
  end loop;
  -- la publicidad: 900 ya gastados y 300 comprometidos para el día 20
  insert into erp.daily_costs (company_id, cost_date, concept, amount) select p_company, x::date, 'Publicidad', 300 from unnest(array['2027-03-02', '2027-03-05', '2027-03-10', '2027-03-20']) x on conflict do nothing;
end $$;
revoke all on function erp.flash_case_salsas(uuid) from public, anon, authenticated;

-- Dejar listo el plan diario de un caso. Si ya lo tiene, no toca nada (interna)
create or replace function erp.flash_case_fill(p_company uuid)
returns boolean language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_case text; x record; v_id uuid;
begin
  select case_key into v_case from erp.companies where id = p_company;
  if v_case is null or exists (select 1 from erp.case_loads l where l.company_id = p_company and l.next_month <= l.last_month) then return false; end if;
  if v_case = 'salsas_laurisilva' then perform erp.flash_case_salsas(p_company);
    return exists (select 1 from erp.operating_plan_lines where company_id = p_company and year = 2027 and month = 3); end if;
  if exists (select 1 from erp.budget_models where company_id = p_company and year = 2026) then return true; end if;
  select * into x from erp.flash_case_plan(v_case);
  if x.engine is null then return false; end if;
  insert into erp.budget_models (company_id, year, engine, assumptions, purpose, daily) values (p_company, 2026, x.engine, x.assumptions, 'daily', x.daily) returning id into v_id;
  perform erp.budget_model_fill(v_id);
  delete from erp.budget_cash_lines where model_id = v_id;   -- es la base del plan diario: no tiene tesorería ni balance
  return true;
end $$;
revoke all on function erp.flash_case_fill(uuid) from public, anon, authenticated;

create or replace function erp.flash_case_setup(p_company uuid)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  return jsonb_build_object('ready', erp.flash_case_fill(p_company), 'default_date', erp.flash_default_date(p_company));
end $$;

-- Cómo está el plan diario de una empresa: su negocio, la fecha que se propone y si es un caso al que aún le falta prepararlo
create or replace function erp.flash_status(p_company uuid)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_case text; v_date date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select case_key into v_case from erp.companies where id = p_company; v_date := erp.flash_default_date(p_company);
  return jsonb_build_object('engine', erp.flash_engine_of(p_company, extract(year from v_date)::int), 'default_date', v_date,
    'loading', exists (select 1 from erp.case_loads l where l.company_id = p_company and l.next_month <= l.last_month),
    'can_setup', erp.is_admin(p_company) and case v_case when 'salsas_laurisilva' then exists (select 1 from erp.cost_products where company_id = p_company and code = 'V') and not exists (select 1 from erp.operating_plan_lines where company_id = p_company and year = 2027 and month = 3)
        else v_case in ('tajinaste_rojo', 'malpais_cosmetica', 'cardon_azul', 'mareta_alta', 'jable_oscuro') and not exists (select 1 from erp.budget_models where company_id = p_company and year = 2026) end);
end $$;
revoke all on function erp.flash_case_setup(uuid), erp.flash_status(uuid) from public, anon;
grant execute on function erp.flash_case_setup(uuid), erp.flash_status(uuid) to authenticated;

-- Los casos que ya están cargados. Si uno no se puede preparar, se avisa y se sigue: se puede hacer después desde «Hoy»
do $$ declare c record; begin
  for c in select id, name from erp.companies where case_key in ('salsas_laurisilva', 'tajinaste_rojo', 'malpais_cosmetica', 'cardon_azul', 'mareta_alta', 'jable_oscuro') order by id loop
    begin perform erp.flash_case_fill(c.id);
    exception when others then raise warning 'Plan diario de %: %', c.name, sqlerrm; end;
  end loop;
end $$;
