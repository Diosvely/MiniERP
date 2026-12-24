-- =====================================================================
-- 0139 · v1.0.0 · CARGA Y CAPACIDAD EN PERSONAS: «¿llego al plan con la gente que tengo?» (ADR 0111)
-- ---------------------------------------------------------------------
-- Diseño v1.0.0 (24-12-2026). Criterios AF-146: todos pendientes de validar por Diosvely.
--   · LA PLANTILLA (erp.workforce_people): quién trabaja en cada puesto, sus horas al día y lo que cobra por hora. LOS DÍAS QUE
--     NO ESTÁ (erp.workforce_availability): baja, vacaciones o permiso. LA NORMA (erp.productivity_norms): unidades por hora de
--     cada puesto y producto. LOS PARÁMETROS (erp.capacity_settings): recargo de la hora extra, Seguridad Social, plus…
--   · EL BALANCE (erp.capacity_balance): las horas que pide lo que falta del plan frente a las que tiene la plantilla en los días
--     que quedan. Dos lecturas: con la norma y con el ritmo real hasta ayer.
--   · LAS SALIDAS (erp.capacity_options): A, horas extra; B, un contrato temporal y las extras que falten; C, no hacer nada; D, el
--     plus. Las tres primeras se comparan con el mismo mes y el mismo margen. Enseña las dos lecturas y no elige.
--   · EL PLUS (erp.productivity_bonus): lo hecho por encima de la norma. Es salario: la nómina del mes lo recoge como una
--     percepción más, que cotiza y lleva retención. Es lo único de esta versión que llega a un asiento, y lo hace la nómina.
--   · TIPOS PROVISIONALES (labor_agreements.rates_year): un convenio puede decir de qué año toma la cotización y el IRPF mientras
--     no salen los suyos. Si el año tiene los suyos, mandan esos. Sin ese dato, como siempre: no se calcula.
--   · CASO SALSAS: el concurso del paso 57 pasa al cliente cuyo saldo a 31-12-2026 se acerca más a 15.000 € (era la v0.98.1).
-- Pruebas: fase 123. De las fases 1 a 122 solo cambia la 121, por el concurso. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
-- Una persona de la plantilla: un empleado de la nómina o alguien que apunta horas en una asesoría
create table if not exists erp.workforce_people (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  employee_id  uuid unique references erp.employees (id) on delete cascade,
  staff_id     uuid unique references erp.service_staff (id) on delete cascade,
  post         text not null check (length(btrim(post)) between 1 and 60),       -- en servicios, el código del puesto (rate_cards)
  hours_day    numeric(4, 2) not null default 8 check (hours_day > 0 and hours_day <= 12),
  hour_wage    numeric(10, 4) not null default 0 check (hour_wage >= 0),         -- € por hora, sin la Seguridad Social de la empresa
  start_date   date,
  end_date     date,
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now(),
  check (num_nonnulls(employee_id, staff_id) = 1),
  check (end_date is null or start_date is null or end_date >= start_date)
);
comment on table erp.workforce_people is 'Who works in each post, hours per day and hourly wage: the capacity in people (management)';
create index if not exists workforce_people_company_idx on erp.workforce_people (company_id);
create index if not exists workforce_people_user_idx on erp.workforce_people (created_by);

-- Un día de una persona. known_on: desde cuándo se sabe. Unas vacaciones se saben antes; una baja, el día que llega
create table if not exists erp.workforce_availability (
  person_id    uuid not null references erp.workforce_people (id) on delete cascade,
  day          date not null,
  company_id   uuid not null references erp.companies (id) on delete cascade,
  available    boolean not null default false,
  reason       text check (reason in ('sick', 'holiday', 'leave')),
  known_on     date,
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now(),
  primary key (person_id, day),
  check (available = (reason is null))
);
comment on table erp.workforce_availability is 'Days a person is not available and why: sick leave, holidays or leave (never the diagnosis)';
create index if not exists workforce_availability_company_idx on erp.workforce_availability (company_id, day);
create index if not exists workforce_availability_user_idx on erp.workforce_availability (created_by);

create table if not exists erp.productivity_norms (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid not null references erp.companies (id) on delete cascade,
  post            text not null check (length(btrim(post)) between 1 and 60),
  product_id      uuid references erp.cost_products (id) on delete cascade,      -- vacío: vale para todo lo que haga el puesto
  units_per_hour  numeric(14, 6) not null check (units_per_hour > 0),            -- en servicios: horas facturables por hora de trabajo
  created_by      uuid default auth.uid(),
  created_at      timestamptz not null default now(),
  unique nulls not distinct (company_id, post, product_id)
);
comment on table erp.productivity_norms is 'Productivity norm per post and product: units per hour (management)';
create index if not exists productivity_norms_product_idx on erp.productivity_norms (product_id);
create index if not exists productivity_norms_user_idx on erp.productivity_norms (created_by);

create table if not exists erp.capacity_settings (
  company_id      uuid primary key references erp.companies (id) on delete cascade,
  overtime_pct    numeric(6, 2) not null default 125 check (overtime_pct between 100 and 400),      -- art. 35.1 ET: nunca menos que la ordinaria
  overtime_cap    numeric(5, 2) not null default 80 check (overtime_cap between 0 and 80),          -- art. 35.2 ET
  overtime_warn   numeric(5, 2) not null default 70 check (overtime_warn >= 0),
  rest_hours      numeric(4, 2) not null default 12 check (rest_hours between 12 and 24),           -- art. 34.3 ET
  ss_pct          numeric(6, 3) check (ss_pct between 0 and 100),                                   -- vacío: los tipos de ss_rates
  severance_days  numeric(5, 2) not null default 12 check (severance_days between 0 and 60),        -- art. 49.1.c ET: días por año
  training_days   int not null default 1 check (training_days between 0 and 30),
  temp_wage       numeric(10, 4) check (temp_wage >= 0),                                            -- vacío: la media del puesto
  bonus_per_unit  numeric(10, 4) not null default 0 check (bonus_per_unit >= 0),                    -- € por unidad por encima de la norma
  check (overtime_warn <= overtime_cap)
);
comment on table erp.capacity_settings is 'Parameters of the capacity options: overtime, employer contributions, temporary contract and productivity bonus';

do $$ declare t text; begin
  foreach t in array array['workforce_people', 'workforce_availability', 'productivity_norms', 'capacity_settings'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- Mientras no salen los tipos de un año, los de otro. Solo si el convenio de la empresa lo dice
alter table erp.labor_agreements add column if not exists rates_year int check (rates_year between 2000 and 2100);
comment on column erp.labor_agreements.rates_year is 'Provisional: contribution and IRPF rates of this other year until those of the agreement year are published';

-- ---------------------------------------------------------------------
-- 2) Las fórmulas (funciones puras; Vitest comprueba lo mismo en src/capacity.js)
-- ---------------------------------------------------------------------
-- Repartir unas horas a partes iguales sin pasar del tope de cada persona. Lo que no cabe en una pasa a las demás
create or replace function erp.capacity_share(p_hours numeric, p_room numeric[])
returns numeric[] language plpgsql immutable set search_path = erp, public as $$
declare v numeric[] := array_fill(0::numeric, array[coalesce(cardinality(p_room), 0)]); v_left numeric := greatest(coalesce(p_hours, 0), 0); v_n int; v_part numeric; i int; v_add numeric;
begin
  loop
    select count(*) into v_n from generate_subscripts(p_room, 1) g where p_room[g] - v[g] > 0;
    exit when v_n = 0 or v_left <= 0;
    v_part := greatest(ceil(100 * v_left / v_n) / 100, 0.01);
    for i in 1..cardinality(p_room) loop
      v_add := least(v_part, p_room[i] - v[i], v_left);
      if v_add > 0 then v[i] := v[i] + v_add; v_left := v_left - v_add; end if;
    end loop;
  end loop;
  return v;
end $$;

-- Lo que cuestan unas horas extra: a su recargo y con la Seguridad Social de la empresa
create or replace function erp.capacity_overtime_cost(p_hours numeric, p_wage numeric, p_overtime_pct numeric, p_ss_pct numeric)
returns numeric language sql immutable set search_path = erp, public as $$
  select round(p_hours * p_wage * p_overtime_pct / 100 * (1 + p_ss_pct / 100), 2);
$$;

-- Lo que cuesta un temporal: los días de trabajo con su Seguridad Social y la indemnización al terminar, por días naturales
create or replace function erp.capacity_temp_cost(p_days int, p_hours_day numeric, p_wage numeric, p_ss_pct numeric, p_calendar_days int, p_severance_days numeric)
returns table (pay numeric, severance numeric, total numeric) language sql immutable set search_path = erp, public as $$
  select q.pay, q.sev, q.pay + q.sev
  from (select round(p_days * p_hours_day * p_wage * (1 + p_ss_pct / 100), 2) as pay, round(p_severance_days * p_hours_day * p_wage * p_calendar_days / 365, 2) as sev) q;
$$;

-- Lo hecho por encima de la norma: p_std son las horas que la norma da a lo hecho; p_hours, las que se usaron
create or replace function erp.capacity_over_norm(p_units numeric, p_std numeric, p_hours numeric)
returns numeric language sql immutable set search_path = erp, public as $$
  select greatest(p_units - p_units * p_hours / nullif(p_std, 0), 0);
$$;
revoke all on function erp.capacity_share(numeric, numeric[]), erp.capacity_overtime_cost(numeric, numeric, numeric, numeric), erp.capacity_temp_cost(int, numeric, numeric, numeric, int, numeric),
  erp.capacity_over_norm(numeric, numeric, numeric) from public, anon;
grant execute on function erp.capacity_share(numeric, numeric[]), erp.capacity_overtime_cost(numeric, numeric, numeric, numeric), erp.capacity_temp_cost(int, numeric, numeric, numeric, int, numeric),
  erp.capacity_over_norm(numeric, numeric, numeric) to authenticated;

