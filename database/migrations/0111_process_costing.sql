-- =====================================================================
-- 0111 · v0.72.0 · COSTES I: el coste de un frasco, fase a fase (ADR 0083)
-- ---------------------------------------------------------------------
-- Diseño v0.72.0, aprobado por Diosvely el 09-12-2026. Capa 1 de la contabilidad de costes por procesos secuenciales
-- con traspaso: el producto pasa de centro en centro, cada centro le suma su coste y la unidad cambia por el camino
-- (kg → frascos → cajas).
--   · Sistema dual: la analítica tiene sus tablas propias (el PGC 2007 no la regula). Se une a la financiera solo por:
--       1. el cuadre con el grupo 6 del mes (todo el grupo 6 es coste de producción o no incorporable);
--       2. el asiento de variación de existencias de productos terminados (35 / 712) al cerrar el mes.
--   · Tablas: cost_centers, cost_products, cost_months, cost_inputs, cost_flows, cost_sales, cost_valuations.
--   · Funciones: save_cost_setup, save_cost_month, cost_month_calc, close_cost_month, reopen_cost_month.
--   · Cuentas controladas: la 35 y la 712, del inventario del cierre y de costes (la 712 no estaba controlada).
--   · Caso «Salsas Laurisilva, S. L. (ficticia)»: erp.load_case(…, 'salsas_laurisilva') y erp.create_case_company.
--       full           con el mes de costes cerrado (el asiento 35 / 712 hecho);
--       until_closing  con el parte de enero en borrador, para cerrarlo quien estudia.
-- Simplificaciones de la capa 1: sin producción en curso, sin existencias de materias primas, un mes, y la mano de
-- obra y la Seguridad Social juntas en el grupo 64.
-- Pruebas: fase 95 (nueva) y fase 80 (la guardiana). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas de la analítica
-- ---------------------------------------------------------------------
create table if not exists erp.cost_centers (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  code        text not null check (code ~ '^[0-9A-Z]{1,6}$'),
  name        text not null check (length(btrim(name)) between 1 and 80),
  name_en     text check (length(name_en) <= 80),
  description text check (length(description) <= 200),             -- qué hace
  description_en text check (length(description_en) <= 200),
  kind        text not null check (kind in ('production', 'finished', 'scrap', 'outside')),
  sort        int  not null,
  out_unit    text check (out_unit in ('kg', 'jar', 'box')),          -- la unidad que sale del centro
  base        text check (base in ('in', 'out')),                     -- la base de reparto: lo que entra o lo que sale
  unique (company_id, code)
);
comment on table erp.cost_centers is 'Cost centres of the process costing (layer 1), in flow order: what they do, the unit that leaves them and the base that allocates their conversion cost';

create table if not exists erp.cost_products (
  id            uuid primary key default gen_random_uuid(),
  company_id    uuid not null references erp.companies (id) on delete cascade,
  code          text not null check (code ~ '^[0-9A-Z]{1,6}$'),
  name          text not null check (length(btrim(name)) between 1 and 80),
  name_en       text check (length(name_en) <= 80),
  jars_per_box  int not null check (jars_per_box > 0),
  kg_per_jar    numeric(10, 4) not null check (kg_per_jar > 0),
  sale_price    numeric(14, 2) check (sale_price >= 0),               -- precio de venta de referencia por caja, sin impuestos
  sort          int not null default 0,
  unique (company_id, code)
);
comment on table erp.cost_products is 'Products of the process costing: jars per box, kg per jar and reference sale price per box';

create table if not exists erp.cost_months (
  id                uuid primary key default gen_random_uuid(),
  company_id        uuid not null references erp.companies (id) on delete cascade,
  year              int  not null,
  month             int  not null check (month between 1 and 12),
  status            text not null default 'draft' check (status in ('draft', 'closed')),
  close_entry_id    uuid references erp.journal_entries (id) on delete set null,
  reverse_entry_id  uuid references erp.journal_entries (id) on delete set null,
  closed_at         timestamptz,
  unique (company_id, year, month)
);
comment on table erp.cost_months is 'One costing month per company: draft or closed, with the inventory variation entry (35 / 712) and its reversal';

create table if not exists erp.cost_inputs (
  id          uuid primary key default gen_random_uuid(),
  month_id    uuid not null references erp.cost_months (id) on delete cascade,
  company_id  uuid not null references erp.companies (id) on delete cascade,
  center_id   uuid not null references erp.cost_centers (id) on delete cascade,
  product_id  uuid references erp.cost_products (id) on delete cascade,    -- null = se reparte por la base del centro
  account     text not null check (account ~ '^6[0-9]{1,7}$'),          -- la cuenta (o el prefijo) del grupo 6
  concept     text not null check (concept in ('material', 'labour', 'other')),
  description text not null check (length(btrim(description)) between 1 and 120),
  quantity    numeric(14, 3) check (quantity >= 0),
  unit        text check (unit in ('kg', 'jar', 'box', 'unit')),
  amount      numeric(14, 2) not null check (amount >= 0),
  sort        int not null default 0
);
create index if not exists cost_inputs_month_idx on erp.cost_inputs (month_id);
comment on table erp.cost_inputs is 'Costs of the month assigned to a centre (and a product, or allocated by the centre base), with their group 6 account';

create table if not exists erp.cost_flows (
  id          uuid primary key default gen_random_uuid(),
  month_id    uuid not null references erp.cost_months (id) on delete cascade,
  company_id  uuid not null references erp.companies (id) on delete cascade,
  center_id   uuid not null references erp.cost_centers (id) on delete cascade,
  product_id  uuid not null references erp.cost_products (id) on delete cascade,
  qty_in      numeric(14, 3) not null check (qty_in >= 0),
  qty_out     numeric(14, 3) not null check (qty_out >= 0),
  qty_scrap   numeric(14, 3) not null default 0 check (qty_scrap >= 0),
  unique (month_id, center_id, product_id)
);
comment on table erp.cost_flows is 'What enters and leaves each centre for each product in the month (in the centre unit), and the normal scrap';

create table if not exists erp.cost_sales (
  month_id    uuid not null references erp.cost_months (id) on delete cascade,
  company_id  uuid not null references erp.companies (id) on delete cascade,
  product_id  uuid not null references erp.cost_products (id) on delete cascade,
  boxes       numeric(14, 3) not null check (boxes >= 0),
  primary key (month_id, product_id)
);
comment on table erp.cost_sales is 'Boxes sold in the month (warehouse data)';

create table if not exists erp.cost_valuations (
  month_id       uuid not null references erp.cost_months (id) on delete cascade,
  company_id     uuid not null references erp.companies (id) on delete cascade,
  product_id     uuid not null references erp.cost_products (id) on delete cascade,
  opening_boxes  numeric(14, 3) not null,
  opening_value  numeric(14, 2) not null,
  produced       numeric(14, 3) not null,
  production_cost numeric(14, 2) not null,
  sold           numeric(14, 3) not null,
  closing_boxes  numeric(14, 3) not null,
  unit_cost      numeric(18, 6) not null,          -- precio medio ponderado (NRV 10.ª)
  closing_value  numeric(14, 2) not null,
  primary key (month_id, product_id)
);
comment on table erp.cost_valuations is 'Finished goods at the close of the month, valued at weighted average cost (NRV 10)';

