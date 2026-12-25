-- =====================================================================
-- 0142 · v1.6.0 · HOTEL II-a: ESCANDALLOS, «¿ACEPTO ESTE PEDIDO O RESERVA?» Y LOS INDICADORES QUE FALTABAN (ADR 0117)
-- ---------------------------------------------------------------------
-- Diseño «Hotel II-a» (25-12-2026). Todo es gestión: ninguna función crea asientos.
--   · EL ESCANDALLO (erp.recipes, erp.recipe_lines): los componentes de un servicio (una ración, una persona y día, un menú, una
--     pieza), con su cantidad estándar, su precio y su rendimiento. erp.recipe_cost: cantidad × precio ÷ rendimiento.
--   · EL CONSUMO REAL (erp.recipe_months, erp.recipe_usage): el detalle del recuento de la familia (v0.92.0), componente a
--     componente: lo que había + lo comprado − lo que queda − lo que se llevó otro servicio. Guarda el estándar de ese mes.
--   · LA DESVIACIÓN (erp.recipe_variance): cantidad, al precio estándar; precio, con la cantidad real. Al lado, lo que el
--     escandallo no explica del sobrecoste de la familia.
--   · LA DECISIÓN (erp.accept_order): margen de contribución, a quién quita el sitio y coste completo, que se enseña pero no decide.
--     Sirve para una reserva, un pedido o un encargo por horas. Las peticiones se guardan en erp.order_requests.
--   · LA FICHA DEL HOTEL (erp.hotel_kpis): TRevPAR, CPOR, coste completo por habitación, coste por comensal, coste de bebidas y
--     habitaciones limpiadas por hora.
--   · CASO CARDÓN AZUL: el escandallo del todo incluido, el consumo de julio, un grupo que pide 40 noches y la norma de pisos.
-- Pruebas: fase 126. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.recipes (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies (id) on delete cascade,
  code             text not null check (code ~ '^[0-9A-Z]{1,8}$'),
  name             text not null check (length(btrim(name)) between 1 and 80),
  name_en          text check (length(name_en) <= 80),
  service_unit     text not null check (service_unit in ('portion', 'person_day', 'menu', 'piece')),
  family_id        uuid references erp.goods_families (id) on delete set null,   -- en qué familia del recuento entra lo que consume
  bundle_id        uuid references erp.bundles (id) on delete set null,          -- en un hotel: el paquete que lo sirve
  people_per_unit  numeric(6, 2) not null default 1 check (people_per_unit > 0), -- personas por habitación, para contar lo servido
  created_by       uuid default auth.uid(),
  created_at       timestamptz not null default now(),
  unique (company_id, code)
);
comment on table erp.recipes is 'Recipe (standard cost sheet) of a service or product: portion, person and day, menu or piece (management)';
create index if not exists recipes_family_idx on erp.recipes (family_id);
create index if not exists recipes_bundle_idx on erp.recipes (bundle_id);
create index if not exists recipes_user_idx on erp.recipes (created_by);

create table if not exists erp.recipe_lines (
  id              uuid primary key default gen_random_uuid(),
  recipe_id       uuid not null references erp.recipes (id) on delete cascade,
  company_id      uuid not null references erp.companies (id) on delete cascade,
  line_no         int not null check (line_no > 0),
  name            text not null check (length(btrim(name)) between 1 and 80),
  name_en         text check (length(name_en) <= 80),
  kind            text not null default 'food' check (kind in ('food', 'drink', 'other')),   -- la bebida se mira aparte
  unit            text not null default 'kg' check (unit in ('kg', 'l', 'unit')),
  quantity        numeric(14, 6) not null check (quantity > 0),                  -- neta: lo que llega al plato
  standard_price  numeric(14, 6) not null check (standard_price >= 0),
  yield_pct       numeric(6, 3) not null default 100 check (yield_pct > 0 and yield_pct <= 100)   -- lo que queda tras limpiar y cocinar
);
comment on table erp.recipe_lines is 'Components of a recipe: net quantity, standard price and yield';
create index if not exists recipe_lines_recipe_idx on erp.recipe_lines (recipe_id, line_no);
create index if not exists recipe_lines_company_idx on erp.recipe_lines (company_id);

create table if not exists erp.recipe_months (
  recipe_id   uuid not null references erp.recipes (id) on delete cascade,
  company_id  uuid not null references erp.companies (id) on delete cascade,
  month       date not null check (extract(day from month) = 1),
  units       numeric(14, 3) check (units > 0),                                  -- vacío: las personas-día de las estancias
  created_by  uuid default auth.uid(),
  created_at  timestamptz not null default now(),
  primary key (recipe_id, month)
);
comment on table erp.recipe_months is 'Months with the real consumption of a recipe, and the units served when they do not come from the stays';
create index if not exists recipe_months_company_idx on erp.recipe_months (company_id);
create index if not exists recipe_months_user_idx on erp.recipe_months (created_by);