-- ---------------------------------------------------------------------
-- 3) Lo común: parámetros, plantilla y carga
-- ---------------------------------------------------------------------
-- Los parámetros de una empresa, con los que se quieran cambiar encima (interna)
create or replace function erp.capacity_settings_of(p_company uuid, p_params jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path = erp, public as $$
declare v jsonb; k text; n numeric;
begin
  select to_jsonb(s) - 'company_id' into v from erp.capacity_settings s where s.company_id = p_company;
  v := coalesce(v, '{"overtime_pct": 125, "overtime_cap": 80, "overtime_warn": 70, "rest_hours": 12, "ss_pct": null, "severance_days": 12, "training_days": 1, "temp_wage": null, "bonus_per_unit": 0}');
  for k in select jsonb_object_keys(coalesce(p_params, '{}')) loop
    if not v ? k then raise exception 'Unknown capacity parameter: %', k; end if;
  end loop;
  v := v || coalesce(p_params, '{}');
  for k in select jsonb_object_keys(v) loop
    n := (v->>k)::numeric;
    if (n is null and k not in ('ss_pct', 'temp_wage')) or n < 0
       or (k = 'overtime_pct' and n not between 100 and 400) or (k = 'overtime_cap' and n > 80) or (k = 'rest_hours' and n not between 12 and 24)
       or (k = 'ss_pct' and n > 100) or (k = 'severance_days' and n > 60) or (k = 'training_days' and (n > 30 or n <> trunc(n))) then
      raise exception 'Capacity parameter out of range: %', k; end if;
  end loop;
  if (v->>'overtime_warn')::numeric > (v->>'overtime_cap')::numeric then raise exception 'Capacity parameter out of range: %', 'overtime_warn'; end if;
  return v;
end $$;
revoke all on function erp.capacity_settings_of(uuid, jsonb) from public, anon, authenticated;

-- La Seguridad Social de la empresa, en %: la del parámetro o la que sale de ss_rates (la del año o la última publicada). Las horas
-- extra no cotizan por contingencias comunes, pero llevan su cotización adicional (interna)
create or replace function erp.capacity_ss_pct(p_param numeric, p_kind text, p_year int, p_at_ep numeric)
returns numeric language sql stable security definer set search_path = erp, public as $$
  select coalesce(p_param, (select sum(r.employer_pct) + coalesce(p_at_ep, 0) from erp.ss_rates r
    where r.year = (select max(y.year) from erp.ss_rates y where y.year <= p_year)
      and r.concept = any (case p_kind when 'overtime' then array['overtime', 'unemployment_indefinite', 'fogasa', 'training']
                                       when 'temporary' then array['common', 'mei', 'unemployment_temporary', 'fogasa', 'training']
                                       else array['common', 'mei', 'unemployment_indefinite', 'fogasa', 'training'] end)), 0);
$$;
revoke all on function erp.capacity_ss_pct(numeric, text, int, numeric) from public, anon, authenticated;

-- La plantilla entre dos fechas, con lo que se sabía el día p_known. days: los días laborables en que está cada uno (interna)
create or replace function erp.capacity_people(p_company uuid, p_from date, p_to date, p_known date)
returns table (id uuid, employee_id uuid, name text, post text, hours_day numeric, hour_wage numeric, at_ep numeric, days int, absent int, reason text, absent_from date, absent_to date, overtime numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with d as (select c.day from erp.calendar_days(p_company, p_from, p_to) c where c.weight > 0),
  w as (select p.*, coalesce(e.name, s.name) as who, e.at_ep_pct, greatest(p.start_date, e.hire_date, s.start_date) as f, least(p.end_date, e.end_date, s.end_date) as t
        from erp.workforce_people p left join erp.employees e on e.id = p.employee_id left join erp.service_staff s on s.id = p.staff_id where p.company_id = p_company),
  a as (select x.* from erp.workforce_availability x where x.company_id = p_company and not x.available and x.day between p_from and p_to and coalesce(x.known_on, x.day - 366) <= p_known)
  select w.id, w.employee_id, w.who, w.post, w.hours_day, w.hour_wage, w.at_ep_pct,
         (select count(*) from d where d.day >= coalesce(w.f, d.day) and d.day <= coalesce(w.t, d.day) and not exists (select 1 from a where a.person_id = w.id and a.day = d.day))::int,
         (select count(*) from d join a on a.day = d.day where a.person_id = w.id)::int,
         (select a.reason from a where a.person_id = w.id order by a.day limit 1), (select min(a.day) from a where a.person_id = w.id), (select max(a.day) from a where a.person_id = w.id),
         -- las extras del año: las de fuerza mayor no cuentan (art. 35.3 ET); las compensadas con descanso no están en la nómina
         coalesce((select sum(h.extra_hours) from erp.payroll_hours h where h.employee_id = w.employee_id and h.overtime_kind = 'ordinary'
                   and h.period between date_trunc('year', p_from)::date and (date_trunc('month', p_from) + interval '1 month')::date - 1), 0)
  from w where coalesce(w.f, p_to) <= p_to and coalesce(w.t, p_from) >= p_from;
$$;
revoke all on function erp.capacity_people(uuid, date, date, date) from public, anon, authenticated;

-- LA CARGA de un mes hasta ayer (d) y lo que falta: una fila por puesto y producto. std: horas de la norma para lo hecho.
-- used: horas usadas en lo hecho. En la fábrica, las de los partes, repartidas según la norma. En servicios, las que ha tenido el
-- puesto esos días (interna)
create or replace function erp.capacity_load(p_company uuid, p_engine text, f date, d date)
returns table (post text, post_name text, post_name_en text, post_sort int, item text, label text, label_en text, sort int, plan numeric, done numeric, left_units numeric, hours_unit numeric, std numeric, used numeric, margin numeric)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_y int := extract(year from f); v_m int := extract(month from f);
begin
  if p_engine = 'factory' then
    return query
    with p as (select * from erp.flash_factory_plan(p_company, v_y, v_m)),
    r as (select z.product_id, sum(z.boxes) as boxes, sum(z.hours) as hours from erp.production_reports z where z.company_id = p_company and z.report_date between f and d group by z.product_id),
    x as (select n.post, b.product_id, b.concept, b.concept_en, b.sort, b.qty, coalesce(r.boxes, 0) as boxes, 1 / n.units_per_hour as h,
                 b.price - coalesce((select sum(m.qty * m.price) from p m where m.kind in ('material', 'variable') and (m.product_id is null or m.product_id = b.product_id)), 0) as mg
          from p b join (select distinct w.post from erp.workforce_people w where w.company_id = p_company) w on true
          join lateral (select q.post, q.units_per_hour from erp.productivity_norms q where q.company_id = p_company and q.post = w.post and (q.product_id = b.product_id or q.product_id is null) order by q.product_id nulls last limit 1) n on true
          left join r on r.product_id = b.product_id where b.kind = 'product'),
    k as (select (select sum(r.hours) from r) / nullif(sum(x.boxes * x.h), 0) as factor from x)
    select x.post, x.post, null::text, 0, x.product_id::text, x.concept, x.concept_en, x.sort, x.qty, x.boxes, greatest(x.qty - x.boxes, 0), x.h, x.boxes * x.h, x.boxes * x.h * k.factor, x.mg from x cross join k;
  elsif p_engine = 'services' then
    return query
    with g as (select distinct on (c.code) c.code, c.name, c.name_en, c.sort, (erp.rate_at(p_company, c.code, greatest(d, f))).standard_rate as rate from erp.rate_cards c where c.company_id = p_company order by c.code, c.valid_from desc),
    b as (select m.daily->'grades' as grades from erp.budget_models m where m.company_id = p_company and m.year = v_y)
    select g.code, g.name, g.name_en, g.sort, g.code, g.name, g.name_en, g.sort, q.plan, q.done, greatest(q.plan - q.done, 0), 1 / n.units_per_hour, q.done / n.units_per_hour,
           case when d >= f then (select sum(w.days * w.hours_day) from erp.capacity_people(p_company, f, d, d) w where w.post = g.code) end, g.rate
    from g cross join b join erp.productivity_norms n on n.company_id = p_company and n.post = g.code and n.product_id is null
    cross join lateral (select (b.grades->g.code->>(v_m - 1))::numeric as plan, coalesce((select sum(t.hours) from erp.timesheets t join erp.service_staff s on s.id = t.staff_id
      where t.company_id = p_company and s.grade = g.code and t.billable and t.work_date between f and d), 0) as done) q
    where q.plan is not null and exists (select 1 from erp.workforce_people w where w.company_id = p_company and w.post = g.code);
  end if;
end $$;
revoke all on function erp.capacity_load(uuid, text, date, date) from public, anon, authenticated;

-- Todo lo que hace falta para el balance y para las salidas, sin redondear. ready: false si falta algo, y qué (interna)
create or replace function erp.capacity_core(p_company uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date; t date; v_engine text; v_missing text; v_posts jsonb; v_items jsonb; v_people jsonb; v_days int; v_share numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  f := date_trunc('month', p_date)::date; t := (f + interval '1 month')::date - 1; v_engine := erp.flash_engine_of(p_company, extract(year from f)::int);
  v_missing := case when v_engine not in ('factory', 'services') then 'engine'
    when v_engine = 'factory' and not exists (select 1 from erp.flash_factory_plan(p_company, extract(year from f)::int, extract(month from f)::int) x where x.kind = 'product') then 'plan'
    when v_engine = 'services' and not exists (select 1 from erp.budget_models b where b.company_id = p_company and b.year = extract(year from f) and b.daily ? 'grades') then 'plan'
    when not exists (select 1 from erp.workforce_people where company_id = p_company) then 'people'
    when not exists (select 1 from erp.capacity_load(p_company, v_engine, f, p_date - 1)) then 'norms' end;
  if v_missing is not null then return jsonb_build_object('ready', false, 'missing', v_missing, 'date', p_date, 'month', f, 'engine', v_engine); end if;
  select count(*) filter (where c.weight > 0 and c.day >= p_date), coalesce(sum(c.weight) filter (where c.day < p_date), 0) / nullif(sum(c.weight), 0) into v_days, v_share from erp.calendar_days(p_company, f, t) c;
  select jsonb_agg(to_jsonb(w) || jsonb_build_object('capacity', w.days * w.hours_day) order by w.post, w.name) into v_people from erp.capacity_people(p_company, p_date, t, p_date) w;
  with l as (select * from erp.capacity_load(p_company, v_engine, f, p_date - 1)),
  g as (select l.post, max(l.post_name) as name, max(l.post_name_en) as name_en, min(l.post_sort) as sort, sum(l.left_units) as left_units, sum(l.done) as done, sum(l.left_units * l.hours_unit) as norm,
               sum(l.left_units * l.hours_unit) * case when sum(l.std) > 0 then sum(l.used) / sum(l.std) end as real, sum(l.std) as std, sum(l.used) as used, max(l.margin) as margin from l group by l.post)
  select jsonb_agg(jsonb_build_object('post', g.post, 'label', g.name, 'label_en', g.name_en, 'left', g.left_units, 'done', g.done, 'norm', g.norm, 'real', g.real, 'std', g.std, 'used', g.used, 'margin', g.margin,
      'capacity', coalesce(w.capacity, 0), 'people', coalesce(w.people, 0), 'total', coalesce(w.total, 0)) order by g.sort, g.post) into v_posts
  from g left join lateral (select sum((x->>'capacity')::numeric) as capacity, count(*) filter (where (x->>'days')::int > 0) as people, count(*) as total from jsonb_array_elements(v_people) x where x->>'post' = g.post) w on true;
  -- lo que falta de cada producto. Si no llega, se queda sin hacer primero lo que va más retrasado sobre su plan
  if v_engine = 'factory' then
    select jsonb_agg(jsonb_build_object('item', q.item, 'label', q.label, 'label_en', q.label_en, 'left', q.left_units, 'margin', q.margin) order by q.pace nulls last, q.margin, q.sort) into v_items
    from (select distinct on (l.item) l.*, l.done / nullif(l.plan * v_share, 0) as pace from erp.capacity_load(p_company, v_engine, f, p_date - 1) l order by l.item) q;
  end if;
  return jsonb_build_object('ready', true, 'date', p_date, 'data_date', p_date - 1, 'month', f, 'month_end', t, 'engine', v_engine, 'unit', case v_engine when 'factory' then 'box' else 'billable_hour' end,
    'days_left', v_days, 'posts', v_posts, 'items', v_items, 'people', coalesce(v_people, '[]'));
end $$;
revoke all on function erp.capacity_core(uuid, date) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) El balance: ¿llego con la gente que tengo?
-- ---------------------------------------------------------------------
create or replace function erp.capacity_balance(p_company uuid, p_date date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare c jsonb; v_posts jsonb; v_total jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  c := erp.capacity_core(p_company, coalesce(p_date, erp.flash_default_date(p_company)));
  if not (c->>'ready')::boolean then return c; end if;
  with p as (select o, x, (x->>'norm')::numeric as n, (x->>'real')::numeric as r, (x->>'capacity')::numeric as k from jsonb_array_elements(c->'posts') with ordinality q(x, o))
  select jsonb_agg(jsonb_build_object('post', x->>'post', 'label', x->>'label', 'label_en', x->>'label_en', 'left', (x->>'left')::numeric, 'people', x->'people', 'total', x->'total', 'capacity', round(k, 2),
      'norm', jsonb_build_object('hours', round(n, 2), 'missing', round(greatest(n - k, 0), 2), 'spare', round(greatest(k - n, 0), 2), 'hours_unit', round(n / nullif((x->>'left')::numeric, 0), 4)),
      'real', case when r is not null then jsonb_build_object('hours', round(r, 2), 'missing', round(greatest(r - k, 0), 2), 'spare', round(greatest(k - r, 0), 2), 'hours_unit', round(r / nullif((x->>'left')::numeric, 0), 4),
                'done', (x->>'done')::numeric, 'used', round((x->>'used')::numeric, 2)) end) order by o),
    -- las horas que le sobran a un puesto no tapan las que le faltan a otro
    jsonb_build_object('left', sum((x->>'left')::numeric), 'people', sum((x->>'people')::int), 'total', sum((x->>'total')::int), 'capacity', round(sum(k), 2),
      'norm', jsonb_build_object('hours', round(sum(n), 2), 'missing', round(sum(greatest(n - k, 0)), 2)),
      'real', case when count(r) = count(*) then jsonb_build_object('hours', round(sum(r), 2), 'missing', round(sum(greatest(r - k, 0)), 2)) end)
    into v_posts, v_total from p;
  return (c - 'posts' - 'people' - 'items') || jsonb_build_object('posts', v_posts, 'total', v_total,
    'absent', (select coalesce(jsonb_agg(jsonb_build_object('name', x->>'name', 'post', x->>'post', 'reason', x->>'reason', 'from', x->>'absent_from', 'to', x->>'absent_to', 'days', (x->>'absent')::int) order by x->>'absent_from', x->>'name'), '[]')
               from jsonb_array_elements(c->'people') x where (x->>'absent')::int > 0));
end $$;

-- ---------------------------------------------------------------------
-- 5) Las salidas y lo que cuesta cada una
-- ---------------------------------------------------------------------
-- Lo que se queda sin hacer con unas horas de más en cada puesto ({puesto: horas}), y su margen (interna)
create or replace function erp.capacity_loss(c jsonb, p_reading text, p_extra jsonb default '{}')
returns jsonb language plpgsql immutable set search_path = erp, public as $$
declare v_ratio numeric; v_left numeric; v_lost numeric; v_rest numeric; v_amount numeric := 0; v_items jsonb := '[]'; r record; v_take numeric;
begin
  if c->>'engine' = 'factory' then
    -- manda el puesto que menos da: una caja necesita pasar por todos
    select least(min(((x->>'capacity')::numeric + coalesce((p_extra->>(x->>'post'))::numeric, 0)) / nullif((x->>p_reading)::numeric, 0)), 1) into v_ratio from jsonb_array_elements(c->'posts') x;
    select coalesce(sum((x->>'left')::numeric), 0) into v_left from jsonb_array_elements(c->'items') x;
    v_lost := v_left - floor(round(v_left * coalesce(v_ratio, 1), 6)); v_rest := v_lost;
    for r in select x from jsonb_array_elements(c->'items') with ordinality q(x, o) order by o loop
      v_take := least(v_rest, (r.x->>'left')::numeric); continue when v_take <= 0;
      v_rest := v_rest - v_take; v_amount := v_amount + v_take * (r.x->>'margin')::numeric;
      v_items := v_items || jsonb_build_object('label', r.x->>'label', 'label_en', r.x->>'label_en', 'units', v_take, 'margin', (r.x->>'margin')::numeric);
    end loop;
  else
    select coalesce(sum(q.lost), 0), coalesce(sum(q.lost * q.margin), 0), coalesce(jsonb_agg(jsonb_build_object('label', q.label, 'label_en', q.label_en, 'units', q.lost, 'margin', q.margin) order by q.o) filter (where q.lost > 0), '[]')
      into v_lost, v_amount, v_items
    from (select o, x->>'label' as label, x->>'label_en' as label_en, (x->>'margin')::numeric as margin,
                 round((x->>'left')::numeric * (1 - least(((x->>'capacity')::numeric + coalesce((p_extra->>(x->>'post'))::numeric, 0)) / nullif((x->>p_reading)::numeric, 0), 1)), 2) as lost
          from jsonb_array_elements(c->'posts') with ordinality z(x, o)) q;
  end if;
  return jsonb_build_object('units', v_lost, 'amount', round(v_amount, 2), 'items', v_items);
end $$;
revoke all on function erp.capacity_loss(jsonb, text, jsonb) from public, anon, authenticated;

-- Unas horas extra: cuántas hacen falta en cada puesto (enteras), quién las hace, cuánto cuestan y si caben (interna).
-- p_less: horas que ya pone otro en un puesto (el temporal). El tope de cada uno: lo que le queda hasta el máximo del año y el
-- descanso entre jornadas de los días que quedan.
create or replace function erp.capacity_overtime(c jsonb, k jsonb, p_reading text, p_less jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare p record; v_need numeric; v_all numeric := 0; v_done numeric := 0; v_cost numeric := 0; v_room numeric[]; v_share numeric[]; v_who jsonb[]; i int; v_people jsonb := '[]'; v_extra jsonb := '{}'; v_total numeric; v_pct numeric; v_pay numeric := 0;
begin
  for p in select x->>'post' as post, greatest((x->>p_reading)::numeric - (x->>'capacity')::numeric - coalesce((p_less->>(x->>'post'))::numeric, 0), 0) as missing from jsonb_array_elements(c->'posts') x loop
    v_need := ceil(round(p.missing, 2)); v_all := v_all + v_need; continue when v_need = 0;
    select array_agg(x order by x->>'name'), array_agg(greatest(least((k->>'overtime_cap')::numeric - (x->>'overtime')::numeric, (24 - (k->>'rest_hours')::numeric - (x->>'hours_day')::numeric) * (x->>'days')::int), 0) order by x->>'name')
      into v_who, v_room from jsonb_array_elements(c->'people') x where x->>'post' = p.post and (x->>'days')::int > 0;
    continue when v_who is null;
    v_share := erp.capacity_share(v_need, v_room); v_total := 0;
    for i in 1..cardinality(v_who) loop
      v_total := v_total + v_share[i]; v_pct := erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'overtime', extract(year from (c->>'month')::date)::int, (v_who[i]->>'at_ep')::numeric);
      v_pay := v_pay + v_share[i] * (v_who[i]->>'hour_wage')::numeric * (k->>'overtime_pct')::numeric / 100;
      v_cost := v_cost + v_share[i] * (v_who[i]->>'hour_wage')::numeric * (k->>'overtime_pct')::numeric / 100 * (1 + v_pct / 100);
      v_people := v_people || jsonb_build_object('name', v_who[i]->>'name', 'before', (v_who[i]->>'overtime')::numeric, 'hours', v_share[i], 'after', (v_who[i]->>'overtime')::numeric + v_share[i], 'room', v_room[i],
        'warning', case when (v_who[i]->>'overtime')::numeric + v_share[i] >= (k->>'overtime_cap')::numeric then 'cap' when (v_who[i]->>'overtime')::numeric + v_share[i] >= (k->>'overtime_warn')::numeric then 'near'
                        when v_share[i] >= v_room[i] and v_share[i] < v_need then 'rest' end);
    end loop;
    v_done := v_done + v_total; v_extra := v_extra || jsonb_build_object(p.post, v_total);
  end loop;
  return jsonb_build_object('hours', v_all, 'covered', v_done, 'fits', v_done >= v_all, 'pay', round(v_pay, 2), 'cost', round(v_cost, 2), 'people', v_people, 'extra', v_extra);
end $$;
revoke all on function erp.capacity_overtime(jsonb, jsonb, text, jsonb) from public, anon, authenticated;

-- Las salidas de una lectura (norm o real), cada una comparada con no hacer nada (interna)
create or replace function erp.capacity_reading(c jsonb, k jsonb, p_reading text)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare z jsonb; a jsonb; b jsonb; v_a jsonb; v_b jsonb; p record; t record; v_days int := (c->>'days_left')::int; v_wage numeric; v_hours numeric; v_calendar int := (c->>'month_end')::date - (c->>'date')::date + 1; v_loss jsonb; v_put jsonb; v_at_ep numeric; v_ss numeric; v_x jsonb;
begin
  if exists (select 1 from jsonb_array_elements(c->'posts') x where x->>p_reading is null) then return null; end if;
  z := erp.capacity_loss(c, p_reading);
  -- A · horas extra
  a := erp.capacity_overtime(c, k, p_reading); v_loss := erp.capacity_loss(c, p_reading, a->'extra');
  v_a := (a - 'extra') || jsonb_build_object('lost', v_loss, 'saved', (z->>'amount')::numeric - (v_loss->>'amount')::numeric, 'result', (z->>'amount')::numeric - (v_loss->>'amount')::numeric - (a->>'cost')::numeric);
  -- B · un temporal en el puesto al que más horas le faltan, desde hoy hasta fin de mes, y las extras que aún falten
  select x->>'post' as post, x->>'label' as label, x->>'label_en' as label_en, (x->>p_reading)::numeric - (x->>'capacity')::numeric as missing into p from jsonb_array_elements(c->'posts') x order by 4 desc limit 1;
  select max((x->>'hours_day')::numeric), avg((x->>'hour_wage')::numeric), avg((x->>'at_ep')::numeric) into v_hours, v_wage, v_at_ep from jsonb_array_elements(c->'people') x where x->>'post' = p.post;
  if p.missing > 0 and v_days > (k->>'training_days')::int and v_hours is not null then
    v_wage := coalesce((k->>'temp_wage')::numeric, v_wage); v_ss := erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'temporary', extract(year from (c->>'month')::date)::int, v_at_ep);
    select * into t from erp.capacity_temp_cost(v_days, v_hours, v_wage, v_ss, v_calendar, (k->>'severance_days')::numeric);
    v_put := jsonb_build_object(p.post, (v_days - (k->>'training_days')::int) * v_hours);
    b := erp.capacity_overtime(c, k, p_reading, v_put);
    v_x := (b->'extra') || jsonb_build_object(p.post, (v_put->>p.post)::numeric + coalesce((b->'extra'->>p.post)::numeric, 0));
    v_loss := erp.capacity_loss(c, p_reading, v_x);
    v_b := jsonb_build_object('possible', true, 'post', p.label, 'post_en', p.label_en, 'days', v_days, 'calendar_days', v_calendar, 'productive_hours', (v_put->>p.post)::numeric, 'gross', round(v_days * v_hours * v_wage, 2),
      'pay', t.pay, 'severance', t.severance, 'overtime', b - 'extra', 'fits', b->'fits', 'cost', t.total + (b->>'cost')::numeric, 'lost', v_loss, 'saved', (z->>'amount')::numeric - (v_loss->>'amount')::numeric,
      'result', (z->>'amount')::numeric - (v_loss->>'amount')::numeric - t.total - (b->>'cost')::numeric);
  else v_b := jsonb_build_object('possible', false, 'why', case when p.missing > 0 then 'no_days' else 'not_needed' end); end if;
  return jsonb_build_object('missing', (select round(sum(greatest((x->>p_reading)::numeric - (x->>'capacity')::numeric, 0)), 2) from jsonb_array_elements(c->'posts') x),
    'options', jsonb_build_object('A', v_a, 'B', v_b, 'C', jsonb_build_object('cost', 0, 'lost', z, 'saved', 0, 'result', 0)));
end $$;
revoke all on function erp.capacity_reading(jsonb, jsonb, text) from public, anon, authenticated;

-- LAS CUATRO SALIDAS con las dos lecturas. No elige. mistake: lo que cuesta fiarse de una lectura y que se cumpla la otra
create or replace function erp.capacity_options(p_company uuid, p_date date default null, p_params jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare c jsonb; k jsonb; n jsonb; r jsonb; m jsonb; v_lo text; v_hi text; x jsonb; y jsonb; v jsonb; v_bonus jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  k := erp.capacity_settings_of(p_company, p_params);
  c := erp.capacity_core(p_company, coalesce(p_date, erp.flash_default_date(p_company)));
  if not (c->>'ready')::boolean then return c; end if;
  n := erp.capacity_reading(c, k, 'norm'); r := erp.capacity_reading(c, k, 'real');
  if r is not null and n#>>'{options,A,hours}' <> r#>>'{options,A,hours}' then
    v_lo := case when (n#>>'{options,A,hours}')::numeric < (r#>>'{options,A,hours}')::numeric then 'norm' else 'real' end; v_hi := case v_lo when 'norm' then 'real' else 'norm' end;
    x := erp.capacity_overtime(c, k, v_lo); y := erp.capacity_overtime(c, k, v_hi);
    m := jsonb_build_object('low', v_lo, 'high', v_hi, 'low_hours', x->'covered', 'high_hours', y->'covered',
      -- se hacen las pocas y hacían falta las muchas: se pierden ventas. Se hacen las muchas y sobraban: se pagan de más
      'short', (select jsonb_build_object('units', (q.l->>'units')::numeric, 'amount', (q.l->>'amount')::numeric) from (select erp.capacity_loss(c, v_hi, x->'extra') as l) q),
      'over', jsonb_build_object('hours', (y->>'covered')::numeric - (x->>'covered')::numeric, 'amount', (y->>'cost')::numeric - (x->>'cost')::numeric));
  end if;
  v_bonus := case when c->>'engine' = 'factory' then erp.productivity_bonus(p_company, (c->>'month')::date, (c->>'data_date')::date) end;
  v := jsonb_build_object('per_unit', (k->>'bonus_per_unit')::numeric, 'to_date', v_bonus);
  return (c - 'posts' - 'people' - 'items') || jsonb_build_object('params', k, 'readings', jsonb_build_object('norm', n, 'real', r), 'bonus', v, 'mistake', m);
end $$;

-- ---------------------------------------------------------------------
-- 6) El plus de productividad
-- ---------------------------------------------------------------------
-- El plus de un mes (hasta p_to, si se dice): lo hecho por encima de la norma, repartido por las horas de cada persona. Las horas son
-- las de la nómina del mes o, si aún no están, las de los días con parte en que estaba cada uno. Con qué se paga lo dice la nómina.
create or replace function erp.productivity_bonus(p_company uuid, p_month date, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date; t date; k jsonb; v_units numeric; v_std numeric; v_used numeric; v_over numeric; v_amount numeric; v_people jsonb; v_payroll boolean; v_ss numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'Choose the month'; end if;
  f := date_trunc('month', p_month)::date; t := least(coalesce(p_to, 'infinity'::date), (f + interval '1 month')::date - 1); k := erp.capacity_settings_of(p_company);
  select sum(q.done), round(sum(q.std), 6), round(sum(q.used), 6) into v_units, v_std, v_used
  from (select l.item, max(l.done) as done, sum(l.std) as std, sum(l.used) as used from erp.capacity_load(p_company, case when erp.flash_engine_of(p_company, extract(year from f)::int) = 'factory' then 'factory' else 'none' end, f, t) l group by l.item) q;
  v_over := coalesce(round(erp.capacity_over_norm(v_units, v_std, v_used), 6), 0); v_amount := round(v_over * (k->>'bonus_per_unit')::numeric, 2);
  v_payroll := exists (select 1 from erp.payroll_hours h join erp.workforce_people w on w.employee_id = h.employee_id where h.company_id = p_company and h.period = (f + interval '1 month')::date - 1);
  with d as (select distinct r.report_date as day from erp.production_reports r where r.company_id = p_company and r.report_date between f and t),
  h as (select w.id, w.employee_id, e.name, e.at_ep_pct, case when v_payroll then coalesce((select sum(x.normal_hours + x.extra_hours) from erp.payroll_hours x where x.employee_id = w.employee_id and x.period = (f + interval '1 month')::date - 1), 0)
                 else w.hours_day * (select count(*) from d where d.day between greatest(w.start_date, e.hire_date) and coalesce(least(w.end_date, e.end_date), d.day)
                      and not exists (select 1 from erp.workforce_availability a where a.person_id = w.id and a.day = d.day and not a.available)) end as hours
        from erp.workforce_people w join erp.employees e on e.id = w.employee_id where w.company_id = p_company
          and exists (select 1 from erp.productivity_norms n where n.company_id = p_company and n.post = w.post)),
  s as (select h.*, sum(h.hours) over (order by h.name, h.id) as cum, sum(h.hours) over () as total from h where h.hours > 0)
  -- cada parte, con el redondeo que arrastra la anterior: así la suma es exacta
  select jsonb_agg(jsonb_build_object('employee_id', s.employee_id, 'name', s.name, 'hours', s.hours, 'amount', round(v_amount * s.cum / s.total, 2) - round(v_amount * (s.cum - s.hours) / s.total, 2)) order by s.name, s.id), avg(s.at_ep_pct) into v_people, v_ss from s;
  v_ss := erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'salary', extract(year from f)::int, v_ss);
  return jsonb_build_object('month', f, 'to', t, 'units', coalesce(v_units, 0), 'hours', coalesce(v_used, 0), 'norm_units', round(coalesce(v_units * v_used / nullif(v_std, 0), 0), 2), 'over', round(v_over, 2), 'per_unit', (k->>'bonus_per_unit')::numeric,
    'amount', v_amount, 'ss_pct', v_ss, 'with_ss', round(v_amount * (1 + v_ss / 100), 2), 'hours_source', case when v_payroll then 'payroll' else 'reports' end, 'people', coalesce(v_people, '[]'));
end $$;

-- El plus de un empleado en la nómina de un mes
create or replace function erp.employee_productivity_bonus(p_employee uuid, p_period date)
returns numeric language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_company uuid;
begin
  select w.company_id into v_company from erp.workforce_people w join erp.capacity_settings s on s.company_id = w.company_id and s.bonus_per_unit > 0 where w.employee_id = p_employee;
  if v_company is null or not erp.can_read(v_company) or not exists (select 1 from erp.production_reports r where r.company_id = v_company and r.report_date between date_trunc('month', p_period)::date and p_period) then return 0; end if;
  return coalesce((select (x->>'amount')::numeric from jsonb_array_elements(erp.productivity_bonus(v_company, p_period)->'people') x where (x->>'employee_id')::uuid = p_employee), 0);
end $$;
revoke all on function erp.capacity_balance(uuid, date), erp.capacity_options(uuid, date, jsonb), erp.productivity_bonus(uuid, date, date), erp.employee_productivity_bonus(uuid, date) from public, anon;
grant execute on function erp.capacity_balance(uuid, date), erp.capacity_options(uuid, date, jsonb), erp.productivity_bonus(uuid, date, date), erp.employee_productivity_bonus(uuid, date) to authenticated;

-- ---------------------------------------------------------------------
-- 7) Guardar la plantilla, los días que alguien no está, las normas y los parámetros
-- ---------------------------------------------------------------------
-- p = {company_id, employee_id | staff_id, post, hours_day, hour_wage, start_date, end_date}
create or replace function erp.save_workforce_person(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_emp uuid := nullif(p->>'employee_id', '')::uuid; v_staff uuid := nullif(p->>'staff_id', '')::uuid; v_post text := btrim(coalesce(p->>'post', '')); v_id uuid;
  v_hours numeric := coalesce(nullif(p->>'hours_day', '')::numeric, 8); v_wage numeric := coalesce(nullif(p->>'hour_wage', '')::numeric, 0); v_from date := nullif(p->>'start_date', '')::date; v_to date := nullif(p->>'end_date', '')::date;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if num_nonnulls(v_emp, v_staff) <> 1 or not (exists (select 1 from erp.employees where id = v_emp and company_id = v_company) or exists (select 1 from erp.service_staff where id = v_staff and company_id = v_company)) then raise exception 'Choose the person'; end if;
  if length(v_post) not between 1 and 60 then raise exception 'Write the post'; end if;
  if v_hours <= 0 or v_hours > 12 or v_wage < 0 then raise exception 'Check the hours per day (up to 12) and the hourly wage'; end if;
  if v_to < v_from then raise exception 'The end date is before the start date'; end if;
  select id into v_id from erp.workforce_people where company_id = v_company and (employee_id = v_emp or staff_id = v_staff);
  if v_id is null then insert into erp.workforce_people (company_id, employee_id, staff_id, post, hours_day, hour_wage, start_date, end_date) values (v_company, v_emp, v_staff, v_post, v_hours, v_wage, v_from, v_to) returning id into v_id;
  else update erp.workforce_people set post = v_post, hours_day = v_hours, hour_wage = v_wage, start_date = v_from, end_date = v_to where id = v_id; end if;
  return jsonb_build_object('id', v_id);
end $$;

create or replace function erp.delete_workforce_person(p_person uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
begin
  if not exists (select 1 from erp.workforce_people w where w.id = p_person and erp.can_write(w.company_id)) then raise exception 'Person not found (or no permission)'; end if;
  delete from erp.workforce_people where id = p_person;
end $$;

-- p = {company_id, person_id, from, to, reason}. reason: sick, holiday o leave; vacío: vuelve a estar disponible. known_on: por
-- defecto, una baja se sabe el día que empieza; lo demás, desde siempre
create or replace function erp.save_availability(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_person uuid := nullif(p->>'person_id', '')::uuid; v_from date := nullif(p->>'from', '')::date; v_to date := coalesce(nullif(p->>'to', '')::date, nullif(p->>'from', '')::date); v_reason text := nullif(btrim(p->>'reason'), ''); n int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if not exists (select 1 from erp.workforce_people where id = v_person and company_id = v_company) then raise exception 'Choose the person'; end if;
  if v_from is null then raise exception 'Choose the day'; end if;
  if v_to < v_from then raise exception 'The end date is before the start date'; end if;
  if v_to - v_from > 366 then raise exception 'An absence cannot be longer than a year: split it'; end if;
  if v_reason not in ('sick', 'holiday', 'leave') then raise exception 'Choose the reason: sick leave, holidays or leave'; end if;
  delete from erp.workforce_availability where person_id = v_person and day between v_from and v_to; get diagnostics n = row_count;
  if v_reason is null then
    if n = 0 then raise exception 'There is no absence on those days'; end if;
    return jsonb_build_object('days', n, 'reason', null);
  end if;
  insert into erp.workforce_availability (person_id, day, company_id, available, reason, known_on)
  select v_person, g::date, v_company, false, v_reason, coalesce(nullif(p->>'known_on', '')::date, case when v_reason = 'sick' then v_from end) from generate_series(v_from::timestamp, v_to::timestamp, interval '1 day') g;
  get diagnostics n = row_count;
  return jsonb_build_object('days', n, 'reason', v_reason);
end $$;

-- p = {company_id, post, product_id, units_per_hour}
create or replace function erp.save_productivity_norm(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_post text := btrim(coalesce(p->>'post', '')); v_product uuid := nullif(p->>'product_id', '')::uuid; v_units numeric := nullif(p->>'units_per_hour', '')::numeric; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if length(v_post) not between 1 and 60 then raise exception 'Write the post'; end if;
  if v_product is not null and not exists (select 1 from erp.cost_products where id = v_product and company_id = v_company) then raise exception 'This product is not of this company'; end if;
  if v_units is null or v_units <= 0 then raise exception 'The norm must be greater than zero'; end if;
  insert into erp.productivity_norms (company_id, post, product_id, units_per_hour) values (v_company, v_post, v_product, v_units)
  on conflict (company_id, post, product_id) do update set units_per_hour = excluded.units_per_hour returning id into v_id;
  return jsonb_build_object('id', v_id);
end $$;

create or replace function erp.delete_productivity_norm(p_norm uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
begin
  if not exists (select 1 from erp.productivity_norms n where n.id = p_norm and erp.can_write(n.company_id)) then raise exception 'Norm not found (or no permission)'; end if;
  delete from erp.productivity_norms where id = p_norm;
end $$;

create or replace function erp.save_capacity_settings(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; k jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  k := erp.capacity_settings_of(v_company, p - 'company_id');
  insert into erp.capacity_settings (company_id) values (v_company) on conflict do nothing;
  update erp.capacity_settings s set overtime_pct = r.overtime_pct, overtime_cap = r.overtime_cap, overtime_warn = r.overtime_warn, rest_hours = r.rest_hours, ss_pct = r.ss_pct, severance_days = r.severance_days,
    training_days = r.training_days, temp_wage = r.temp_wage, bonus_per_unit = r.bonus_per_unit from jsonb_populate_record(null::erp.capacity_settings, k) r where s.company_id = v_company;
  return k;
end $$;

-- Lo que necesitan las pantallas de normas y de plantilla. p_month: el mes de los días que alguien no está
create or replace function erp.capacity_setup(p_company uuid, p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date; t date; v_engine text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  f := date_trunc('month', coalesce(p_month, erp.flash_default_date(p_company)))::date; t := (f + interval '1 month')::date - 1; v_engine := erp.flash_engine_of(p_company, extract(year from f)::int);
  return jsonb_build_object('month', f, 'engine', v_engine, 'default_date', erp.flash_default_date(p_company), 'settings', erp.capacity_settings_of(p_company),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'employee_id', w.employee_id, 'staff_id', w.staff_id, 'name', coalesce(e.name, s.name), 'post', w.post, 'hours_day', w.hours_day, 'hour_wage', w.hour_wage, 'start_date', w.start_date, 'end_date', w.end_date,
        'overtime', q.overtime, 'days', q.days,
        'absences', (select coalesce(jsonb_agg(jsonb_build_object('from', z.a, 'to', z.b, 'reason', z.reason, 'days', z.n) order by z.a), '[]')
          from (select min(y.day) as a, max(y.day) as b, y.reason, count(*) as n from (select a.day, a.reason, a.day - (row_number() over (partition by a.reason order by a.day))::int as g from erp.workforce_availability a
                where a.person_id = w.id and not a.available and a.day between f and t) y group by y.g, y.reason) z)) order by w.post, coalesce(e.name, s.name)), '[]')
      from erp.workforce_people w left join erp.employees e on e.id = w.employee_id left join erp.service_staff s on s.id = w.staff_id left join erp.capacity_people(p_company, f, t, t) q on q.id = w.id where w.company_id = p_company),
    'candidates', (select coalesce(jsonb_agg(jsonb_build_object('kind', q.kind, 'id', q.id, 'name', q.name, 'post', q.post) order by q.name), '[]') from (
      select 'employee' as kind, e.id, e.name, null::text as post from erp.employees e where e.company_id = p_company and v_engine <> 'services' and coalesce(e.end_date, t) >= f and not exists (select 1 from erp.workforce_people w where w.employee_id = e.id)
      union all select 'staff', s.id, s.name, s.grade from erp.service_staff s where s.company_id = p_company and v_engine = 'services' and coalesce(s.end_date, t) >= f and not exists (select 1 from erp.workforce_people w where w.staff_id = s.id)) q),
    'norms', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'post', n.post, 'product_id', n.product_id, 'product', c.name, 'product_en', c.name_en, 'units_per_hour', n.units_per_hour) order by n.post, c.sort nulls first), '[]')
      from erp.productivity_norms n left join erp.cost_products c on c.id = n.product_id where n.company_id = p_company),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code), '[]') from erp.cost_products c where c.company_id = p_company),
    'posts', (select coalesce(jsonb_object_agg(q.code, jsonb_build_object('name', q.name, 'name_en', q.name_en)), '{}') from (select distinct on (r.code) r.code, r.name, r.name_en from erp.rate_cards r where r.company_id = p_company order by r.code, r.valid_from desc) q));