-- Índices de las claves foráneas (la fase 23 lo exige: el borrado de una empresa no recorre tablas enteras)
create index if not exists cost_months_close_entry_idx on erp.cost_months (close_entry_id);
create index if not exists cost_months_reverse_entry_idx on erp.cost_months (reverse_entry_id);
create index if not exists cost_inputs_company_idx on erp.cost_inputs (company_id);
create index if not exists cost_inputs_center_idx on erp.cost_inputs (center_id);
create index if not exists cost_inputs_product_idx on erp.cost_inputs (product_id);
create index if not exists cost_flows_company_idx on erp.cost_flows (company_id);
create index if not exists cost_flows_center_idx on erp.cost_flows (center_id);
create index if not exists cost_flows_product_idx on erp.cost_flows (product_id);
create index if not exists cost_sales_company_idx on erp.cost_sales (company_id);
create index if not exists cost_sales_product_idx on erp.cost_sales (product_id);
create index if not exists cost_valuations_company_idx on erp.cost_valuations (company_id);
create index if not exists cost_valuations_product_idx on erp.cost_valuations (product_id);

do $$ declare t text; begin
  foreach t in array array['cost_centers', 'cost_products', 'cost_months', 'cost_inputs', 'cost_flows', 'cost_sales', 'cost_valuations'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) Datos maestros y parte del mes (solo en borrador; escribe quien puede escribir en la empresa)
-- ---------------------------------------------------------------------
create or replace function erp.save_cost_setup(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  c jsonb; n_c int := 0; n_p int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  for c in select * from jsonb_array_elements(coalesce(p->'centers', '[]'::jsonb)) loop
    if c->>'kind' in ('production', 'finished') and (c->>'out_unit' is null or c->>'base' is null) then
      raise exception 'Cost centre %: a production centre needs its output unit and its allocation base', c->>'code';
    end if;
    insert into erp.cost_centers (company_id, code, name, name_en, description, description_en, kind, sort, out_unit, base)
    values (v_company, upper(btrim(c->>'code')), btrim(c->>'name'), nullif(btrim(c->>'name_en'), ''),
            nullif(btrim(c->>'description'), ''), nullif(btrim(c->>'description_en'), ''), c->>'kind',
            coalesce((c->>'sort')::int, 0), nullif(c->>'out_unit', ''), nullif(c->>'base', ''))
    on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en,
      description = excluded.description, description_en = excluded.description_en, kind = excluded.kind,
      sort = excluded.sort, out_unit = excluded.out_unit, base = excluded.base;
    n_c := n_c + 1;
  end loop;
  for c in select * from jsonb_array_elements(coalesce(p->'products', '[]'::jsonb)) loop
    n_p := n_p + 1;
    insert into erp.cost_products (company_id, code, name, name_en, jars_per_box, kg_per_jar, sale_price, sort)
    values (v_company, upper(btrim(c->>'code')), btrim(c->>'name'), nullif(btrim(c->>'name_en'), ''),
            (c->>'jars_per_box')::int, (c->>'kg_per_jar')::numeric, (c->>'sale_price')::numeric, coalesce((c->>'sort')::int, n_p * 10))
    on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en,
      jars_per_box = excluded.jars_per_box, kg_per_jar = excluded.kg_per_jar, sale_price = excluded.sale_price, sort = excluded.sort;
  end loop;
  return jsonb_build_object('centers', n_c, 'products', n_p);
end $$;

-- El parte del mes: lo que se manda (inputs, flows, sales) sustituye a lo que había. Devuelve el id del mes.
create or replace function erp.save_cost_month(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int;
  v_month int := (p->>'month')::int;
  m erp.cost_months; c jsonb; v_center erp.cost_centers; v_prod uuid; i int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_month is null or v_month not between 1 and 12 then raise exception 'Choose the year and the month'; end if;
  if not exists (select 1 from erp.fiscal_years where company_id = v_company and year = v_year) then
    raise exception 'Fiscal year % does not exist', v_year;
  end if;
  select * into m from erp.cost_months where company_id = v_company and year = v_year and month = v_month;
  if not found then
    insert into erp.cost_months (company_id, year, month) values (v_company, v_year, v_month) returning * into m;
  elsif m.status <> 'draft' then
    raise exception 'This costing month is closed: reopen it to change it';
  end if;

  if p ? 'inputs' then
    delete from erp.cost_inputs where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'inputs') loop
      i := i + 1;
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found then raise exception 'Unknown cost centre: %', c->>'center'; end if;
      if v_center.kind = 'scrap' then raise exception 'The scrap centre % only shows information: it takes no costs', v_center.code; end if;
      if c->>'concept' = 'material' and v_center.kind <> 'production' then
        raise exception 'Materials go to a production centre (not to %)', v_center.code;
      end if;
      v_prod := null;
      if nullif(c->>'product', '') is not null then
        select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
        if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      end if;
      insert into erp.cost_inputs (month_id, company_id, center_id, product_id, account, concept, description, quantity, unit, amount, sort)
      values (m.id, v_company, v_center.id, v_prod, btrim(c->>'account'), c->>'concept', btrim(c->>'description'),
              (c->>'quantity')::numeric, nullif(c->>'unit', ''), round((c->>'amount')::numeric, 2), i);
    end loop;
  end if;

  if p ? 'flows' then
    delete from erp.cost_flows where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'flows') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      insert into erp.cost_flows (month_id, company_id, center_id, product_id, qty_in, qty_out, qty_scrap)
      values (m.id, v_company, v_center.id, v_prod, (c->>'qty_in')::numeric, (c->>'qty_out')::numeric, coalesce((c->>'qty_scrap')::numeric, 0));
    end loop;
  end if;

  if p ? 'sales' then
    delete from erp.cost_sales where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'sales') loop
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      insert into erp.cost_sales (month_id, company_id, product_id, boxes) values (m.id, v_company, v_prod, (c->>'boxes')::numeric);
    end loop;
  end if;
  return m.id;
end $$;