create table if not exists erp.recipe_usage (
  line_id            uuid not null references erp.recipe_lines (id) on delete cascade,
  recipe_id          uuid not null,
  company_id         uuid not null references erp.companies (id) on delete cascade,
  month              date not null,
  initial_qty        numeric(14, 3) not null default 0 check (initial_qty >= 0),
  purchased_qty      numeric(14, 3) not null default 0 check (purchased_qty >= 0),
  final_qty          numeric(14, 3) not null default 0 check (final_qty >= 0),
  other_qty          numeric(14, 3) not null default 0 check (other_qty >= 0),   -- lo que se llevó otro servicio (carta, desayunos…)
  real_price         numeric(14, 6) not null check (real_price >= 0),
  standard_quantity  numeric(14, 6) not null,                                    -- el estándar con el que se midió ese mes
  standard_price     numeric(14, 6) not null,
  yield_pct          numeric(6, 3) not null,
  primary key (line_id, month),
  foreign key (recipe_id, month) references erp.recipe_months (recipe_id, month) on delete cascade,
  check (initial_qty + purchased_qty >= final_qty + other_qty)
);
comment on table erp.recipe_usage is 'Real consumption of each component in a month (detail of the goods count) and the standard it is compared with';
create index if not exists recipe_usage_month_idx on erp.recipe_usage (recipe_id, month);
create index if not exists recipe_usage_company_idx on erp.recipe_usage (company_id);

create table if not exists erp.order_requests (
  id            uuid primary key default gen_random_uuid(),
  company_id    uuid not null references erp.companies (id) on delete cascade,
  name          text not null check (length(btrim(name)) between 1 and 100),
  name_en       text check (length(name_en) <= 100),
  request_date  date not null,
  params        jsonb not null check (jsonb_typeof(params) = 'object'),
  status        text not null default 'pending' check (status in ('pending', 'accepted', 'rejected')),
  result        jsonb,                                                          -- la cuenta del día en que se decidió
  created_by    uuid default auth.uid(),
  created_at    timestamptz not null default now(),
  check ((status = 'pending') = (result is null))
);
comment on table erp.order_requests is 'Special orders or bookings to decide on, with the figures of the day of the decision (management: no entries)';
create index if not exists order_requests_company_idx on erp.order_requests (company_id, request_date);
create index if not exists order_requests_user_idx on erp.order_requests (created_by);

alter table erp.business_facts add column if not exists housekeeping_hours numeric(10, 2) check (housekeeping_hours > 0);
comment on column erp.business_facts.housekeeping_hours is 'Hotel: hours worked cleaning rooms in the month';

do $$ declare t text; begin
  foreach t in array array['recipes', 'recipe_lines', 'recipe_months', 'recipe_usage', 'order_requests'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) El escandallo y su desviación
-- ---------------------------------------------------------------------
-- Las dos fórmulas (funciones puras; Vitest comprueba lo mismo en src/recipes.js)
create or replace function erp.recipe_line_cost(p_quantity numeric, p_price numeric, p_yield_pct numeric)
returns numeric language sql immutable set search_path = erp, public as $$
  select p_quantity * p_price / (p_yield_pct / 100);
$$;

-- standard y real: importes. La parte del precio es lo que queda, así las dos suman siempre el total al céntimo
create or replace function erp.recipe_line_variance(p_units numeric, p_quantity numeric, p_price numeric, p_yield_pct numeric, p_real_qty numeric, p_real_price numeric)
returns table (standard_qty numeric, standard numeric, real_cost numeric, quantity_variance numeric, price_variance numeric, total numeric)
language sql immutable set search_path = erp, public as $$
  select q.sq, q.s, q.r, q.v, q.r - q.s - q.v, q.r - q.s
  from (select p_units * p_quantity / (p_yield_pct / 100) as sq, round(p_units * erp.recipe_line_cost(p_quantity, p_price, p_yield_pct), 2) as s,
               round(p_real_qty * p_real_price, 2) as r, round((p_real_qty - p_units * p_quantity / (p_yield_pct / 100)) * p_price, 2) as v) q;
$$;

create or replace function erp.recipe_cost(p_recipe uuid)
returns numeric language sql stable security definer set search_path = erp, public as $$
  select round(sum(erp.recipe_line_cost(l.quantity, l.standard_price, l.yield_pct)), 2)
  from erp.recipe_lines l where l.recipe_id = p_recipe and erp.can_read(l.company_id);
$$;

-- Lo servido en un mes: lo que se escribió o, en un paquete de hotel, las noches dormidas por las personas de cada habitación (interna)
create or replace function erp.recipe_units(p_recipe uuid, p_month date)
returns numeric language sql stable security definer set search_path = erp, public as $$
  select coalesce((select m.units from erp.recipe_months m where m.recipe_id = r.id and m.month = p_month),
    (select nullif(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, p_month, (p_month + interval '1 month')::date - 1)), 0) * r.people_per_unit
     from erp.stays s where s.bundle_id = r.bundle_id and s.status not in ('no_show', 'cancelled')))
  from erp.recipes r where r.id = p_recipe;
$$;