end $$;
revoke all on function erp.save_workforce_person(jsonb), erp.delete_workforce_person(uuid), erp.save_availability(jsonb), erp.save_productivity_norm(jsonb), erp.delete_productivity_norm(uuid), erp.save_capacity_settings(jsonb), erp.capacity_setup(uuid, date) from public, anon;
grant execute on function erp.save_workforce_person(jsonb), erp.delete_workforce_person(uuid), erp.save_availability(jsonb), erp.save_productivity_norm(jsonb), erp.delete_productivity_norm(uuid), erp.save_capacity_settings(jsonb), erp.capacity_setup(uuid, date) to authenticated;

-- ---------------------------------------------------------------------
-- 8) La nómina: el plus y los tipos provisionales
-- ---------------------------------------------------------------------
-- De qué año salen los tipos: los suyos si están; si no, los que diga el convenio de la empresa; si no, ninguno (y la nómina avisa)
create or replace function erp.payroll_rates_year(p_company uuid, p_year int, p_kind text)
returns int language sql stable security definer set search_path = erp, public as $$
  select case when case p_kind when 'irpf' then exists (select 1 from erp.irpf_params where year = p_year) else exists (select 1 from erp.ss_limits where year = p_year) end then p_year
              else coalesce((select a.rates_year from erp.labor_agreements a where a.company_id = p_company and a.year = p_year and erp.can_read(p_company)), p_year) end;