-- ---------------------------------------------------------------------
-- 3) El cálculo: coste acumulado fase a fase, mermas, totales y cuadre con el grupo 6
-- ---------------------------------------------------------------------
-- Reparto de un importe entre productos por su base, al céntimo: cada uno su parte redondeada y el último, lo que falta
-- (así la suma da siempre el importe). Interna.
create or replace function erp.cost_allocations(p_month uuid)
returns table (center_id uuid, product_id uuid, materials numeric, conversion numeric)
language sql stable security definer set search_path = erp, public as $$
  with pool as (   -- lo que hay que repartir en cada centro: materiales y conversión sin producto
    select i.center_id, sum(i.amount) filter (where i.concept = 'material') as mat,
           sum(i.amount) filter (where i.concept <> 'material') as conv
    from erp.cost_inputs i where i.month_id = p_month and i.product_id is null group by i.center_id),
  base as (
    select f.center_id, f.product_id, p.code, case c.base when 'in' then f.qty_in else f.qty_out end as q
    from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id join erp.cost_products p on p.id = f.product_id
    where f.month_id = p_month),
  shares as (
    select b.center_id, b.product_id, b.code, b.q, sum(b.q) over (partition by b.center_id) as tq,
           row_number() over (partition by b.center_id order by b.code desc) as rn, pl.mat, pl.conv
    from base b join pool pl on pl.center_id = b.center_id),
  rounded as (
    select s.*, case when s.tq > 0 then round(coalesce(s.mat, 0) * s.q / s.tq, 2) else 0 end as m0,
           case when s.tq > 0 then round(coalesce(s.conv, 0) * s.q / s.tq, 2) else 0 end as c0 from shares s),
  alloc as (
    select r.center_id, r.product_id,
           case when r.rn = 1 then coalesce(r.mat, 0) - coalesce(sum(r.m0) over (partition by r.center_id), 0) + r.m0 else r.m0 end as m,
           case when r.rn = 1 then coalesce(r.conv, 0) - coalesce(sum(r.c0) over (partition by r.center_id), 0) + r.c0 else r.c0 end as c
    from rounded r),
  direct as (
    select i.center_id, i.product_id, sum(i.amount) filter (where i.concept = 'material') as m,
           sum(i.amount) filter (where i.concept <> 'material') as c
    from erp.cost_inputs i where i.month_id = p_month and i.product_id is not null group by i.center_id, i.product_id)
  select x.center_id, x.product_id, sum(coalesce(x.m, 0)), sum(coalesce(x.c, 0))
  from (select * from alloc union all select * from direct) x
  group by x.center_id, x.product_id;
$$;
revoke all on function erp.cost_allocations(uuid) from public, anon, authenticated;