create or replace function erp.recipe_variance(p_company uuid, p_month date, p_recipe uuid, p_units numeric default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare r erp.recipes; f date := date_trunc('month', p_month)::date; t date; v_units numeric; v_lines jsonb; v_has boolean; v_std numeric; v_real numeric; v_qty numeric; v_price numeric; g jsonb; v_family jsonb; v_sales numeric; v_over numeric; v_gap numeric;
  v_ds numeric; v_dr numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'Choose the month'; end if;
  select * into r from erp.recipes where id = p_recipe and company_id = p_company;
  if not found then raise exception 'Choose a recipe of this company'; end if;
  if p_units <= 0 then raise exception 'The units served must be greater than zero'; end if;
  t := (f + interval '1 month')::date - 1;
  v_units := coalesce(p_units, erp.recipe_units(r.id, f));
  v_has := exists (select 1 from erp.recipe_usage u where u.recipe_id = r.id and u.month = f);
  select jsonb_agg(jsonb_build_object('line_id', q.id, 'name', q.name, 'name_en', q.name_en, 'kind', q.kind, 'unit', q.unit, 'quantity', q.quantity, 'standard_price', q.price, 'yield_pct', q.yield_pct,
           'unit_standard', round(erp.recipe_line_cost(q.quantity, q.price, q.yield_pct), 4), 'standard_qty', round(q.standard_qty, 3), 'standard', q.standard,
           'initial_qty', q.initial_qty, 'purchased_qty', q.purchased_qty, 'final_qty', q.final_qty, 'other_qty', q.other_qty, 'real_qty', q.real_qty, 'real_price', q.real_price,
           'unit_real_qty', round(q.real_qty / nullif(v_units, 0), 4), 'unit_real', round(q.real_cost / nullif(v_units, 0), 4), 'real', q.real_cost, 'quantity_variance', q.quantity_variance, 'price_variance', q.price_variance, 'total', q.total) order by q.line_no),
         sum(q.standard), sum(q.real_cost), sum(q.quantity_variance), sum(q.price_variance), sum(q.standard) filter (where q.kind = 'drink'), sum(q.real_cost) filter (where q.kind = 'drink')
    into v_lines, v_std, v_real, v_qty, v_price, v_ds, v_dr
  from (select l.id, l.line_no, l.name, l.name_en, l.kind, l.unit, coalesce(u.standard_quantity, l.quantity) as quantity, coalesce(u.standard_price, l.standard_price) as price, coalesce(u.yield_pct, l.yield_pct) as yield_pct,
               u.initial_qty, u.purchased_qty, u.final_qty, u.other_qty, u.initial_qty + u.purchased_qty - u.final_qty - u.other_qty as real_qty, u.real_price, x.*
        from erp.recipe_lines l left join erp.recipe_usage u on u.line_id = l.id and u.month = f
        cross join lateral erp.recipe_line_variance(v_units, coalesce(u.standard_quantity, l.quantity), coalesce(u.standard_price, l.standard_price), coalesce(u.yield_pct, l.yield_pct), u.initial_qty + u.purchased_qty - u.final_qty - u.other_qty, u.real_price) x
        where l.recipe_id = r.id) q;
  -- la familia del recuento: cuánto se pasó del objetivo y qué parte explica el escandallo
  if r.family_id is not null then
    select x into g from jsonb_array_elements(erp.goods_margin(p_company, extract(year from f)::int, extract(month from f)::int)->'families') x where x->>'code' = (select code from erp.goods_families where id = r.family_id);
    if g->>'real_cost' is not null then
      v_over := (g->>'real_cost')::numeric - (g->>'theoretical_cost')::numeric;
      -- en un paquete, lo que su comida «puede» costar según el margen de la familia: se calcula sobre su parte del precio del paquete
      if r.bundle_id is not null then
        select round(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, f, t) * s.price) * b.share, 2) into v_sales
        from erp.stays s cross join (select sum(y.standalone_price) filter (where y.account_id = gf.sales_account_id) / nullif(sum(y.standalone_price), 0) as share
                                     from erp.bundle_parts y cross join erp.goods_families gf where y.bundle_id = r.bundle_id and gf.id = r.family_id) b
        where s.bundle_id = r.bundle_id and s.status not in ('no_show', 'cancelled') group by b.share;
        v_gap := v_std - erp.goods_theoretical_cost(v_sales, (g->>'target_margin')::numeric);
      end if;
      v_family := jsonb_build_object('code', g->>'code', 'name', g->>'name', 'name_en', g->>'name_en', 'target_margin', g->'target_margin', 'real_cost', g->'real_cost', 'target_cost', g->'theoretical_cost', 'overspend', v_over, 'known_shrink', g->'known_shrink',
        'explained', v_real - v_std, 'rest', v_over - (v_real - v_std), 'package_sales', v_sales, 'recipe_over_target', v_gap, 'other_services', v_over - (v_real - v_std) - v_gap);
    end if;
  end if;
  return jsonb_build_object('recipe_id', r.id, 'code', r.code, 'name', r.name, 'name_en', r.name_en, 'service_unit', r.service_unit, 'month', f, 'units', v_units, 'has_usage', v_has,
    'unit_cost', erp.recipe_cost(r.id), 'unit_standard', round(v_std / nullif(v_units, 0), 2), 'unit_real', round(v_real / nullif(v_units, 0), 2), 'standard', v_std, 'real', v_real, 'variance', v_real - v_std,
    'quantity_variance', v_qty, 'price_variance', v_price, 'drink_standard', v_ds, 'drink_real', v_dr, 'lines', coalesce(v_lines, '[]'), 'family', v_family);
end $$;