$$;
revoke all on function erp.payroll_rates_year(uuid, int, text) from public, anon;
grant execute on function erp.payroll_rates_year(uuid, int, text) to authenticated;

-- v0.78.0 + el plus de productividad y los tipos provisionales
CREATE OR REPLACE FUNCTION erp.payslip_core(p_employee uuid, p_period date, p_fixed boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
declare
  e        erp.employees;
  lim      erp.ss_limits;
  ag       erp.labor_agreements;
  gr       erp.agreement_groups;
  r        record;
  v_year   int := extract(year from p_period)::int;
  v_month  int := extract(month from p_period)::int;
  v_extras int;
  v_prorated boolean;
  v_extra_base numeric;
  v_prorr  numeric;
  v_fixed  numeric;     -- devengos fijos del mes (sin prorrata ni horas extra)
  v_contrib numeric;    -- lo que cotiza de los devengos fijos
  v_taxable numeric;    -- lo que tributa de los devengos (sin la paga extra que se paga)
  v_salary numeric;
  v_rem    numeric;
  v_cc     numeric;
  v_cp     numeric;
  v_min    numeric;
  v_rates  int;         -- v1.0.0 · el año del que salen los tipos (provisional si no es el suyo)
  v_bon    numeric := 0; -- v1.0.0 · plus de productividad
  v_ot     numeric := 0; v_ot_fm numeric := 0; v_ot_h numeric := 0; v_ot_fm_h numeric := 0;
  v_trien  int := 0; v_senior numeric := 0;
  v_acc    numeric := 0;
  v_paid   numeric := 0;
  v_prev   numeric;
  v_n      int;
  v_ee     numeric := 0; v_er numeric := 0; v_det jsonb := '[]'; v_amt_e numeric; v_amt_r numeric; v_b numeric;
  v_warn   jsonb := '[]';
  v_lines  jsonb := '[]';
  v_emp_lines jsonb;
  v_pay_month boolean;
  b        record;
  -- atributos de los conceptos salariales normales: salarial, cotiza, tributa
  k_sal    constant jsonb := '{"salary_kind": "salary", "contributes": true, "tax": "taxable", "variable": false}';
begin
  select * into e from erp.employees where id = p_employee;
  v_rates := erp.payroll_rates_year(e.company_id, v_year, 'ss');
  select * into lim from erp.ss_limits where year = v_rates;
  if lim.year is null then raise exception 'There are no contribution rates for %: they are published each year (Orden de cotización)', v_year; end if;

  if e.agreement_group is null then
    v_extras := e.extra_payments; v_prorated := e.extra_prorated; v_extra_base := e.monthly_salary;
    v_fixed := e.monthly_salary; v_contrib := e.monthly_salary; v_taxable := e.monthly_salary; v_min := lim.min_base;
    v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'salary', 'amount', e.monthly_salary, 'unit', 'month') || k_sal);
  else
    select * into ag from erp.labor_agreements where company_id = e.company_id and year = v_year;
    if ag.id is null then raise exception 'There is no labour agreement for %: without the year''s agreement the payroll is not calculated', v_year; end if;
    select * into gr from erp.agreement_groups where agreement_id = ag.id and code = e.agreement_group;
    if gr.code is null then raise exception 'The group % is not in the % agreement', e.agreement_group, v_year; end if;
    v_extras := ag.extra_payments; v_prorated := ag.extra_prorated;
    v_trien := floor(extract(year from age(p_period, coalesce(e.seniority_date, e.hire_date))) / ag.seniority_years)::int;
    v_senior := v_trien * ag.seniority_amount;
    v_extra_base := gr.base_salary + case when ag.extra_with_seniority then v_senior else 0 end;
    v_fixed := gr.base_salary + v_senior; v_contrib := v_fixed; v_taxable := v_fixed;
    -- v0.78.0 · salario por días: «30 × 46,667» (el importe del mes es el mismo)
    v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'base_salary', 'name', gr.name, 'name_en', gr.name_en,
                                              'amount', gr.base_salary, 'unit', gr.salary_unit)
                           || case when gr.salary_unit = 'day' then jsonb_build_object('qty', 30, 'price', round(gr.base_salary / 30, 3)) else '{}' end
                           || k_sal);
    if v_senior <> 0 then
      v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'seniority', 'qty', v_trien, 'price', ag.seniority_amount,
                                                'amount', v_senior, 'unit', 'unit') || k_sal);
    end if;
    for b in select * from erp.agreement_bonuses where agreement_id = ag.id and amount <> 0 order by sort loop
      v_fixed := v_fixed + b.amount;
      if b.contributes then v_contrib := v_contrib + b.amount; end if;
      if b.tax = 'taxable' then v_taxable := v_taxable + b.amount; end if;
      v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'bonus', 'code', b.code, 'name', b.name, 'name_en', b.name_en,
                                               'contributes', b.contributes, 'amount', b.amount, 'salary_kind', b.salary_kind, 'tax', b.tax,
                                               'unit', b.unit, 'variable', b.variable);
    end loop;
    select coalesce(min(min_base), lim.min_base) into v_min from erp.ss_group_bases where year = v_rates and ss_group = gr.ss_group;
    if not p_fixed then
      select coalesce(sum(h.extra_hours) filter (where h.overtime_kind = 'ordinary'), 0),
             coalesce(sum(h.extra_hours) filter (where h.overtime_kind = 'force_majeure'), 0)
        into v_ot_h, v_ot_fm_h
      from erp.payroll_hours h where h.employee_id = e.id and h.period = p_period;
      v_ot := round(v_ot_h * ag.overtime_price, 2); v_ot_fm := round(v_ot_fm_h * ag.overtime_price, 2);
    end if;
  end if;

  -- v1.0.0 · el plus de productividad del mes: salario que cotiza y tributa. No entra en la previsión del año: es variable
  if not p_fixed then
    v_bon := erp.employee_productivity_bonus(e.id, p_period);
    if v_bon <> 0 then
      v_fixed := v_fixed + v_bon; v_contrib := v_contrib + v_bon; v_taxable := v_taxable + v_bon;
      v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'productivity_bonus', 'amount', v_bon, 'salary_kind', 'salary', 'contributes', true,
                                               'tax', 'taxable', 'unit', 'unit', 'variable', true);
    end if;
  end if;

  v_prorr := round(v_extra_base * v_extras / 12, 2);
  v_pay_month := v_extras > 0 and v_month % (12 / greatest(v_extras, 1)) = 0;
  if v_prorated then
    v_salary := v_fixed + v_prorr;
    v_taxable := v_taxable + v_prorr;
    if v_prorr <> 0 then
      v_lines := v_lines || (jsonb_build_object('section', 'earning', 'concept', 'extra_prorata', 'qty', v_extras, 'base', v_extra_base,
                                                'amount', v_prorr, 'unit', 'month') || k_sal);
    end if;
  else
    v_salary := v_fixed;
    if v_extras > 0 then
      select coalesce(sum(s.extra_accrual), 0), count(*) into v_prev, v_n
      from erp.payslips s join erp.payroll_runs pr on pr.id = s.run_id
      where s.employee_id = e.id and pr.status = 'posted' and pr.period < p_period
        and pr.period > (select coalesce(max(pr2.period), '1900-01-01') from erp.payslips s2 join erp.payroll_runs pr2 on pr2.id = s2.run_id
                         where s2.employee_id = e.id and pr2.status = 'posted' and pr2.period < p_period and s2.extra_paid > 0);
      v_acc := v_prorr;
      if v_pay_month then
        v_acc := round(v_extra_base * v_extras / 12 * (v_n + 1), 2) - v_prev;
        v_paid := v_prev + v_acc;
      end if;
      v_lines := v_lines || (jsonb_build_object('section', 'accrual', 'concept', 'extra_accrual', 'qty', v_extras, 'base', v_extra_base,
                                                'amount', v_acc, 'unit', 'month') || k_sal);
      if v_paid <> 0 then
        v_lines := v_lines || (jsonb_build_object('section', 'extra_paid', 'concept', 'extra_paid', 'amount', v_paid) || k_sal);
      end if;
    end if;
  end if;
  if v_ot <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'overtime', 'qty', v_ot_h, 'price', ag.overtime_price, 'amount', v_ot,
                                             'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'unit', 'hour', 'variable', true);
  end if;
  if v_ot_fm <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'earning', 'concept', 'overtime_force_majeure', 'qty', v_ot_fm_h, 'price', ag.overtime_price,
                                             'amount', v_ot_fm, 'salary_kind', 'salary', 'contributes', true, 'tax', 'taxable', 'unit', 'hour', 'variable', true);
  end if;
  v_salary := v_salary + v_ot + v_ot_fm;
  v_taxable := v_taxable + v_ot + v_ot_fm;

  v_rem := v_contrib + v_prorr;
  v_cc := least(v_rem, lim.max_base);
  if e.hire_date > date_trunc('month', p_period)::date or (e.end_date is not null and e.end_date < p_period) then
    v_warn := v_warn || jsonb_build_object('code', 'partial_month');
  end if;
  if v_cc < v_min then
    if e.agreement_group is null then
      v_warn := v_warn || jsonb_build_object('code', 'below_min_base', 'min_base', v_min);
    else
      v_warn := v_warn || jsonb_build_object('code', 'raised_to_min_base', 'min_base', v_min, 'base', v_cc);
      v_cc := v_min;
    end if;
  end if;
  if v_rates <> v_year then v_warn := v_warn || jsonb_build_object('code', 'provisional_rates', 'year', v_rates); end if;
  if v_rem > lim.max_base and e.agreement_group is not null then v_warn := v_warn || jsonb_build_object('code', 'capped', 'max_base', lim.max_base); end if;
  v_cp := least(v_cc + v_ot + v_ot_fm, lim.max_base);
  v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'cc_base', 'amount', v_cc)
                     || jsonb_build_object('section', 'base', 'concept', 'cp_base', 'amount', v_cp);
  if v_ot + v_ot_fm <> 0 then
    v_lines := v_lines || jsonb_build_object('section', 'base', 'concept', 'overtime_base', 'amount', v_ot + v_ot_fm);
  end if;

  for r in select * from erp.ss_rates s where s.year = v_rates and s.concept not like 'overtime%'
           and s.concept <> case e.contract_type when 'indefinite' then 'unemployment_temporary' else 'unemployment_indefinite' end
           order by s.sort loop
    v_b := case r.concept
      when 'solidarity_1' then greatest(least(v_rem + v_ot + v_ot_fm, lim.solidarity_1) - lim.max_base, 0)
      when 'solidarity_2' then greatest(least(v_rem + v_ot + v_ot_fm, lim.solidarity_2) - lim.solidarity_1, 0)
      when 'solidarity_3' then greatest(v_rem + v_ot + v_ot_fm - lim.solidarity_2, 0)
      when 'common' then v_cc
      when 'mei' then v_cc
      else v_cp end;
    if v_b = 0 then continue; end if;
    v_amt_r := round(v_b * r.employer_pct / 100, 2); v_amt_e := round(v_b * r.employee_pct / 100, 2);
    v_er := v_er + v_amt_r; v_ee := v_ee + v_amt_e;
    v_det := v_det || jsonb_build_object('concept', r.concept, 'name', r.name, 'name_en', r.name_en, 'base', v_b,
                                         'employer_pct', r.employer_pct, 'employee_pct', r.employee_pct, 'employer', v_amt_r, 'employee', v_amt_e);
  end loop;
  v_amt_r := round(v_cp * e.at_ep_pct / 100, 2); v_er := v_er + v_amt_r;
  v_det := v_det || jsonb_build_object('concept', 'at_ep', 'name', 'Accidentes de trabajo y enfermedades profesionales', 'name_en', 'Work accidents and occupational diseases',
                                       'base', v_cp, 'employer_pct', e.at_ep_pct, 'employee_pct', 0, 'employer', v_amt_r, 'employee', 0);
  for r in select * from erp.ss_rates s where s.year = v_rates and s.concept like 'overtime%' order by s.sort loop
    v_b := case r.concept when 'overtime' then v_ot else v_ot_fm end;
    if v_b = 0 then continue; end if;
    v_amt_r := round(v_b * r.employer_pct / 100, 2); v_amt_e := round(v_b * r.employee_pct / 100, 2);
    v_er := v_er + v_amt_r; v_ee := v_ee + v_amt_e;
    v_det := v_det || jsonb_build_object('concept', r.concept, 'name', r.name, 'name_en', r.name_en, 'base', v_b,
                                         'employer_pct', r.employer_pct, 'employee_pct', r.employee_pct, 'employer', v_amt_r, 'employee', v_amt_e);
  end loop;
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'employee', 'concept', d->>'concept', 'name', d->>'name', 'name_en', d->>'name_en',
           'base', (d->>'base')::numeric, 'pct', (d->>'employee_pct')::numeric, 'amount', (d->>'employee')::numeric) order by o), '[]')
    into v_lines
  from jsonb_array_elements(v_det) with ordinality x(d, o) where (d->>'employee')::numeric <> 0;
  select coalesce(jsonb_agg(jsonb_build_object('section', 'employer', 'concept', d->>'concept', 'name', d->>'name', 'name_en', d->>'name_en',
           'base', (d->>'base')::numeric, 'pct', (d->>'employer_pct')::numeric, 'amount', (d->>'employer')::numeric) order by o), '[]')
    into v_emp_lines
  from jsonb_array_elements(v_det) with ordinality x(d, o) where (d->>'employer')::numeric <> 0;

  return jsonb_build_object('salary', v_salary, 'extra_accrual', v_acc, 'extra_paid', v_paid, 'ss_base', v_cc,
    'cc_base', v_cc, 'cp_base', v_cp, 'overtime', v_ot + v_ot_fm, 'gross', v_salary + v_acc, 'employer_cost', v_salary + v_acc + v_er,
    'ss_employee', v_ee, 'ss_employer', v_er, 'ss_detail', v_det, 'warnings', v_warn, 'lines', v_lines, 'employer_lines', v_emp_lines,
    'taxable', v_taxable, 'irpf_base', v_taxable + v_paid, 'extra_base', v_extra_base, 'extras', v_extras, 'prorated', v_prorated,
    'agreement_group', e.agreement_group, 'ss_group', gr.ss_group, 'trienios', v_trien, 'min_base', v_min);