create or replace function erp.cost_month_calc(p_month uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  m erp.cost_months; v_from date; v_to date;
  v_steps jsonb; v_products jsonb; v_scrap jsonb; v_balance jsonb; v_outside numeric; v_out jsonb;
  v_mat numeric; v_conv numeric; v_over numeric; v_prod numeric; v_fin numeric;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  v_from := make_date(m.year, m.month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;

  -- Fase a fase, por producto: lo recibido del centro anterior + lo añadido en el centro = el acumulado
  with recursive
  fl as (
    select f.product_id, f.center_id, c.code as center, c.sort, c.kind, c.out_unit, c.base, f.qty_in, f.qty_out, f.qty_scrap,
           coalesce(a.materials, 0) as materials, coalesce(a.conversion, 0) as conversion,
           row_number() over (partition by f.product_id order by c.sort, c.code) as step
    from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id
    left join erp.cost_allocations(p_month) a on a.center_id = f.center_id and a.product_id = f.product_id
    where f.month_id = p_month),
  chain as (
    select fl.*, 0::numeric as received, fl.materials + fl.conversion as accumulated from fl where fl.step = 1
    union all
    select fl.*, ch.accumulated, ch.accumulated + fl.materials + fl.conversion
    from fl join chain ch on ch.product_id = fl.product_id and fl.step = ch.step + 1)
  select jsonb_agg(jsonb_build_object('product', p.code, 'center', ch.center, 'step', ch.step, 'kind', ch.kind,
           'unit', ch.out_unit, 'base', ch.base, 'qty_in', ch.qty_in, 'qty_out', ch.qty_out, 'qty_scrap', ch.qty_scrap,
           'received', ch.received, 'materials', ch.materials, 'conversion', ch.conversion,
           'added', ch.materials + ch.conversion, 'accumulated', ch.accumulated,
           'unit_cost', case when ch.qty_out > 0 then round(ch.accumulated / ch.qty_out, 6) end)
           order by p.sort, p.code, ch.step) into v_steps
  from chain ch join erp.cost_products p on p.id = ch.product_id;

  -- Por producto: el coste de producción (el acumulado del último centro), las cajas y el coste por caja y por frasco
  select jsonb_agg(y.x order by y.sort, y.code) into v_products from (
    select p.sort, p.code, jsonb_build_object('product', p.code, 'name', p.name, 'name_en', p.name_en, 'jars_per_box', p.jars_per_box,
             'kg_per_jar', p.kg_per_jar, 'sale_price', p.sale_price,
             'cost', (s->>'accumulated')::numeric, 'boxes', (s->>'qty_out')::numeric,
             'per_box', case when (s->>'qty_out')::numeric > 0 then round((s->>'accumulated')::numeric / (s->>'qty_out')::numeric, 6) end,
             'per_jar', case when (s->>'qty_out')::numeric > 0 then round((s->>'accumulated')::numeric / (s->>'qty_out')::numeric / p.jars_per_box, 6) end,
             'sold', (select cs.boxes from erp.cost_sales cs where cs.month_id = p_month and cs.product_id = p.id)) as x
    from erp.cost_products p
    join lateral (select s from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code
                  order by (s->>'step')::int desc limit 1) last on true
    where p.company_id = m.company_id) y;

  -- La merma normal: sus kilos y su coste (al coste por unidad que entra en el centro: lo absorben los kilos buenos)
  select jsonb_agg(jsonb_build_object('product', s->>'product', 'center', s->>'center', 'qty', (s->>'qty_scrap')::numeric,
           'unit_cost', round(((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 6),
           'cost', round((s->>'qty_scrap')::numeric * ((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 2))
           order by t.o) into v_scrap
  from jsonb_array_elements(coalesce(v_steps, '[]')) with ordinality as t(s, o)
  where (s->>'qty_scrap')::numeric > 0 and (s->>'qty_in')::numeric > 0;

  -- Totales de la analítica
  select coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept = 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept <> 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'finished'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'outside'), 0)
  into v_mat, v_conv, v_over, v_outside
  from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month;
  v_prod := v_mat + v_conv + v_over;

  -- Lo no incorporable, por centro y cuenta
  select jsonb_agg(jsonb_build_object('center', c.code, 'account', i.account, 'description', i.description, 'amount', i.amount)
                   order by c.code, i.sort) into v_out
  from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month and c.kind = 'outside';

  -- El cuadre: por cuenta del grupo 6, la analítica frente a la financiera del mes. Cada subcuenta de la financiera va
  -- a la cuenta de la analítica que más se le parece (el prefijo más largo); lo que no encaja sale en «6» (otras).
  with codes as (select distinct i.account as code from erp.cost_inputs i where i.month_id = p_month),
  ana as (select i.account as code, sum(i.amount) as amount from erp.cost_inputs i where i.month_id = p_month group by i.account),
  fin_lines as (
    select g.account_no, sum(l.debit - l.credit) as amount
    from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = m.company_id and e.status = 'posted' and e.entry_type = 'normal'
      and e.posting_date between v_from and v_to and g.account_no like '6%'
    group by g.account_no),
  fin as (
    select coalesce((select c.code from codes c where fl.account_no like c.code || '%' order by length(c.code) desc limit 1), '6') as code,
           sum(fl.amount) as amount
    from fin_lines fl group by 1),
  rows as (
    select coalesce(a.code, f.code) as code, coalesce(a.amount, 0) as analytic, coalesce(f.amount, 0) as financial
    from ana a full join fin f on f.code = a.code)
  select jsonb_agg(jsonb_build_object('account', r.code, 'analytic', r.analytic, 'financial', r.financial,
                   'difference', r.analytic - r.financial,
                   'name', (select g.name from erp.gl_accounts g where g.company_id = m.company_id and g.account_no = r.code limit 1),
                   'name_en', (select g.name_en from erp.gl_accounts g where g.company_id = m.company_id and g.account_no = r.code limit 1))
                   order by r.code), coalesce(sum(r.financial), 0)
  into v_balance, v_fin from rows r;

  return jsonb_build_object(
    'month', jsonb_build_object('id', m.id, 'company_id', m.company_id, 'year', m.year, 'month', m.month, 'status', m.status,
               'from', v_from, 'to', v_to,
               'close_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                               from erp.journal_entries e where e.id = m.close_entry_id),
               'reverse_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                                 from erp.journal_entries e where e.id = m.reverse_entry_id)),
    'steps', coalesce(v_steps, '[]'), 'products', coalesce(v_products, '[]'), 'scrap', coalesce(v_scrap, '[]'),
    'outside', coalesce(v_out, '[]'),
    'totals', jsonb_build_object('materials', v_mat, 'conversion', v_conv, 'overhead', v_over, 'production', v_prod,
               'outside', v_outside, 'analytic', v_prod + v_outside, 'financial', v_fin, 'difference', v_prod + v_outside - v_fin),
    'balance', coalesce(v_balance, '[]'),
    'balanced', coalesce(v_balance, '[]') <> '[]'::jsonb
                and not exists (select 1 from jsonb_array_elements(v_balance) b where (b->>'difference')::numeric <> 0),
    'valuations', coalesce((select jsonb_agg(jsonb_build_object('product', p.code, 'opening_boxes', v.opening_boxes,
                      'opening_value', v.opening_value, 'produced', v.produced, 'production_cost', v.production_cost,
                      'sold', v.sold, 'closing_boxes', v.closing_boxes, 'unit_cost', v.unit_cost, 'closing_value', v.closing_value)
                      order by p.sort, p.code)
                    from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = m.id), '[]'));
end $$;

-- ---------------------------------------------------------------------
-- 4) Cerrar y reabrir el mes: el asiento de variación de existencias de productos terminados (35 / 712)
-- ---------------------------------------------------------------------
create or replace function erp.close_cost_month(p_month uuid)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  m erp.cost_months; calc jsonb; v_fy erp.fiscal_years; v_date date; v_entry uuid; v_no int;
  v_var numeric; v_fg uuid; v_712 uuid; v_case text;
begin
  select * into m from erp.cost_months where id = p_month for update;
  if not found or not erp.can_write(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  if m.status <> 'draft' then raise exception 'This costing month is already closed'; end if;
  v_date := (make_date(m.year, m.month, 1) + interval '1 month' - interval '1 day')::date;
  select * into v_fy from erp.fiscal_years where company_id = m.company_id and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if exists (select 1 from erp.inventory_counts c where c.fiscal_year_id = v_fy.id and c.status = 'posted') then
    raise exception 'The year-end inventory count of % is already posted: undo it before closing a costing month', v_fy.year;
  end if;
  if exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'closed'
             and (x.year, x.month) > (m.year, m.month)) then
    raise exception 'A later costing month is closed: reopen it first';
  end if;
  if exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'draft'
             and (x.year, x.month) < (m.year, m.month)) then
    raise exception 'An earlier costing month is still open: close it first';
  end if;

  calc := erp.cost_month_calc(p_month);
  if not (calc->>'balanced')::boolean then
    raise exception 'The costing does not balance with group 6 of the month (difference %): fix it before closing',
      (select string_agg((b->>'account') || ': ' || (b->>'difference'), ', ') from jsonb_array_elements(calc->'balance') b
       where (b->>'difference')::numeric <> 0);
  end if;
  if jsonb_array_length(calc->'products') = 0 then raise exception 'There is no production in this month'; end if;

  -- Valoración a precio medio ponderado (NRV 10.ª): (valor inicial + coste del mes) / (cajas iniciales + producidas)
  delete from erp.cost_valuations where month_id = m.id;
  insert into erp.cost_valuations (month_id, company_id, product_id, opening_boxes, opening_value, produced, production_cost,
                                   sold, closing_boxes, unit_cost, closing_value)
  select m.id, m.company_id, p.id, o.boxes, o.value, x.boxes, x.cost, coalesce(s.boxes, 0),
         o.boxes + x.boxes - coalesce(s.boxes, 0),
         round((o.value + x.cost) / nullif(o.boxes + x.boxes, 0), 6),
         round((o.boxes + x.boxes - coalesce(s.boxes, 0)) * (o.value + x.cost) / nullif(o.boxes + x.boxes, 0), 2)
  from erp.cost_products p
  join lateral (select (j->>'boxes')::numeric as boxes, (j->>'cost')::numeric as cost
                from jsonb_array_elements(calc->'products') j where j->>'product' = p.code) x on true
  left join erp.cost_sales s on s.month_id = m.id and s.product_id = p.id
  cross join lateral (
    select coalesce((select v.closing_boxes from erp.cost_valuations v join erp.cost_months pm on pm.id = v.month_id
                     where v.product_id = p.id and pm.status = 'closed' order by pm.year desc, pm.month desc limit 1), 0) as boxes,
           coalesce((select v.closing_value from erp.cost_valuations v join erp.cost_months pm on pm.id = v.month_id
                     where v.product_id = p.id and pm.status = 'closed' order by pm.year desc, pm.month desc limit 1), 0) as value) o
  where p.company_id = m.company_id;
  if exists (select 1 from erp.cost_valuations where month_id = m.id and closing_boxes < 0) then
    raise exception 'More boxes sold than available: check the sales of the month';
  end if;

  -- El asiento: la variación de las existencias finales frente a las iniciales
  select coalesce(sum(closing_value - opening_value), 0) into v_var from erp.cost_valuations where month_id = m.id;
  if v_var <> 0 then
    select id into v_fg from erp.gl_accounts where company_id = m.company_id and account_type = 'posting' and account_no like '350%' order by account_no limit 1;
    if v_fg is null then v_fg := erp.create_posting_account(m.company_id, rpad('350', (select posting_account_digits from erp.companies where id = m.company_id) - 1, '0') || '1', 'Productos terminados'); end if;
    select id into v_712 from erp.gl_accounts where company_id = m.company_id and account_type = 'posting' and account_no like '712%' order by account_no limit 1;
    if v_712 is null then v_712 := erp.create_posting_account(m.company_id, rpad('712', (select posting_account_digits from erp.companies where id = m.company_id) - 1, '0') || '1', 'Variación de existencias de productos terminados'); end if;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
    values (m.company_id, v_fy.id, v_date, 'Variación de existencias de productos terminados · costes ' || lpad(m.month::text, 2, '0') || '/' || m.year)
    returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
      (v_entry, m.company_id, 1, case when v_var > 0 then v_fg else v_712 end, abs(v_var), 0, 'Existencias finales a precio medio ponderado'),
      (v_entry, m.company_id, 2, case when v_var > 0 then v_712 else v_fg end, 0, abs(v_var), 'Existencias finales a precio medio ponderado');
    update erp.cost_months set close_entry_id = v_entry where id = m.id;   -- antes de contabilizar: ya no es un asiento manual
    v_no := erp.post_entry(v_entry);
  end if;
  update erp.cost_months set status = 'closed', closed_at = now(), close_entry_id = v_entry where id = m.id;

  -- Si la empresa es la de un caso, el asiento cuenta como el paso «cerrar el mes» de su lista
  select case_key into v_case from erp.companies where id = m.company_id;
  if v_entry is not null and v_case is not null then
    insert into erp.case_entries (company_id, n, entry_id)
    select m.company_id, s.n, v_entry from erp.case_steps s where s.case_key = v_case and s.screen = 'cost_month'
    on conflict do nothing;
  end if;
  return jsonb_build_object('month_id', m.id, 'entry_no', v_no, 'amount', v_var);
end $$;

create or replace function erp.reopen_cost_month(p_month uuid)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare m erp.cost_months; v_rev uuid; v_no int; v_date date;
begin
  select * into m from erp.cost_months where id = p_month for update;
  if not found or not erp.can_write(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  if m.status <> 'closed' then raise exception 'This costing month is not closed'; end if;
  if exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'closed'
             and (x.year, x.month) > (m.year, m.month)) then
    raise exception 'A later costing month is closed: reopen it first';
  end if;
  if m.close_entry_id is not null then
    select posting_date into v_date from erp.journal_entries where id = m.close_entry_id;
    v_no := erp.adjust_reverse(m.close_entry_id, v_date, 'Mes de costes reabierto');
    select reversed_by into v_rev from erp.journal_entries where id = m.close_entry_id;
    delete from erp.case_entries where entry_id = m.close_entry_id;
  end if;
  delete from erp.cost_valuations where month_id = m.id;
  update erp.cost_months set status = 'draft', closed_at = null, reverse_entry_id = v_rev where id = m.id;
  return jsonb_build_object('month_id', m.id, 'entry_no', v_no);
end $$;

revoke all on function erp.save_cost_setup(jsonb), erp.save_cost_month(jsonb), erp.cost_month_calc(uuid),
  erp.close_cost_month(uuid), erp.reopen_cost_month(uuid) from public, anon;
grant execute on function erp.save_cost_setup(jsonb), erp.save_cost_month(jsonb), erp.cost_month_calc(uuid),
  erp.close_cost_month(uuid), erp.reopen_cost_month(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 5) Cuentas controladas: la 35 y la 712, del inventario del cierre y de costes; nadie más
-- ---------------------------------------------------------------------
insert into erp.control_rules (account_prefix, modules, side, note, note_en) values
('35',  '{inventory,costs}', 'both', 'Productos terminados: los mueve el inventario del cierre o el cierre del mes de costes.',
        'Finished goods: posted by the year-end count or by the close of a costing month.'),
('712', '{inventory,costs}', 'both', 'Variación de existencias de productos terminados: la contabiliza el inventario del cierre o el cierre del mes de costes.',
        'Change in finished goods: posted by the year-end count or by the close of a costing month.')
on conflict (account_prefix) do update set modules = excluded.modules, side = excluded.side, note = excluded.note, note_en = excluded.note_en;

-- ---------------------------------------------------------------------
-- 6) Funciones que ya existían y cambian
-- ---------------------------------------------------------------------
-- 0111 · el asiento del cierre de un mes de costes no es manual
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
     and not exists (select 1 from erp.cost_months cm where cm.close_entry_id = e.id)   -- v0.72.0: costes
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- 0111 · el cierre de un mes de costes, con su origen
CREATE OR REPLACE FUNCTION erp.entry_source(e erp.journal_entries)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select
        CASE
            WHEN e.import_batch_id IS NOT NULL THEN 'import'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.invoices i
              WHERE (i.entry_id = e.id))) THEN 'invoice'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.tax_settlements s
              WHERE ((s.entry_id = e.id) OR (s.entry_id = e.reversal_of)))) THEN 'settlement'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.year_closings c
              WHERE (((COALESCE(e.reversal_of, e.id) = c.closing_pl_entry_id) OR (COALESCE(e.reversal_of, e.id) = c.closing_entry_id)) OR (COALESCE(e.reversal_of, e.id) = c.opening_entry_id)))) THEN 'closing'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.accruals ac
              WHERE ((COALESCE(e.reversal_of, e.id) = ac.entry_id) OR (COALESCE(e.reversal_of, e.id) = ac.reversal_entry_id)))) THEN 'accrual'::text
            WHEN ((EXISTS ( SELECT 1
               FROM erp.receivable_impairments ri
              WHERE ((COALESCE(e.reversal_of, e.id) = ri.entry_id) OR (COALESCE(e.reversal_of, e.id) = ri.end_entry_id)))) OR (EXISTS ( SELECT 1
               FROM erp.receivable_writeoffs w
              WHERE (w.entry_id = COALESCE(e.reversal_of, e.id))))) THEN 'impairment'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.provision_movements pm
              WHERE (pm.entry_id = COALESCE(e.reversal_of, e.id)))) THEN 'provision'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.inventory_counts ic
              WHERE (ic.entry_id = COALESCE(e.reversal_of, e.id)))) THEN 'inventory'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.corporate_tax_returns ct
              WHERE ((COALESCE(e.reversal_of, e.id) = ct.current_entry_id) OR (COALESCE(e.reversal_of, e.id) = ct.deferred_entry_id)))) THEN 'corporate_tax'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.equity_operations eo
              WHERE (COALESCE(e.reversal_of, e.id) = ANY (eo.entry_ids)))) THEN 'equity'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.loan_events le
              WHERE (le.entry_id = COALESCE(e.reversal_of, e.id)))) THEN 'financing'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.grant_events ge
              WHERE (ge.entry_id = COALESCE(e.reversal_of, e.id)))) THEN 'grant'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.payroll_runs pr
              WHERE (((COALESCE(e.reversal_of, e.id) = pr.entry_id) OR (COALESCE(e.reversal_of, e.id) = pr.net_payment_entry_id)) OR (COALESCE(e.reversal_of, e.id) = pr.ss_payment_entry_id)))) THEN 'payroll'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.payments py
              WHERE ((NOT py.linked) AND ((py.entry_id = e.id) OR (py.cancel_entry_id = e.id))))) THEN 'payment'::text
            WHEN ((EXISTS ( SELECT 1
               FROM erp.asset_depreciations d
              WHERE (d.entry_id = COALESCE(e.reversal_of, e.id)))) OR (EXISTS ( SELECT 1
               FROM erp.fixed_assets fa
              WHERE (fa.disposal_entry_id = COALESCE(e.reversal_of, e.id)))) OR (EXISTS ( SELECT 1
               FROM erp.asset_events ae
              WHERE (ae.entry_id = COALESCE(e.reversal_of, e.id))))) THEN 'asset'::text
            WHEN (EXISTS ( SELECT 1
               FROM erp.cost_months cm
              WHERE ((COALESCE(e.reversal_of, e.id) = cm.close_entry_id) OR (e.id = cm.reverse_entry_id) OR (e.reversed_by = cm.reverse_entry_id)))) THEN 'costs'::text
            WHEN (e.reversal_of IS NOT NULL) THEN 'reversal'::text
            ELSE 'manual'::text
        END;