-- Lo que pide la pantalla: los escandallos con su desviación del mes, y las familias y los paquetes que se pueden elegir
create or replace function erp.recipes_month(p_company uuid, p_month date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  -- sin mes: el último con consumo apuntado o, si no hay, el primero del ejercicio abierto
  f := date_trunc('month', coalesce(p_month, (select max(m.month) from erp.recipe_months m where m.company_id = p_company),
    (select make_date(min(y.year), 1, 1) from erp.fiscal_years y where y.company_id = p_company and y.status = 'open'), current_date))::date;
  return jsonb_build_object('month', f,
    'recipes', (select coalesce(jsonb_agg(z.v || jsonb_build_object('id', r.id, 'family', (select code from erp.goods_families where id = r.family_id), 'bundle', (select code from erp.bundles where id = r.bundle_id),
        'people_per_unit', r.people_per_unit, 'written_units', (select m.units from erp.recipe_months m where m.recipe_id = r.id and m.month = f), 'count', z.v->'family',
        'components', (select coalesce(jsonb_agg(to_jsonb(l) - 'company_id' - 'recipe_id' order by l.line_no), '[]') from erp.recipe_lines l where l.recipe_id = r.id),
        'months', (select coalesce(jsonb_agg(m.month order by m.month), '[]') from erp.recipe_months m where m.recipe_id = r.id)) order by r.code), '[]') from erp.recipes r cross join lateral (select erp.recipe_variance(p_company, f, r.id) as v) z where r.company_id = p_company),
    'families', (select coalesce(jsonb_agg(jsonb_build_object('code', g.code, 'name', g.name, 'name_en', g.name_en) order by g.sort, g.code), '[]') from erp.goods_families g where g.company_id = p_company),
    'bundles', (select coalesce(jsonb_agg(jsonb_build_object('code', b.code, 'name', b.name, 'name_en', b.name_en) order by b.code), '[]') from erp.bundles b where b.company_id = p_company),
    'last_month', (select max(m.month) from erp.recipe_months m where m.company_id = p_company));
end $$;

-- Guardar un escandallo. Un componente con consumo apuntado no se quita: se perdería la cuenta de ese mes
create or replace function erp.save_recipe(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_code text := upper(btrim(coalesce(p->>'code', ''))); v_id uuid := nullif(p->>'recipe_id', '')::uuid; v_family uuid; v_bundle uuid; x record; v_line uuid; v_keep uuid[] := '{}'; v_n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Recipe code: up to 8 letters or digits'; end if;
  if length(btrim(coalesce(p->>'name', ''))) not between 1 and 80 then raise exception 'Name the recipe'; end if;
  if coalesce(p->>'service_unit', '') not in ('portion', 'person_day', 'menu', 'piece') then raise exception 'Choose what the recipe is for: portion, person and day, menu or piece'; end if;
  if coalesce(nullif(p->>'people_per_unit', '')::numeric, 1) <= 0 then raise exception 'The people per room must be greater than zero'; end if;
  if nullif(p->>'family', '') is not null then
    select id into v_family from erp.goods_families where company_id = v_company and code = p->>'family';
    if v_family is null then raise exception 'Choose a goods family of this company'; end if;
  end if;
  if nullif(p->>'bundle', '') is not null then
    select id into v_bundle from erp.bundles where company_id = v_company and code = p->>'bundle';
    if v_bundle is null then raise exception 'Choose a bundle of this company'; end if;
  end if;
  if coalesce(jsonb_typeof(p->'lines'), '') <> 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write at least one component of the recipe'; end if;
  if v_id is not null and not exists (select 1 from erp.recipes where id = v_id and company_id = v_company) then raise exception 'Choose a recipe of this company'; end if;
  if exists (select 1 from erp.recipes where company_id = v_company and code = v_code and id is distinct from v_id) then raise exception 'Recipe % already exists', v_code; end if;
  if v_id is null then
    insert into erp.recipes (company_id, code, name, service_unit) values (v_company, v_code, btrim(p->>'name'), p->>'service_unit') returning id into v_id;
  end if;
  update erp.recipes set code = v_code, name = btrim(p->>'name'), name_en = nullif(btrim(p->>'name_en'), ''), service_unit = p->>'service_unit', family_id = v_family, bundle_id = v_bundle,
    people_per_unit = coalesce(nullif(p->>'people_per_unit', '')::numeric, 1) where id = v_id;
  for x in select l from jsonb_array_elements(p->'lines') with ordinality q(l, o) order by o loop
    v_n := v_n + 1;
    if length(btrim(coalesce(x.l->>'name', ''))) not between 1 and 80 then raise exception 'Name every component of the recipe'; end if;
    if coalesce(nullif(x.l->>'quantity', '')::numeric, 0) <= 0 or coalesce(nullif(x.l->>'standard_price', '')::numeric, -1) < 0 then raise exception 'Component %: check its quantity and its price', btrim(x.l->>'name'); end if;
    if coalesce(nullif(x.l->>'yield_pct', '')::numeric, 100) <= 0 or coalesce(nullif(x.l->>'yield_pct', '')::numeric, 100) > 100 then raise exception 'Component %: the yield goes from more than 0 to 100 %%', btrim(x.l->>'name'); end if;
    v_line := nullif(x.l->>'id', '')::uuid;
    if v_line is null then
      insert into erp.recipe_lines (recipe_id, company_id, line_no, name, name_en, kind, unit, quantity, standard_price, yield_pct)
      values (v_id, v_company, v_n, btrim(x.l->>'name'), nullif(btrim(x.l->>'name_en'), ''), coalesce(nullif(x.l->>'kind', ''), 'food'), coalesce(nullif(x.l->>'unit', ''), 'kg'), (x.l->>'quantity')::numeric, (x.l->>'standard_price')::numeric, coalesce(nullif(x.l->>'yield_pct', '')::numeric, 100))
      returning id into v_line;
    else
      update erp.recipe_lines set line_no = v_n, name = btrim(x.l->>'name'), name_en = nullif(btrim(x.l->>'name_en'), ''), kind = coalesce(nullif(x.l->>'kind', ''), 'food'), unit = coalesce(nullif(x.l->>'unit', ''), 'kg'),
        quantity = (x.l->>'quantity')::numeric, standard_price = (x.l->>'standard_price')::numeric, yield_pct = coalesce(nullif(x.l->>'yield_pct', '')::numeric, 100) where id = v_line and recipe_id = v_id;
      if not found then raise exception 'This component is not of this recipe'; end if;
    end if;
    v_keep := v_keep || v_line;
  end loop;
  if exists (select 1 from erp.recipe_lines l join erp.recipe_usage u on u.line_id = l.id where l.recipe_id = v_id and l.id <> all (v_keep)) then
    raise exception 'A component with recorded consumption cannot be removed';
  end if;
  delete from erp.recipe_lines where recipe_id = v_id and id <> all (v_keep);
  return jsonb_build_object('id', v_id, 'cost', erp.recipe_cost(v_id));
end $$;

create or replace function erp.delete_recipe(p_recipe uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid;
begin
  select company_id into v_company from erp.recipes where id = p_recipe;
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  delete from erp.recipes where id = p_recipe;
end $$;

-- El consumo real de un mes, componente a componente. Sale del recuento de la familia: no puede pasar de lo que dice ese recuento
create or replace function erp.save_recipe_usage(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; r erp.recipes; f date := date_trunc('month', (p->>'month')::date)::date; v_units numeric := nullif(p->>'units', '')::numeric; l erp.recipe_lines; x jsonb; v_q numeric[]; k text; v jsonb; n numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into r from erp.recipes where id = nullif(p->>'recipe_id', '')::uuid and company_id = v_company;
  if not found then raise exception 'Choose a recipe of this company'; end if;
  if f is null then raise exception 'Choose the month'; end if;
  if v_units <= 0 then raise exception 'The units served must be greater than zero'; end if;
  if r.family_id is not null and not exists (select 1 from erp.goods_counts c where c.company_id = v_company and c.year = extract(year from f) and c.month = extract(month from f) and c.status = 'posted') then
    raise exception 'Count the goods of that month first: the consumption comes from the count';
  end if;
  insert into erp.recipe_months (recipe_id, company_id, month, units) values (r.id, v_company, f, v_units) on conflict (recipe_id, month) do update set units = excluded.units;
  if erp.recipe_units(r.id, f) is null then raise exception 'Write the units served in the month'; end if;
  for l in select * from erp.recipe_lines where recipe_id = r.id order by line_no loop
    select y into x from jsonb_array_elements(case when jsonb_typeof(p->'lines') = 'array' then p->'lines' else '[]' end) y where y->>'line_id' = l.id::text;
    if x is null then raise exception 'Write the consumption of every component: % is missing', l.name; end if;
    v_q := '{}';
    foreach k in array array['initial_qty', 'purchased_qty', 'final_qty', 'other_qty', 'real_price'] loop
      n := coalesce(nullif(x->>k, '')::numeric, 0);
      if n < 0 then raise exception 'Component %: check its quantity and its price', l.name; end if;
      v_q := v_q || n;
    end loop;
    if v_q[1] + v_q[2] < v_q[3] + v_q[4] then raise exception 'Component %: more is left or used elsewhere than there was', l.name; end if;
    insert into erp.recipe_usage (line_id, recipe_id, company_id, month, initial_qty, purchased_qty, final_qty, other_qty, real_price, standard_quantity, standard_price, yield_pct)
    values (l.id, r.id, v_company, f, v_q[1], v_q[2], v_q[3], v_q[4], v_q[5], l.quantity, l.standard_price, l.yield_pct)
    on conflict (line_id, month) do update set initial_qty = excluded.initial_qty, purchased_qty = excluded.purchased_qty, final_qty = excluded.final_qty, other_qty = excluded.other_qty, real_price = excluded.real_price,
      standard_quantity = excluded.standard_quantity, standard_price = excluded.standard_price, yield_pct = excluded.yield_pct;
  end loop;
  v := erp.recipe_variance(v_company, f, r.id);
  if (v->>'real')::numeric > (v#>>'{family,real_cost}')::numeric then
    raise exception 'The consumption adds up to % and the count of the family says %', v->>'real', v#>>'{family,real_cost}';
  end if;
  return jsonb_build_object('month', f, 'standard', v->'standard', 'real', v->'real', 'variance', v->'variance');
end $$;

-- ---------------------------------------------------------------------
-- 3) ¿Acepto este pedido o reserva?
-- ---------------------------------------------------------------------
-- La cuenta (función pura). Todo por unidad vendida, menos el margen del cliente desplazado, que va por unidad de capacidad.
-- p_free nulo: no se sabe cuánta capacidad queda, y se supone que sobra
create or replace function erp.accept_order_calc(p_units numeric, p_price numeric, p_variable numeric, p_capacity_per_unit numeric, p_free numeric, p_displaced_margin numeric)
returns table (unit_margin numeric, margin numeric, needed numeric, displaced numeric, displaced_cost numeric, net numeric, min_price numeric, holds numeric, recommendation text)
language sql immutable set search_path = erp, public as $$
  select q.um, q.m, q.need, q.d, q.dc, q.m - q.dc, round(p_variable + q.dc / nullif(p_units, 0), 4),
         case when p_displaced_margin > 0 and q.m > 0 then floor(q.m / p_displaced_margin) end,
         case when q.m - q.dc > 0 then 'accept' when q.m - q.dc = 0 then 'indifferent' else 'reject' end
  from (select b.*, round(b.d * p_displaced_margin, 2) as dc
        from (select p_price - p_variable as um, round(p_units * (p_price - p_variable), 2) as m, p_units * p_capacity_per_unit as need,
                     coalesce(greatest(p_units * p_capacity_per_unit - greatest(p_free, 0), 0), 0) as d) b) q;
$$;

-- p: company_id, price y units (o rooms y nights), variable_costs [{key | name, amount}] por unidad. Capacidad: free_capacity, o capacity
-- (o capacity_day × nights) con expected_pct. Cliente desplazado: displaced_margin, o displaced_price menos el mismo coste variable.
-- En un hotel, con check_in, lo que falte sale del mes: habitaciones, ocupación y coste completo. recipe: lo que come cada persona
create or replace function erp.accept_order(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; v_price numeric; v_units numeric; v_var numeric := 0; v_costs jsonb := '[]'; x jsonb; n numeric; v_nights numeric; v_cap numeric; v_pct numeric; v_free numeric; v_per numeric; v_disp numeric; v_full numeric; v_month jsonb; d date; s jsonb; k jsonb; c record;
  r erp.recipes; v_day numeric; v_parts jsonb;
begin
  if v_company is null or not erp.can_read(v_company) then raise exception 'Decision not available (or no permission)'; end if;
  p := jsonb_strip_nulls(p);
  v_price := erp.decide_num(p, 'price');
  if p ? 'rooms' then v_nights := erp.decide_num(p, 'nights'); v_units := erp.decide_num(p, 'rooms') * v_nights; else v_units := erp.decide_num(p, 'units'); end if;
  if v_units <= 0 then raise exception 'Write how many units they ask for'; end if;
  for x in select y from jsonb_array_elements(case when jsonb_typeof(p->'variable_costs') = 'array' then p->'variable_costs' else '[]' end) y loop
    n := erp.decide_num(x, 'amount'); v_var := v_var + n; v_costs := v_costs || jsonb_build_array(x || jsonb_build_object('amount', n));
  end loop;
  if p ? 'recipe' then
    select * into r from erp.recipes where company_id = v_company and code = p->>'recipe';
    if not found then raise exception 'Choose a recipe of this company'; end if;
    n := round(erp.recipe_cost(r.id) * r.people_per_unit, 2); v_var := v_var + n;
    v_costs := v_costs || jsonb_build_array(jsonb_build_object('key', 'recipe', 'name', r.name, 'name_en', r.name_en, 'amount', n));
  end if;
  v_per := case when p ? 'capacity_per_unit' then erp.decide_num(p, 'capacity_per_unit') else 1 end;
  if p ? 'check_in' then
    d := (p->>'check_in')::date;
    s := erp.stay_nights(v_company, extract(year from d)::int, extract(month from d)::int);
    if s->>'rooms' is not null then
      k := erp.hotel_kpis(v_company, extract(year from d)::int, extract(month from d)::int);
      v_day := (s->>'rooms')::numeric;
      v_month := jsonb_build_object('month', date_trunc('month', d)::date, 'available', s->'available', 'occupied', s->'occupied', 'free', (s->>'available')::numeric - (s->>'occupied')::numeric,
        'pct', round(100 * (s->>'occupied')::numeric / nullif((s->>'available')::numeric, 0), 2));
      select jsonb_build_object('cpor', y->'parts'->'cpor', 'undistributed', y->'parts'->'undistributed_room'), (y->>'value')::numeric into v_parts, v_full from jsonb_array_elements(k->'kpis') y where y->>'code' = 'full_room_cost';
    end if;
  end if;
  if p ? 'capacity_day' then v_day := erp.decide_num(p, 'capacity_day'); end if;
  if p ? 'free_capacity' then v_free := erp.decide_num(p, 'free_capacity');
  else
    v_cap := case when p ? 'capacity' then erp.decide_num(p, 'capacity') else v_day * v_nights end;
    v_pct := case when p ? 'expected_pct' then erp.decide_num(p, 'expected_pct') else (v_month->>'pct')::numeric end;
    if v_pct > 100 then raise exception 'The expected occupancy goes from 0 to 100 %%'; end if;
    v_free := round(v_cap * (1 - v_pct / 100), 3);
  end if;
  v_disp := case when p ? 'displaced_margin' then erp.decide_num(p, 'displaced_margin') when p ? 'displaced_price' then greatest(erp.decide_num(p, 'displaced_price') - v_var, 0) else 0 end;
  if p ? 'full_cost' then v_full := erp.decide_num(p, 'full_cost'); v_parts := null; end if;
  select * into c from erp.accept_order_calc(v_units, v_price, v_var, v_per, v_free, v_disp);
  return jsonb_build_object('units', v_units, 'price', v_price, 'income', round(v_units * v_price, 2), 'variable_cost', v_var, 'variable_costs', v_costs, 'unit_margin', c.unit_margin, 'margin', c.margin,
    'capacity', v_cap, 'expected_pct', v_pct, 'free', v_free, 'needed', c.needed, 'displaces', c.displaced > 0, 'displaced', c.displaced, 'displaced_margin', v_disp, 'displaced_cost', c.displaced_cost, 'holds', c.holds,
    'net', c.net, 'min_price', round(c.min_price, 2), 'full_cost', v_full, 'full_cost_parts', v_parts, 'full_cost_gap', round(v_price - v_full, 2), 'month', v_month, 'recommendation', c.recommendation, 'entries', false);
end $$;

-- La pantalla: las peticiones guardadas con su cuenta, y con qué empieza una nueva
create or replace function erp.order_requests_list(p_company uuid)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_rooms int; v_case text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select max(f.rooms) into v_rooms from erp.business_facts f where f.company_id = p_company and f.template = 'hotel';
  select case_key into v_case from erp.companies where id = p_company;
  return jsonb_build_object('kind', case when v_rooms is not null then 'hotel' else 'order' end, 'rooms', v_rooms,
    'requests', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'name_en', q.name_en, 'request_date', q.request_date, 'params', q.params, 'status', q.status,
        'result', coalesce(q.result, erp.accept_order(q.params || jsonb_build_object('company_id', p_company)))) order by q.request_date desc, q.name), '[]') from erp.order_requests q where q.company_id = p_company),
    'recipes', (select coalesce(jsonb_agg(jsonb_build_object('code', r.code, 'name', r.name, 'name_en', r.name_en) order by r.code), '[]') from erp.recipes r where r.company_id = p_company),
    'example', case v_case when 'imprenta_tabaiba' then erp.accept_order_example() end);
end $$;

-- El pedido especial de la imprenta (v0.84.0), contado por unidad: 2.000 calendarios a 0,90 € (interna)
create or replace function erp.accept_order_example()
returns jsonb language sql immutable set search_path = erp, public as $$
  select jsonb_build_object('units', c->'units', 'price', (c->>'price')::numeric / (c->>'units')::numeric,
    'variable_costs', jsonb_build_array(jsonb_build_object('key', 'materials', 'amount', (c->>'material')::numeric / (c->>'units')::numeric),
      jsonb_build_object('key', 'energy', 'amount', (c->>'machine_hours')::numeric * (c->>'variable_overhead_rate')::numeric / (c->>'units')::numeric)),
    'capacity_per_unit', (c->>'machine_hours')::numeric / (c->>'units')::numeric, 'free_capacity', c->'free_machine_hours', 'displaced_margin', c->'displaced_margin_per_hour',
    'full_cost', ((c->>'material')::numeric + (c->>'labour_hours')::numeric * (c->>'labour_rate')::numeric + (c->>'machine_hours')::numeric * ((c->>'variable_overhead_rate')::numeric + (c->>'fixed_overhead_rate')::numeric)) / (c->>'units')::numeric)
  from (select erp.decide_case('special_order') as c) q;
$$;

create or replace function erp.save_order_request(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid := nullif(p->>'request_id', '')::uuid; v_params jsonb := coalesce(p->'params', '{}') - 'company_id'; v jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if length(btrim(coalesce(p->>'name', ''))) not between 1 and 100 then raise exception 'Name the order or booking'; end if;
  if nullif(p->>'request_date', '') is null then raise exception 'Choose the day'; end if;
  v := erp.accept_order(v_params || jsonb_build_object('company_id', v_company));
  if v_id is null then
    insert into erp.order_requests (company_id, name, name_en, request_date, params) values (v_company, btrim(p->>'name'), nullif(btrim(p->>'name_en'), ''), (p->>'request_date')::date, v_params) returning id into v_id;
  else
    update erp.order_requests set name = btrim(p->>'name'), name_en = nullif(btrim(p->>'name_en'), ''), request_date = (p->>'request_date')::date, params = v_params where id = v_id and company_id = v_company and status = 'pending';
    if not found then raise exception 'This request is already decided: reopen it first'; end if;
  end if;
  return jsonb_build_object('id', v_id, 'result', v);
end $$;

-- Decidir (se guarda la cuenta de ese día) o volver a dejarla pendiente
create or replace function erp.decide_order_request(p_request uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare q erp.order_requests; v jsonb;
begin
  select * into q from erp.order_requests where id = p_request;
  if not found or not erp.can_write(q.company_id) then raise exception 'No permission to write in this company'; end if;
  if coalesce(p_status, '') not in ('pending', 'accepted', 'rejected') then raise exception 'Choose accept, reject or pending'; end if;
  if p_status <> 'pending' then v := erp.accept_order(q.params || jsonb_build_object('company_id', q.company_id)); end if;
  update erp.order_requests set status = p_status, result = v where id = p_request;
  return jsonb_build_object('id', p_request, 'status', p_status);
end $$;

create or replace function erp.delete_order_request(p_request uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid;
begin
  select company_id into v_company from erp.order_requests where id = p_request;
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  delete from erp.order_requests where id = p_request;
end $$;

-- ---------------------------------------------------------------------
-- 4) La ficha del hotel
-- ---------------------------------------------------------------------
create or replace function erp.save_housekeeping_hours(p jsonb)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_hours numeric := nullif(btrim(p->>'hours'), '')::numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_hours is null or v_hours <= 0 then raise exception 'Write the hours of the cleaning team in the month'; end if;
  update erp.business_facts set housekeeping_hours = v_hours where company_id = v_company and year = (p->>'year')::int and month = (p->>'month')::int and template = 'hotel';
  if not found then raise exception 'Write the number of rooms of the hotel'; end if;
end $$;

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
        'parts', jsonb_build_object('occupied', v_occ, 'hours', v_facts.housekeeping_hours, 'norm', v_norm, 'norm_hours', round(v_occ / v_norm, 2)))));