end $function$
;

CREATE OR REPLACE FUNCTION erp.irpf_compute(e erp.employees, p_period date, c jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare
  pr       erp.irpf_params;
  op       erp.irpf_openings;
  f        jsonb;
  v_year   int := extract(year from p_period)::int;
  v_month  int := extract(month from p_period)::int;
  v_pg numeric; v_ps numeric; v_pi numeric; v_pn int;   -- nóminas contabilizadas del año antes de este mes
  v_last   record;
  v_acc_g numeric; v_acc_s numeric; v_acc_i numeric; v_acc_n int;
  v_cur_g numeric := (c->>'irpf_base')::numeric; v_cur_s numeric := (c->>'ss_employee')::numeric;
  v_rest int; v_extra_fc numeric := 0; v_fut numeric; v_retrib numeric; v_ss numeric;
  q jsonb; v_gen numeric; v_pct numeric; v_mode text; v_prev_pct numeric; v_prev_quota numeric; v_prev_src text;
  v_left numeric; v_total int; v_avg_g numeric; v_avg_s numeric; m int;
begin
  select * into pr from erp.irpf_params where year = erp.payroll_rates_year(e.company_id, v_year, 'irpf');   -- v1.0.0
  if pr.year is null then
    raise exception 'There are no IRPF parameters for %: the withholding procedure changes each year and is not assumed', v_year;
  end if;
  select coalesce(sum(s.irpf_base), 0), coalesce(sum(s.ss_employee), 0), coalesce(sum(s.irpf), 0), count(*)
    into v_pg, v_ps, v_pi, v_pn
  from erp.payslips s join erp.payroll_runs r on r.id = s.run_id
  where s.employee_id = e.id and r.status = 'posted' and r.period < p_period and extract(year from r.period) = v_year;
  select s.irpf_pct, s.irpf_quota, s.irpf_auto into v_last
  from erp.payslips s join erp.payroll_runs r on r.id = s.run_id
  where s.employee_id = e.id and r.status = 'posted' and r.period < p_period and extract(year from r.period) = v_year
  order by r.period desc limit 1;
  select * into op from erp.irpf_openings where employee_id = e.id and year = v_year;
  v_acc_g := coalesce(op.gross, 0) + v_pg; v_acc_s := coalesce(op.ss, 0) + v_ps; v_acc_i := coalesce(op.irpf, 0) + v_pi;
  v_acc_n := coalesce(op.months, 0) + v_pn;

  -- previsión de los meses que faltan: el «mes normal» (sin horas extra) y, si las pagas no se prorratean, las que quedan
  f := erp.payslip_core(e.id, p_period, true);
  v_rest := erp.irpf_active_months(e.hire_date, e.end_date, v_year, v_month + 1, 12);
  if not (f->>'prorated')::boolean and (f->>'extras')::int > 0 then
    for m in v_month + 1..12 loop
      if m % (12 / (f->>'extras')::int) = 0 and erp.irpf_active_months(e.hire_date, e.end_date, v_year, m, m) = 1 then
        v_extra_fc := v_extra_fc + (f->>'extra_base')::numeric;
      end if;
    end loop;
  end if;
  v_fut := v_rest * (f->>'taxable')::numeric + v_extra_fc;
  v_retrib := v_acc_g + v_cur_g + v_fut;
  v_ss := v_acc_s + v_cur_s + v_rest * (f->>'ss_employee')::numeric;
  q := erp.irpf_quota(pr, e, v_retrib, v_ss);
  v_gen := erp.irpf_general_pct(pr, e, q);

  -- ¿de dónde venía el tipo? de la última nómina del año o de los acumulados de partida
  if v_last.irpf_pct is not null then
    v_prev_pct := v_last.irpf_pct; v_prev_quota := case when v_last.irpf_auto then v_last.irpf_quota end; v_prev_src := 'payslip';
  elsif op.employee_id is not null then
    -- la previsión que se hizo entonces: la media de esos meses para todo el año
    v_total := erp.irpf_active_months(e.hire_date, e.end_date, v_year, 1, 12);
    v_avg_g := round(op.gross / op.months, 2); v_avg_s := round(op.ss / op.months, 2);
    v_prev_pct := op.irpf_pct; v_prev_src := 'opening';
    v_prev_quota := (erp.irpf_quota(pr, e, op.gross + v_avg_g * greatest(v_total - op.months, 0),
                                    op.ss + v_avg_s * greatest(v_total - op.months, 0))->>'quota')::numeric;
  end if;

  v_left := v_cur_g + v_fut;   -- lo que falta por cobrar (este mes y los que quedan)
  if v_prev_src is null then
    v_pct := v_gen; v_mode := 'general';
  elsif v_prev_quota is not null and v_prev_quota = (q->>'quota')::numeric then
    v_pct := v_prev_pct; v_mode := 'kept';                       -- la cuota del año no cambia: se mantiene el tipo
  else
    v_pct := case when v_left > 0 then trunc(((q->>'quota')::numeric - v_acc_i) / v_left * 100, 2) else 0 end;
    v_pct := greatest(v_pct, 0);   -- art. 87: lo retenido no se devuelve
    -- v0.79.0 · AF-89: al regularizar también rige el tipo mínimo (art. 86.2 RIRPF), como en el primer cálculo
    --   (irpf_general_pct): solo si las retribuciones pasan del límite excluyente (AF-91 no se toca)
    if not (q->>'below_limit')::boolean then
      v_pct := greatest(v_pct, case when e.special_relation then pr.min_pct_special when e.short_contract then pr.min_pct_short else 0 end);
    end if;
    v_pct := least(v_pct, pr.max_pct); v_mode := 'regularized';
  end if;

  return q || jsonb_build_object('year', v_year, 'rates_year', pr.year, 'month', v_month, 'legal_reference', pr.legal_reference,
    'situation', e.family_situation, 'descendants', e.descendants, 'short_contract', e.short_contract, 'special_relation', e.special_relation,
    'accumulated', jsonb_build_object('months', v_acc_n, 'gross', v_acc_g, 'ss', v_acc_s, 'irpf', v_acc_i,
                                      'opening_months', coalesce(op.months, 0), 'payslips', v_pn),
    'current', jsonb_build_object('gross', v_cur_g, 'ss', v_cur_s),
    'forecast', jsonb_build_object('months', v_rest, 'monthly_gross', (f->>'taxable')::numeric, 'monthly_ss', (f->>'ss_employee')::numeric,
                                   'extras', v_extra_fc, 'gross', v_fut, 'ss', v_rest * (f->>'ss_employee')::numeric),
    'general_pct', v_gen, 'min_pct', case when e.special_relation then pr.min_pct_special when e.short_contract then pr.min_pct_short else 0 end,
    'max_pct', pr.max_pct, 'raw_pct', case when (q->>'retrib')::numeric > 0 then round((q->>'quota')::numeric / (q->>'retrib')::numeric * 100, 4) end,
    'previous', case when v_prev_src is null then null else jsonb_build_object('source', v_prev_src, 'pct', v_prev_pct, 'quota', v_prev_quota) end,
    'mode', v_mode, 'left', v_left, 'retained', v_acc_i,
    'reg_raw_pct', case when v_mode = 'regularized' and v_left > 0 then round(((q->>'quota')::numeric - v_acc_i) / v_left * 100, 4) end,
    'pct', v_pct, 'month_base', v_cur_g, 'irpf', round(v_cur_g * v_pct / 100, 2));
end $function$
;

CREATE OR REPLACE FUNCTION erp.irpf_opening_calc(p_employee uuid, p_year integer, p_months integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare e erp.employees; pr erp.irpf_params; f jsonb; q jsonb; v_total int; v_pct numeric;
begin
  select * into e from erp.employees where id = p_employee;
  select * into pr from erp.irpf_params where year = erp.payroll_rates_year(e.company_id, p_year, 'irpf');   -- v1.0.0
  if pr.year is null then raise exception 'There are no IRPF parameters for %: the withholding procedure changes each year and is not assumed', p_year; end if;
  if p_months not between 1 and 11 then raise exception 'The opening months must be between 1 and 11'; end if;
  f := erp.payslip_core(e.id, (make_date(p_year, p_months + 1, 1) + interval '1 month - 1 day')::date, true);
  v_total := erp.irpf_active_months(e.hire_date, e.end_date, p_year, 1, 12);
  q := erp.irpf_quota(pr, e, v_total * (f->>'taxable')::numeric, v_total * (f->>'ss_employee')::numeric);
  v_pct := erp.irpf_general_pct(pr, e, q);
  return jsonb_build_object('months', p_months, 'gross', p_months * (f->>'taxable')::numeric, 'ss', p_months * (f->>'ss_employee')::numeric,
    'irpf', p_months * round((f->>'taxable')::numeric * v_pct / 100, 2), 'irpf_pct', v_pct);
end $function$
;

-- ---------------------------------------------------------------------
-- 9) El concurso del caso Salsas (era la v0.98.1): el cliente cuyo saldo a 31-12-2026 se acerca más a 15.000 €
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.fin4_case_stage(e uuid, p_stage integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f erp.invoices; v uuid; q int;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if p_stage = 1 then
    -- 56. Se cobra una factura que estaba pendiente (si no, el banco no llega) y se paga el seguro de 2027, entero a gasto: el error
    select i.* into f from erp.invoices i where i.company_id = e and i.invoice_no = 'F-2026-0002';
    perform erp.case_payment(e, 'collection', f.partner_id, '2026-12-15', f.id);
    perform erp.case_entry(e, '2026-12-28', 'Seguro de la fábrica de 2027 · cargado entero a gasto de 2026', '[["62500001", 2400, 0], ["57200001", 0, 2400]]');
    perform erp.case_mark(e, 56);
  elsif p_stage = 2 then
    -- Los pasos de cierre que quedaban: 42, 48, 49 y 55
    perform erp.post_depreciation(e, '2026-12-31');                                       perform erp.case_mark(e, 49);
    perform erp.loan_year_end(e, '2026-12-31');                                           perform erp.case_mark(e, 48);
    perform erp.fa_year_end(jsonb_build_object('company_id', e, 'date', '2026-12-31', 'values', jsonb_build_array(
      jsonb_build_object('asset_id', (select x.id from erp.financial_assets x where x.company_id = e and x.code = 'ACC-01'), 'unit_price', 10.80),
      jsonb_build_object('asset_id', (select x.id from erp.financial_assets x where x.company_id = e and x.code = 'PART-01'), 'recoverable', 2600))));
    perform erp.case_mark(e, 42);
    perform erp.fx_year_end(e, '2026-12-31', '{"USD": 1.08}');                            perform erp.case_mark(e, 55);
    -- 57. Lo que ajusta: el concurso de un cliente mediano: el que debe lo más cercano a 15.000 € (v1.0.0; antes, el que más debía) · 58. Lo que solo se cuenta: el incendio
    select i.partner_id into v from erp.open_items(e, '2026-12-31') i where i.invoice_type = 'sale' group by i.partner_id order by abs(sum(i.pending) - 15000), sum(i.pending) limit 1;
    perform erp.register_subsequent_event(jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-02-15', 'kind', 'adjusts',
      'description', 'Un cliente entra en concurso de acreedores', 'partner_id', v,
      'notes', 'Ya no podía pagar en diciembre: la deuda existía el 31-12.'));
    perform erp.case_mark(e, 57);
    perform erp.register_subsequent_event(jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-03-10', 'kind', 'disclosure',
      'description', 'Incendio en el almacén de envases', 'estimated_effect', 15000, 'notes', 'Cubierto en parte por el seguro.'));
  elsif p_stage = 3 then
    -- 59. El impuesto y el cierre de 2026 · 60. La formulación
    for q in 1..4 loop perform erp.post_tax_settlement(e, 'IGIC', 2026, q); end loop;
    perform erp.corporate_tax_post(e, 2026);
    perform erp.close_fiscal_year(e, 2026, true);
    perform erp.case_mark(e, 59);
    perform erp.formulate_accounts(e, 2026, '2027-03-31');
  elsif p_stage = 4 then
    -- 61. El molino durará 6 años y no 10 (y la amortización de enero, ya con la cuota nueva)
    select a.id into v from erp.fixed_assets a where a.company_id = e and a.name = 'Molino';
    perform erp.estimate_change(jsonb_build_object('asset_id', v, 'date', '2027-01-01', 'new_life_months', 72,
      'reason', 'Se desgasta más de lo previsto: durará 6 años en total, y no 10'));
    perform erp.post_depreciation(e, '2027-01-31');
    perform erp.case_mark(e, 61);
    -- 62. El aceite, de precio medio a FIFO
    perform erp.inventory_method_change(e, '2027-01-01', 'fifo', 'Materias primas · de precio medio a FIFO');
    perform erp.case_mark(e, 62);
    -- 63. Pimienta comprada a la empresa del socio por 6.000: vale 5.000
    select partner_id into v from erp.create_partner(e, 'vendor', 'Finca El Socio, S.L. (ficticia)', 'B38211090');
    perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice', 'partner_id', v,
      'invoice_date', '2027-02-05', 'external_document_no', 'FES-2027-001', 'description', 'Pimienta · 1.000 kg a la empresa del socio',
      'related_party', true, 'relation', 'shareholder_company', 'fair_value', 5000,
      'lines', '[{"account_no": "60100001", "amount": 6000, "tax_code": "IGIC7", "description": "Pimienta · 1.000 kg"}]'::jsonb));
    perform erp.case_mark(e, 63);
    -- 64. El error del seguro, descubierto en abril, y los cuatro meses ya pasados
    v := (erp.prior_period_adjustment(jsonb_build_object('company_id', e, 'kind', 'error', 'affected_year', 2026, 'date', '2027-04-20',
      'description', 'El seguro de 2027 se cargó entero a gasto de 2026', 'account_no', '480', 'amount', 2400, 'tax_rate', 25,
      'release_account_no', '62500001', 'release_start', '2027-01-01', 'release_months', 12))->>'id')::uuid;
    perform erp.prior_period_release(v, '2027-04-30');
    perform erp.case_mark(e, 64);
  end if;