$function$
;

-- 0111 · el asiento del cierre de un mes de costes solo se deshace reabriendo el mes
CREATE OR REPLACE FUNCTION erp.tg_entry_adjust_reverse()
 RETURNS trigger
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
begin
  if new.reversal_of is not null and coalesce(current_setting('erp.adjust_engine', true), '') <> 'on' then
    if exists (select 1 from erp.accruals where new.reversal_of in (entry_id, reversal_entry_id)) then
      raise exception 'This entry belongs to an accrual: undo it from Year-end adjustments';
    end if;
    if exists (select 1 from erp.receivable_impairments where new.reversal_of in (entry_id, end_entry_id))
       or exists (select 1 from erp.receivable_writeoffs where entry_id = new.reversal_of) then
      raise exception 'This entry belongs to a receivable impairment: undo it from Year-end adjustments';
    end if;
    -- v0.37.0: provisiones
    if exists (select 1 from erp.provision_movements where entry_id = new.reversal_of) then
      raise exception 'This entry belongs to a provision: undo it from Year-end adjustments';
    end if;
    -- v0.37.0: inventario del cierre
    if exists (select 1 from erp.inventory_counts where entry_id = new.reversal_of) then
      raise exception 'This entry belongs to an inventory count: undo it from Year-end adjustments';
    end if;
    -- v0.41.0: Impuesto sobre Sociedades
    if exists (select 1 from erp.corporate_tax_returns where new.reversal_of in (current_entry_id, deferred_entry_id)) then
      raise exception 'This entry belongs to the corporate income tax: undo it from Corporate tax';
    end if;
    -- v0.42.0: operaciones societarias
    if exists (select 1 from erp.equity_operations where new.reversal_of = any (entry_ids)) then
      raise exception 'This entry belongs to an equity operation: undo it from Equity operations';
    end if;
    -- v0.43.0: préstamos y arrendamiento financiero
    if exists (select 1 from erp.loan_events where entry_id = new.reversal_of) then
      raise exception 'This entry belongs to a loan or finance lease: undo it from Financing';
    end if;
    -- v0.44.0: subvenciones
    if exists (select 1 from erp.grant_events where entry_id = new.reversal_of) then
      raise exception 'This entry belongs to a grant: undo it from Grants';
    end if;
    -- v0.38.0: nóminas y sus pagos
    if exists (select 1 from erp.payroll_runs where new.reversal_of in (entry_id, net_payment_entry_id, ss_payment_entry_id)) then
      raise exception 'This entry belongs to a payroll: undo it from Payroll';
    end if;
    -- v0.72.0: el cierre de un mes de costes
    if exists (select 1 from erp.cost_months where close_entry_id = new.reversal_of) then
      raise exception 'This entry belongs to a costing month: undo it by reopening the month in Costs';
    end if;
  end if;
  return new;