end $function$
;

-- ---------------------------------------------------------------------
-- 5) El caso Cardón Azul: julio de 2026 (datos ficticios)
-- ---------------------------------------------------------------------
create or replace function erp.recipe_case_cardon(e uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_id uuid; v_units numeric;
begin
  -- el escandallo del todo incluido: 15,00 € por persona y día
  if not exists (select 1 from erp.recipes where company_id = e and code = 'TI') and exists (select 1 from erp.bundles where company_id = e and code = 'TI') and exists (select 1 from erp.goods_families where company_id = e and code = 'COC') then
    v_id := (erp.save_recipe(jsonb_build_object('company_id', e, 'code', 'TI', 'name', 'Todo incluido', 'name_en', 'All inclusive', 'service_unit', 'person_day', 'family', 'COC', 'bundle', 'TI', 'people_per_unit', 2,
      'lines', '[{"name": "Carne y pescado", "name_en": "Meat and fish", "kind": "food", "unit": "kg", "quantity": 0.45, "standard_price": 14},
                 {"name": "Verdura y fruta", "name_en": "Vegetables and fruit", "kind": "food", "unit": "kg", "quantity": 0.80, "standard_price": 2.5},
                 {"name": "Lácteos y huevos", "name_en": "Dairy and eggs", "kind": "food", "unit": "kg", "quantity": 0.30, "standard_price": 5},
                 {"name": "Pan y bollería", "name_en": "Bread and pastries", "kind": "food", "unit": "kg", "quantity": 0.25, "standard_price": 3},
                 {"name": "Bebidas", "name_en": "Drinks", "kind": "drink", "unit": "l", "quantity": 2, "standard_price": 1.5},
                 {"name": "Aceites y condimentos", "name_en": "Oils and seasonings", "kind": "other", "unit": "unit", "quantity": 1, "standard_price": 1.45}]'::jsonb))->>'id')::uuid;
    -- el consumo de julio, del recuento de la cocina. Lo que hay al empezar y al acabar es lo mismo, como en el recuento
    v_units := erp.recipe_units(v_id, '2026-07-01');
    if v_units is not null and exists (select 1 from erp.goods_counts c where c.company_id = e and c.year = 2026 and c.month = 7 and c.status = 'posted') then
      perform erp.save_recipe_usage(jsonb_build_object('company_id', e, 'recipe_id', v_id, 'month', '2026-07-01', 'lines',
        (select jsonb_agg(jsonb_build_object('line_id', l.id, 'initial_qty', q.stock, 'purchased_qty', round(v_units * q.qty, 3), 'final_qty', q.stock, 'other_qty', 0, 'real_price', q.price))
         from erp.recipe_lines l join (values (1, 0.55, 14.5, 200), (2, 0.95, 2.5, 300), (3, 0.30, 5, 150), (4, 0.30, 3, 40), (5, 2.2, 1.5, 900), (6, 1, 1.45, 500)) q(n, qty, price, stock) on q.n = l.line_no where l.recipe_id = v_id)));
    end if;
  end if;
  -- el grupo que pide 40 noches en julio: 10 habitaciones durante 4 noches
  if not exists (select 1 from erp.order_requests where company_id = e) then
    perform erp.save_order_request(jsonb_build_object('company_id', e, 'name', 'Grupo de julio (ficticio)', 'name_en', 'July group (fictitious)', 'request_date', '2026-06-15', 'params',
      '{"check_in": "2026-07-13", "rooms": 10, "nights": 4, "price": 55, "displaced_price": 140, "variable_costs": [{"key": "amenities", "amount": 1}, {"key": "laundry", "amount": 2.3}, {"key": "energy", "amount": 3}]}'::jsonb));
  end if;
  -- pisos: dos habitaciones por hora. En julio, ocho personas, 21 días de 8 horas cada una
  if not exists (select 1 from erp.productivity_norms where company_id = e) then
    perform erp.save_productivity_norm(jsonb_build_object('company_id', e, 'post', 'Pisos', 'units_per_hour', 2));
  end if;
  update erp.business_facts set housekeeping_hours = 8 * 21 * 8 where company_id = e and year = 2026 and month = 7 and template = 'hotel' and housekeeping_hours is null;
end $$;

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
  if v_case = 'cardon_azul' then perform erp.recipe_case_cardon(p_company); end if;   -- v1.6.0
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

-- ---------------------------------------------------------------------
-- 6) Permisos y casos ya cargados
-- ---------------------------------------------------------------------
revoke all on function erp.recipe_units(uuid, date), erp.accept_order_example(), erp.recipe_case_cardon(uuid) from public, anon, authenticated;
revoke all on function erp.recipe_line_cost(numeric, numeric, numeric), erp.recipe_line_variance(numeric, numeric, numeric, numeric, numeric, numeric), erp.recipe_cost(uuid), erp.recipe_variance(uuid, date, uuid, numeric), erp.recipes_month(uuid, date),
  erp.save_recipe(jsonb), erp.delete_recipe(uuid), erp.save_recipe_usage(jsonb), erp.accept_order_calc(numeric, numeric, numeric, numeric, numeric, numeric), erp.accept_order(jsonb), erp.order_requests_list(uuid), erp.save_order_request(jsonb),
  erp.decide_order_request(uuid, text), erp.delete_order_request(uuid), erp.save_housekeeping_hours(jsonb) from public, anon;
grant execute on function erp.recipe_line_cost(numeric, numeric, numeric), erp.recipe_line_variance(numeric, numeric, numeric, numeric, numeric, numeric), erp.recipe_cost(uuid), erp.recipe_variance(uuid, date, uuid, numeric), erp.recipes_month(uuid, date),
  erp.save_recipe(jsonb), erp.delete_recipe(uuid), erp.save_recipe_usage(jsonb), erp.accept_order_calc(numeric, numeric, numeric, numeric, numeric, numeric), erp.accept_order(jsonb), erp.order_requests_list(uuid), erp.save_order_request(jsonb),
  erp.decide_order_request(uuid, text), erp.delete_order_request(uuid), erp.save_housekeeping_hours(jsonb) to authenticated;

-- Los hoteles del caso que ya están cargados: se les añade el escandallo, el consumo de julio, el grupo y la norma
do $$ declare c record; begin
  for c in select x.id, x.name, (select u.user_id from erp.company_users u where u.company_id = x.id and u.role = 'admin' order by u.user_id limit 1) as admin
           from erp.companies x where x.case_key = 'cardon_azul' order by x.id loop
    begin
      perform set_config('request.jwt.claim.sub', coalesce(c.admin::text, ''), true);
      perform erp.flash_case_fill(c.id);
    exception when others then raise warning 'Escandallo de %: %', c.name, sqlerrm; end;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
end $$;