end $function$
;

update erp.case_steps set title = 'Un cliente quiebra después del cierre: ajusta', entry = '694 a 490 · 7.490,00 (con fecha 31-12-2026)',
  why = 'Carretillas Ficticias del Sur entra en concurso el 15 de febrero. Debía 7.490 € de una factura que venció el 1 de noviembre. ¿Ya existía el 31-12? Sí: la deuda estaba ahí y el cliente ya no podía pagarla. Como las cuentas de 2026 aún no están formuladas, el deterioro va a 2026. Si hubiera quebrado el cliente que más debe, la empresa acabaría 2026 con patrimonio negativo.',
  why_en = 'Carretillas Ficticias del Sur files for bankruptcy on 15 February. It owed €7,490 from an invoice due on 1 November. Did it already exist at 31 December? Yes: the debt was there and the customer could no longer pay it. As the 2026 accounts are not formulated yet, the impairment goes to 2026. If the customer that owes the most had gone bankrupt, the company would end 2026 with negative equity.'
where case_key = 'salsas_laurisilva' and n = 57;
update erp.case_steps set entry = '6 y 7 a 129 · 36.805,60',
  why = 'Se liquida el IGIC de los cuatro trimestres, se calcula el Impuesto sobre Sociedades y se cierra el año: 2026 gana 36.805,60 €, ya con el cliente perdido y el impuesto. El deterioro aún no se puede deducir, porque el 31-12 no habían pasado seis meses desde el vencimiento ni había concurso declarado: por eso se paga más ahora y queda un impuesto a recuperar (474).',
  why_en = 'The IGIC of the four quarters is settled, the corporate tax is worked out and the year is closed: 2026 earns €36,805.60, after the lost customer and the tax. The impairment is not deductible yet, because at 31 December six months had not passed since the due date and no bankruptcy had been declared: so more tax is paid now and there is tax to recover (474).'