end $function$
;
-- ---------------------------------------------------------------------
-- 7) El caso «Salsas Laurisilva, S. L. (ficticia)»: enero de 2026, IGIC 7 %
-- ---------------------------------------------------------------------
insert into erp.cases (key, sort, title, title_en, description, description_en, tax_territory, legal_form, year, company_name) values
('salsas_laurisilva', 20, 'Salsas Laurisilva, S. L. (ficticia) · el coste de un frasco, fase a fase',
 'Salsas Laurisilva, S. L. (fictitious) · the cost of a jar, stage by stage',
 'Fábrica de mojos de Tenerife (IGIC del 7 %), enero de 2026: compras, nóminas, suministros, amortización y ventas en la financiera, y en la analítica cinco centros en cadena (recepción, molienda, envasado, etiquetado y terminado) por los que pasan tres mojos. Al cerrar el mes, el coste por caja a precio medio ponderado y el asiento de variación de existencias (35 / 712). En «hasta el cierre», el parte queda en borrador para cerrarlo tú.',
 'A mojo sauce factory in Tenerife (7 % IGIC), January 2026: purchases, payroll, utilities, depreciation and sales in financial accounting, and in cost accounting five chained centres (receiving, grinding, filling, labelling and finished goods) that three sauces go through. At month end, the cost per box at weighted average and the change in inventories entry (35 / 712). In «until closing», the month is left as a draft for you to close.',
 'canary_islands', 'sl', 2026, 'Salsas Laurisilva, S. L. (ficticia)')
on conflict (key) do update set sort = excluded.sort, title = excluded.title, title_en = excluded.title_en, description = excluded.description,
  description_en = excluded.description_en, tax_territory = excluded.tax_territory, legal_form = excluded.legal_form, year = excluded.year,
  company_name = excluded.company_name;

delete from erp.case_steps where case_key = 'salsas_laurisilva';
insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 1, 'year', '1 de enero', '1 January', 'Constitución con 60.000 € de capital', 'Incorporation with €60,000 of share capital',
 '572 a 100 · 60.000', 'La sociedad nace con el capital desembolsado en el banco.', 'The company starts with the capital paid into the bank.', 'equity', null),
('salsas_laurisilva', 2, 'year', '1 de enero', '1 January', 'Compra del molino y de la envasadora', 'Purchase of the grinder and the filling machine',
 '213 y 472 a 523', 'Dos máquinas de diez años de vida útil: su amortización mensual (400 € y 500 €) es coste de los centros de molienda y de envasado.',
 'Two machines with a ten-year useful life: their monthly depreciation (€400 and €500) is a cost of the grinding and filling centres.', 'assets', null),
('salsas_laurisilva', 3, 'year', '5 y 7 de enero', '5 and 7 January', 'Compras de materias primas y envases', 'Purchases of raw materials and packaging',
 '601 / 602 y 472 a 400 · 16.255', 'Verdura, aceite, vinagre y especias (601); frascos, etiquetas y cajas (602). En la analítica, cada material va a su centro y a su producto.',
 'Vegetables, oil, vinegar and spices (601); jars, labels and boxes (602). In cost accounting, each material goes to its centre and product.', 'invoices', null),
('salsas_laurisilva', 4, 'year', '31 de enero', '31 January', 'Suministros y gestoría', 'Utilities and accounting services',
 '628 y 623 y 472 a 410 (y 4751)', 'Agua y energía (628) van a los centros de producción; la gestoría (623) es de administración: no es coste de producción.',
 'Water and energy (628) go to the production centres; the accounting firm (623) is administration: not a production cost.', 'invoices', null),
('salsas_laurisilva', 5, 'year', '31 de enero', '31 January', 'Nóminas de enero', 'January payroll',
 '640 y 642 a 572 · 13.100', 'Simplificación de la capa 1: sueldos y Seguridad Social juntos en el grupo 64, pagados en el mes. Cada centro recibe su mano de obra; la de administración (2.000 €) va a la PyG.',
 'Layer 1 simplification: wages and social security together in group 64, paid in the month. Each centre gets its labour; administration (€2,000) goes to the P&L.', 'entries', null),
('salsas_laurisilva', 6, 'year', '31 de enero', '31 January', 'Seguro de la fábrica', 'Factory insurance',
 '625 a 572 · 450', 'Es general de fábrica y no se puede asignar a un centro: va al centro Terminado y se reparte por cajas producidas.',
 'It is a general factory cost that cannot be assigned to a centre: it goes to the Finished goods centre and is spread by boxes produced.', 'entries', null),
('salsas_laurisilva', 7, 'year', '31 de enero', '31 January', 'Amortización de enero', 'January depreciation',
 '681 a 281 · 900', 'La amortización de cada máquina es coste del centro donde trabaja.', 'Each machine depreciation is a cost of the centre where it works.', 'assets', null),
('salsas_laurisilva', 8, 'year', 'Enero', 'January', 'Ventas de enero', 'January sales',
 '430 a 701 y 477 · 48.860', '780 cajas vendidas: 350 de rojo, 280 de verde y 150 de picón. Quedan 120 cajas en el almacén.',
 '780 boxes sold: 350 red, 280 green and 150 hot. 120 boxes remain in the warehouse.', 'invoices', null),
('salsas_laurisilva', 9, 'closing', '31 de enero', '31 January', 'Cerrar el mes de costes', 'Close the costing month',
 '350 a 712 · 4.023,25', 'Si la analítica cuadra con el grupo 6, las 120 cajas del almacén se valoran a precio medio ponderado (NRV 10.ª) y la variación de existencias pasa a la financiera.',
 'If cost accounting balances with group 6, the 120 boxes in the warehouse are valued at weighted average cost (NRV 10) and the change in inventories goes to financial accounting.', 'cost_month', null);