where case_key = 'salsas_laurisilva' and n = 59;

-- ---------------------------------------------------------------------
-- 10) Los casos
-- ---------------------------------------------------------------------
-- SALSAS, marzo de 2027: seis personas en la fábrica, una de baja desde el 15, y 10 horas extra por persona en el año (interna).
-- Marta y Jorge ya estaban. Entran cuatro personas nuevas y Sara termina su contrato con el año.
create or replace function erp.capacity_case_salsas(e uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare x record; v uuid; n int; m int; a uuid; b uuid; c jsonb; o jsonb; v_g numeric; v_s numeric; v_i numeric; v_center uuid;
begin
  if exists (select 1 from erp.workforce_people where company_id = e) or not exists (select 1 from erp.operating_plan_lines where company_id = e and year = 2027 and month = 3)
     or (select count(*) from erp.employees where company_id = e and name in ('Marta', 'Jorge') and agreement_group is not null and end_date is null) <> 2 then return; end if;
  -- el convenio de 2027: el de 2026, con sus tipos mientras no salgan los del año
  select id into a from erp.labor_agreements where company_id = e and year = 2026;
  if a is null or exists (select 1 from erp.labor_agreements where company_id = e and year = 2027) then return; end if;
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated, extra_with_seniority, overtime_price, rates_year)
  select company_id, 2027, 'Convenio de práctica 2027 (ficticio)', seniority_amount, seniority_years, extra_payments, extra_prorated, extra_with_seniority, overtime_price, 2026 from erp.labor_agreements where id = a returning id into b;
  insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit) select b, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit from erp.agreement_groups where agreement_id = a;
  insert into erp.agreement_bonuses (agreement_id, company_id, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable)
  select b, company_id, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable from erp.agreement_bonuses where agreement_id = a;
  -- la plantilla (ficticia, sin DNI ni IBAN)
  update erp.employees set end_date = '2026-12-31' where company_id = e and name = 'Sara' and contract_type = 'temporary' and end_date is null;
  select coalesce(max(substring(code from '^EMP-(\d+)$')::int), 0) into n from erp.employees where company_id = e;
  insert into erp.employees (company_id, code, name, contract_type, hire_date, monthly_salary, extra_payments, extra_prorated, irpf_pct, at_ep_pct, agreement_group, seniority_date, irpf_auto, family_situation, descendants, descendants_full)
  select e, 'EMP-' || lpad((n + q.o)::text, 4, '0'), q.name, 'indefinite', '2027-01-01', g.base_salary, 2, true, 0, 1.95, q.grp, '2027-01-01', true, 3, q.kids, false
  from (values (1, 'Carmen', 'OF1', 1), (2, 'Nauzet', 'PEON', 0), (3, 'Yaiza', 'PEON', 0), (4, 'Ayoze', 'PEON', 2)) q(o, name, grp, kids) join erp.agreement_groups g on g.agreement_id = b and g.code = q.grp;
  for x in select q.name, q.center, w.id as emp from (values ('Marta', '02'), ('Jorge', '03'), ('Carmen', '04'), ('Nauzet', '01'), ('Yaiza', '01'), ('Ayoze', '02')) q(name, center) join erp.employees w on w.company_id = e and w.name = q.name and w.end_date is null loop
    insert into erp.workforce_people (company_id, employee_id, post, hours_day, hour_wage, start_date) values (e, x.emp, 'Operario de producción', 8, 12, '2027-01-01') returning id into v;
    select id into v_center from erp.cost_centers where company_id = e and code = x.center;
    for m in 1..2 loop   -- las horas de enero y febrero, con 5 extra cada mes
      insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours) values (e, x.emp, (make_date(2027, m, 1) + interval '1 month')::date - 1, v_center, 160, 5) on conflict do nothing;
    end loop;
    if x.name = 'Nauzet' then
      insert into erp.workforce_availability (person_id, day, company_id, available, reason, known_on) select v, g::date, e, false, 'sick', '2027-03-15' from generate_series(timestamp '2027-03-15', timestamp '2027-03-31', interval '1 day') g;
    end if;
  end loop;
  -- lo cobrado y retenido en enero y febrero (con sus horas extra): el punto de partida del IRPF de marzo
  for x in select w.id from erp.employees w where w.company_id = e and w.hire_date <= '2027-01-01' and w.end_date is null and w.irpf_auto loop
    o := erp.irpf_opening_calc(x.id, 2027, 2); v_g := 0; v_s := 0; v_i := 0;
    for m in 1..2 loop
      c := erp.payslip_core(x.id, (make_date(2027, m, 1) + interval '1 month')::date - 1, false);
      v_g := v_g + (c->>'irpf_base')::numeric; v_s := v_s + (c->>'ss_employee')::numeric; v_i := v_i + round((c->>'irpf_base')::numeric * (o->>'irpf_pct')::numeric / 100, 2);
    end loop;
    insert into erp.irpf_openings (employee_id, company_id, year, months, gross, ss, irpf, irpf_pct) values (x.id, e, 2027, 2, v_g, v_s, v_i, (o->>'irpf_pct')::numeric) on conflict (employee_id, year) do nothing;
  end loop;
  -- la norma: 25 cajas por persona y día de 8 horas, es decir, 0,32 horas por caja
  insert into erp.productivity_norms (company_id, post, product_id, units_per_hour) select e, 'Operario de producción', p.id, 3.125 from erp.cost_products p where p.company_id = e and p.code in ('R', 'V') on conflict do nothing;
  insert into erp.capacity_settings (company_id, overtime_pct, ss_pct, severance_days, training_days, bonus_per_unit) values (e, 125, 32, 12, 1, 0.50) on conflict do nothing;