-- El cargador (lo llama erp.load_case, que ya ha comprobado quién lo carga y que la empresa está vacía)
create or replace function erp.cost_case_salsas(e uuid, p_mode text)
returns void language plpgsql set search_path = erp, public set jit = off as $$
declare
  c text; agri uuid; dist uuid; envs uuid; maq uuid; sumi uuid; gest uuid; cli1 uuid; cli2 uuid;
  f uuid; v_month uuid;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) or exists (select 1 from erp.cost_months m where m.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '60100001:Compras de materias primas', '60200001:Compras de otros aprovisionamientos',
    '62300001:Gestoría', '62500001:Primas de seguros', '62800001:Suministros', '64000001:Sueldos y salarios',
    '64200001:Seguridad Social a cargo de la empresa', '70100001:Ventas de productos terminados', '21300001:Molino',
    '21300002:Envasadora', '35000001:Productos terminados', '71200001:Variación de existencias de productos terminados'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  select partner_id into agri from erp.create_partner(e, 'vendor',   'Agrícola Ficticia del Valle SL',     'B38101010');
  select partner_id into dist from erp.create_partner(e, 'vendor',   'Distribuciones Ficticias Atlánticas SL', 'B38102026');
  select partner_id into envs from erp.create_partner(e, 'vendor',   'Envases Ficticios Canarios SL',     'B38103032');
  select partner_id into maq  from erp.create_partner(e, 'vendor',   'Maquinaria Industrial Ficticia SL', 'B38104048');
  select partner_id into sumi from erp.create_partner(e, 'creditor', 'Suministros Ficticios del Norte SL', 'B38105052');
  select partner_id into gest from erp.create_partner(e, 'creditor', 'Gestoría Ficticia Rivero',          erp.syn_nif(38201020));
  select partner_id into cli1 from erp.create_partner(e, 'customer', 'Supermercados Ficticios Isleños SL', 'B38106068');
  select partner_id into cli2 from erp.create_partner(e, 'customer', 'Tienda Gourmet Ficticia SL',        'B38107074');

  -- 1. Constitución
  perform erp.equity_incorporation(jsonb_build_object('company_id', e, 'date', '2026-01-01', 'capital', 60000, 'bank_account_no', '57200001'));
  perform erp.case_mark(e, 1);
  -- 2. Las dos máquinas: factura y ficha de inmovilizado (10 años: 400 € y 500 € al mes)
  f := erp.case_invoice(e, 'purchase', maq, '2026-01-01', 'MQ-1', 'Molino y envasadora',
         '[{"account_no": "21300001", "amount": 48000, "tax_code": "IGIC7", "description": "Molino"},
           {"account_no": "21300002", "amount": 60000, "tax_code": "IGIC7", "description": "Envasadora"}]');
  perform erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Molino', 'asset_account_no', '21300001', 'cost', 48000,
    'useful_life_months', 120, 'start_date', '2026-01-01', 'acquisition_date', '2026-01-01', 'invoice_id', f));
  perform erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Envasadora', 'asset_account_no', '21300002', 'cost', 60000,
    'useful_life_months', 120, 'start_date', '2026-01-01', 'acquisition_date', '2026-01-01', 'invoice_id', f));
  perform erp.case_mark(e, 2);
  -- 3. Compras de materiales (601 y 602)
  perform erp.case_invoice(e, 'purchase', agri, '2026-01-05', 'AG-1', 'Verdura de enero',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC7", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1600, "tax_code": "IGIC7", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 1200, "tax_code": "IGIC7", "description": "Pimienta picona · 200 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-01-05', 'DA-1', 'Aceite, vinagre y especias de enero',
    '[{"account_no": "60100001", "amount": 6225, "tax_code": "IGIC7", "description": "Aceite · 1.245 kg"},
      {"account_no": "60100001", "amount": 330, "tax_code": "IGIC7", "description": "Vinagre · 330 kg"},
      {"account_no": "60100001", "amount": 1080, "tax_code": "IGIC7", "description": "Sal y especias · 135 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-01-07', 'EN-1', 'Envases de enero',
    '[{"account_no": "60200001", "amount": 3240, "tax_code": "IGIC7", "description": "Frasco y tapa · 10.800 u"},
      {"account_no": "60200001", "amount": 540, "tax_code": "IGIC7", "description": "Etiqueta · 10.800 u"},
      {"account_no": "60200001", "amount": 540, "tax_code": "IGIC7", "description": "Caja de cartón · 900 u"}]');
  perform erp.case_mark(e, 3);
  -- 4. Suministros (628) y gestoría (623, con retención)
  perform erp.case_invoice(e, 'purchase', sumi, '2026-01-31', 'SU-1', 'Suministros de enero',
    '[{"account_no": "62800001", "amount": 200, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 890, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 180, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-01-31', 'GE-1', 'Gestoría de enero',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 4);
  -- 5. Nóminas (simplificado: sueldos y Seguridad Social, pagados en el mes)
  perform erp.case_entry(e, '2026-01-31', 'Nóminas de enero (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 10000, 0], ["64200001", 3100, 0], ["57200001", 0, 13100]]');
  perform erp.case_mark(e, 5);
  -- 6. Seguro de la fábrica, exento
  perform erp.case_entry(e, '2026-01-31', 'Seguro de la fábrica · enero', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 6);
  -- 7. Amortización de enero
  perform erp.post_depreciation(e, '2026-01-31');
  perform erp.case_mark(e, 7);
  -- 8. Ventas de enero
  perform erp.case_invoice(e, 'sale', cli1, '2026-01-20', null, 'Mojos · enero',
    '[{"account_no": "70100001", "amount": 21000, "tax_code": "IGIC7", "description": "Mojo rojo · 350 cajas"},
      {"account_no": "70100001", "amount": 17360, "tax_code": "IGIC7", "description": "Mojo verde · 280 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-01-25', null, 'Mojo picón · enero',
    '[{"account_no": "70100001", "amount": 10500, "tax_code": "IGIC7", "description": "Mojo picón · 150 cajas"}]');
  perform erp.case_mark(e, 8);

  -- La analítica: centros y productos
  perform erp.save_cost_setup(jsonb_build_object('company_id', e,
    'centers', '[
      {"code": "01", "name": "Recepción y limpieza", "name_en": "Receiving and cleaning", "kind": "production", "sort": 10, "out_unit": "kg", "base": "in",
       "description": "Lava, limpia y pesa la verdura (merma normal del 10 %)", "description_en": "Washes, cleans and weighs the vegetables (10 % normal scrap)"},
      {"code": "02", "name": "Molienda y mezcla", "name_en": "Grinding and mixing", "kind": "production", "sort": 20, "out_unit": "kg", "base": "out",
       "description": "Muele y mezcla con aceite, vinagre y especias", "description_en": "Grinds and mixes with oil, vinegar and spices"},
      {"code": "03", "name": "Envasado", "name_en": "Filling", "kind": "production", "sort": 30, "out_unit": "jar", "base": "out",
       "description": "Llena y tapa los frascos de 250 g", "description_en": "Fills and caps the 250 g jars"},
      {"code": "04", "name": "Etiquetado y embalado", "name_en": "Labelling and packing", "kind": "production", "sort": 40, "out_unit": "box", "base": "out",
       "description": "Dos procesos en un centro: etiqueta y mete 12 frascos en cada caja", "description_en": "Two processes in one centre: labels and packs 12 jars per box"},
      {"code": "05", "name": "Terminado", "name_en": "Finished goods", "kind": "finished", "sort": 50, "out_unit": "box", "base": "in",
       "description": "Recibe lo acabado y acumula lo general de fábrica que no se puede asignar", "description_en": "Receives finished goods and collects the general factory costs that cannot be assigned"},
      {"code": "47", "name": "Mermas", "name_en": "Scrap", "kind": "scrap", "sort": 60,
       "description": "Los kilos perdidos y su coste (informativo)", "description_en": "The kilos lost and their cost (for information)"},
      {"code": "90", "name": "Administración (no incorporable)", "name_en": "Administration (not a production cost)", "kind": "outside", "sort": 90,
       "description": "Lo que no es coste de producción: va a la PyG", "description_en": "What is not a production cost: it goes to the P&L"}]'::jsonb,
    'products', '[
      {"code": "R", "name": "Mojo rojo", "name_en": "Red mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 60},
      {"code": "V", "name": "Mojo verde", "name_en": "Green mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 62},
      {"code": "P", "name": "Mojo picón", "name_en": "Hot mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 70}]'::jsonb));

  -- El parte de enero
  v_month := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 1,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 400, "unit": "kg", "amount": 1600},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 200, "unit": "kg", "amount": 1200},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 200},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2700},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 405, "unit": "kg", "amount": 2025},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 300, "unit": "kg", "amount": 1500},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 45, "unit": "kg", "amount": 360},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 30, "unit": "kg", "amount": 240},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 3000},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 650},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3600, "unit": "unit", "amount": 1080},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 2400, "unit": "unit", "amount": 720},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2500},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 240},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3600, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 2400, "unit": "unit", "amount": 120},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 300, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 200, "unit": "unit", "amount": 120},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1800},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 180},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1800},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 400, "qty_out": 360, "qty_scrap": 40},
      {"center": "01", "product": "P", "qty_in": 200, "qty_out": 180, "qty_scrap": 20},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 360, "qty_out": 900},
      {"center": "02", "product": "P", "qty_in": 180, "qty_out": 600},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 900, "qty_out": 3600},
      {"center": "03", "product": "P", "qty_in": 600, "qty_out": 2400},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3600, "qty_out": 300},
      {"center": "04", "product": "P", "qty_in": 2400, "qty_out": 200},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 300, "qty_out": 300},
      {"center": "05", "product": "P", "qty_in": 200, "qty_out": 200}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 350}, {"product": "V", "boxes": 280}, {"product": "P", "boxes": 150}]'::jsonb));

  -- 9. Cerrar el mes (en «hasta el cierre», lo hace quien estudia)
  if p_mode = 'full' then perform erp.close_cost_month(v_month); end if;
end $$;
revoke all on function erp.cost_case_salsas(uuid, text) from public, anon;
grant execute on function erp.cost_case_salsas(uuid, text) to authenticated;

-- 0111 · la versión de la 0067 con el caso de costes «salsas_laurisilva»
create or replace function erp.load_case(p_company uuid, p_case text default 'taller_atlantico', p_mode text default 'full')
returns jsonb language plpgsql set search_path = erp, public as $$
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
end $$;

revoke execute on function erp.load_case(uuid, text, text) from anon, public;
grant execute on function erp.load_case(uuid, text, text) to authenticated;

-- 0111 · el borrado de la empresa, con las tablas de costes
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
  delete from erp.cost_months            where company_id = p_company;   -- v0.72.0 (el parte y la valoración, en cascada)
  delete from erp.cost_centers           where company_id = p_company;   -- v0.72.0
  delete from erp.cost_products          where company_id = p_company;   -- v0.72.0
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
  delete from erp.memory_notes    where company_id = p_company;   -- 0110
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