end $$;
revoke all on function erp.capacity_case_salsas(uuid) from public, anon, authenticated;

-- ASESORÍA, febrero de 2026: un júnior de baja del 15 al 28 (interna). La norma: de cada hora de trabajo, 0,75 se pueden facturar
create or replace function erp.capacity_case_mareta(e uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
begin
  if exists (select 1 from erp.workforce_people where company_id = e) then return; end if;
  -- el sueldo por hora: el coste del puesto entre sus horas, sin el 32 % de Seguridad Social
  insert into erp.workforce_people (company_id, staff_id, post, hours_day, hour_wage)
  select e, s.id, s.grade, 8, round(r.monthly_cost / r.monthly_hours / 1.32, 4) from erp.service_staff s cross join lateral erp.rate_at(e, s.grade, date '2026-02-28') r where s.company_id = e;
  insert into erp.productivity_norms (company_id, post, units_per_hour) select distinct e, w.post, 0.75 from erp.workforce_people w where w.company_id = e on conflict do nothing;
  insert into erp.capacity_settings (company_id, ss_pct) values (e, 32) on conflict do nothing;
  insert into erp.workforce_availability (person_id, day, company_id, available, reason, known_on)
  select w.id, g::date, e, false, 'sick', '2026-02-15' from erp.workforce_people w join erp.service_staff s on s.id = w.staff_id and s.code = 'J3' cross join generate_series(timestamp '2026-02-15', timestamp '2026-02-28', interval '1 day') g where w.company_id = e;
end $$;
revoke all on function erp.capacity_case_mareta(uuid) from public, anon, authenticated;

-- El plan diario de un caso (v0.99.0) y, con él, su plantilla
-- Las horas de la asesoría, siempre en los mismos días: antes el reparto dependía del orden en que salían las filas
CREATE OR REPLACE FUNCTION erp.advisory_case_month(e uuid, m integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
  select jsonb_agg(q.v order by q.v->>0, (q.v->>3)::numeric desc) into v_rows from (   -- v1.0.0 · en orden: el reparto por días sale igual en todas las cargas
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
end $function$
;

CREATE OR REPLACE FUNCTION erp.flash_case_fill(p_company uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case text; x record; v_id uuid;
begin
  select case_key into v_case from erp.companies where id = p_company;
  if v_case is null or exists (select 1 from erp.case_loads l where l.company_id = p_company and l.next_month <= l.last_month) then return false; end if;
  if v_case = 'salsas_laurisilva' then perform erp.flash_case_salsas(p_company); perform erp.capacity_case_salsas(p_company);   -- v1.0.0
    return exists (select 1 from erp.operating_plan_lines where company_id = p_company and year = 2027 and month = 3); end if;
  if v_case = 'mareta_alta' then perform erp.capacity_case_mareta(p_company); end if;   -- v1.0.0
  if exists (select 1 from erp.budget_models where company_id = p_company and year = 2026) then return true; end if;
  select * into x from erp.flash_case_plan(v_case);
  if x.engine is null then return false; end if;
  insert into erp.budget_models (company_id, year, engine, assumptions, purpose, daily) values (p_company, 2026, x.engine, x.assumptions, 'daily', x.daily) returning id into v_id;
  perform erp.budget_model_fill(v_id);
  delete from erp.budget_cash_lines where model_id = v_id;   -- es la base del plan diario: no tiene tesorería ni balance
  return true;
end $function$
;

-- Los casos que ya están cargados. El concurso no se cambia en una empresa que ya cerró 2026: para verlo, se crea el caso otra vez
do $$ declare c record; begin
  for c in select x.id, x.name, (select u.user_id from erp.company_users u where u.company_id = x.id and u.role = 'admin' order by u.user_id limit 1) as admin
           from erp.companies x where x.case_key in ('salsas_laurisilva', 'mareta_alta') order by x.id loop
    begin
      perform set_config('request.jwt.claim.sub', coalesce(c.admin::text, ''), true);   -- la nómina lee con los permisos de quien pregunta
      perform erp.flash_case_fill(c.id);
    exception when others then raise warning 'Plantilla de %: %', c.name, sqlerrm; end;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
end $$;
