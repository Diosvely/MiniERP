-- =====================================================================
-- 0113 · v0.74.0 · COSTES III: la ficha de costo, las desviaciones y la subactividad (ADR 0085)
-- ---------------------------------------------------------------------
-- Diseño v0.74.0 (12-12-2026), capa 3 del plan de costes, sobre las capas 1 y 2 (0111 y 0112, ADR 0083 y 0084).
-- Método de Diosvely: una ficha de costo por producto (norma de consumo × precio estándar), fijada una vez al año, y
-- las desviaciones por cantidad y por precio, resumidas por centro y por producto.
--   · Capacidad normal por centro (cost_centers.normal_capacity, en la unidad base del centro).
--   · Cada coste de conversión, fijo o variable (cost_inputs.behavior). Si el parte no lo dice: la mano de obra, la
--     amortización (68) y el seguro (625) son fijos; el resto (agua, energía, otros), variable.
--   · La ficha anual: cost_standard_rates (costes fijos de un mes tipo y coste variable por unidad de cada centro: tasa
--     estándar = fijos / capacidad normal + variable) y cost_standards (por producto y centro, la norma por caja de cada
--     material con su precio estándar y la de la base del centro, que se valora a la tasa estándar).
--   · SUBACTIVIDAD (Resolución ICAC de 14-04-2015, norma 4.ª.2.b): costes fijos reales del centro × (1 − actividad real
--     / capacidad normal), solo si la actividad es menor. Es gasto del periodo: no entra en el coste del producto (se
--     resta de la conversión que se reparte) y se queda en la PyG. Sin sobreactividad.
--   · La actividad real y la base de reparto son el TRABAJO HECHO EN EL MES: lo terminado + lo que queda en curso según
--     su avance − lo que ya traía hecho la producción en curso inicial. Con la inicial en 0 (enero y febrero) es lo de
--     la capa 2.
--   · DESVIACIONES en erp.cost_month_calc, por centro, producto y tipo (el estándar, sobre el trabajo hecho en el mes):
--       materiales, precio:     (precio real − estándar) × cantidad real
--       materiales, cantidad:   (cantidad real − norma × trabajo del mes) × precio estándar
--       conversión, presupuesto: coste real − subactividad − tasa estándar × actividad real
--     La merma anormal (capa 2) se enseña como desviación de rendimiento, que ya va a la PyG.
--   · La valoración sigue a coste real (capas 1 y 2) menos la subactividad: el estándar sirve para analizar.
--   · Caso «Salsas Laurisilva»: la ficha 2026, las capacidades y MARZO en borrador (se cierra después de febrero).
-- Pruebas: fase 97 (nueva); las fases 95 y 96 siguen con las mismas cifras. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Columnas y tablas nuevas
-- ---------------------------------------------------------------------
alter table erp.cost_centers add column if not exists normal_capacity numeric(14, 3) check (normal_capacity > 0);
comment on column erp.cost_centers.normal_capacity is 'Normal capacity of the centre per month, in its base unit (ICAC 14-04-2015, rule 4.2.b): below it, the idle part of the fixed costs goes to the P&L';

alter table erp.cost_inputs add column if not exists behavior text check (behavior in ('fixed', 'variable'));
comment on column erp.cost_inputs.behavior is 'Conversion costs: fixed or variable (materials: null). Subactivity is measured with the fixed costs';

create table if not exists erp.cost_standard_rates (
  company_id     uuid not null references erp.companies (id) on delete cascade,
  year           int  not null,
  center_id      uuid not null references erp.cost_centers (id) on delete cascade,
  fixed_cost     numeric(14, 2) not null default 0 check (fixed_cost >= 0),      -- costes fijos de un mes tipo
  variable_rate  numeric(14, 6) not null default 0 check (variable_rate >= 0),   -- coste variable por unidad de la base
  primary key (company_id, year, center_id)
);
comment on table erp.cost_standard_rates is 'Annual standard conversion rate of each centre: fixed costs of a normal month / normal capacity + variable cost per unit';

create table if not exists erp.cost_standards (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  year        int  not null,
  product_id  uuid not null references erp.cost_products (id) on delete cascade,
  center_id   uuid not null references erp.cost_centers (id) on delete cascade,
  kind        text not null check (kind in ('material', 'conversion')),
  concept     text not null,                     -- material: la descripción del parte; conversión: «conversion»
  unit        text,
  norm        numeric(14, 6) not null check (norm >= 0),   -- por caja: kg, frascos… o unidades de la base del centro
  std_price   numeric(14, 6) check (std_price >= 0),       -- material: precio estándar; conversión: null (la tasa del centro)
  sort        int not null default 0,
  unique (company_id, year, product_id, center_id, kind, concept)
);
comment on table erp.cost_standards is 'Annual standard cost card: per product and centre, the standard quantity per box of each material and of the centre base, and its standard price';
create index if not exists cost_standard_rates_center_idx on erp.cost_standard_rates (center_id);
create index if not exists cost_standards_company_idx on erp.cost_standards (company_id);
create index if not exists cost_standards_product_idx on erp.cost_standards (product_id);
create index if not exists cost_standards_center_idx on erp.cost_standards (center_id);

do $$ declare t text; begin
  foreach t in array array['cost_standard_rates', 'cost_standards'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- Fijo o variable, si el parte no lo dice (interna): mano de obra, amortización y seguro, fijos; lo demás, variable
create or replace function erp.cost_default_behavior(p_concept text, p_account text)
returns text language sql immutable as $$
  select case when p_concept = 'material' then null
              when p_concept = 'labour' or p_account like '68%' or p_account like '625%' then 'fixed'
              else 'variable' end;
$$;
revoke all on function erp.cost_default_behavior(text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) Datos maestros, parte del mes y ficha de costo
-- ---------------------------------------------------------------------
-- v0.74.0: cada centro puede traer su capacidad normal (normal_capacity)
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
    insert into erp.cost_centers (company_id, code, name, name_en, description, description_en, kind, sort, out_unit, base,
                                  normal_scrap_pct, normal_capacity)
    values (v_company, upper(btrim(c->>'code')), btrim(c->>'name'), nullif(btrim(c->>'name_en'), ''),
            nullif(btrim(c->>'description'), ''), nullif(btrim(c->>'description_en'), ''), c->>'kind',
            coalesce((c->>'sort')::int, 0), nullif(c->>'out_unit', ''), nullif(c->>'base', ''),
            (nullif(c->>'normal_scrap_pct', ''))::numeric, (nullif(c->>'normal_capacity', ''))::numeric)
    on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en,
      description = excluded.description, description_en = excluded.description_en, kind = excluded.kind,
      sort = excluded.sort, out_unit = excluded.out_unit, base = excluded.base, normal_scrap_pct = excluded.normal_scrap_pct,
      normal_capacity = excluded.normal_capacity;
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
-- v0.73.0: cada flujo puede traer la producción en curso final (wip_qty, wip_pct); qty_scrap es la merma total.
-- v0.74.0: cada coste de conversión puede traer si es fijo o variable (behavior); si no, la regla de siempre.
create or replace function erp.save_cost_month(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int;
  v_month int := (p->>'month')::int;
  m erp.cost_months; c jsonb; v_center erp.cost_centers; v_prod uuid; i int := 0; v_wq numeric; v_wp numeric; v_beh text;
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
      v_beh := case when c->>'concept' = 'material' then null
                    else coalesce(nullif(c->>'behavior', ''), erp.cost_default_behavior(c->>'concept', btrim(c->>'account'))) end;
      if v_beh is not null and v_beh not in ('fixed', 'variable') then raise exception 'A conversion cost is fixed or variable (not %)', v_beh; end if;
      insert into erp.cost_inputs (month_id, company_id, center_id, product_id, account, concept, description, quantity, unit, amount, sort, behavior)
      values (m.id, v_company, v_center.id, v_prod, btrim(c->>'account'), c->>'concept', btrim(c->>'description'),
              (c->>'quantity')::numeric, nullif(c->>'unit', ''), round((c->>'amount')::numeric, 2), i, v_beh);
    end loop;
  end if;

  if p ? 'flows' then
    delete from erp.cost_flows where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'flows') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      v_wq := coalesce((nullif(c->>'wip_qty', ''))::numeric, 0);
      v_wp := coalesce((nullif(c->>'wip_pct', ''))::numeric, 0);
      if v_wq > 0 and v_center.kind <> 'production' then
        raise exception 'Work in progress stays in a production centre (not in %)', v_center.code;
      end if;
      if v_wq = 0 then v_wp := 0; end if;
      insert into erp.cost_flows (month_id, company_id, center_id, product_id, qty_in, qty_out, qty_scrap, wip_qty, wip_pct)
      values (m.id, v_company, v_center.id, v_prod, (c->>'qty_in')::numeric, (c->>'qty_out')::numeric,
              coalesce((c->>'qty_scrap')::numeric, 0), v_wq, v_wp);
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

-- La ficha de costo de un año (interna, sin comprobar permisos: la llaman save_cost_standards y el caso). Sustituye
-- la del año: rates [{center, fixed_cost, variable_rate}] y lines [{product, center, kind, concept, unit, norm, std_price}]
create or replace function erp.cost_put_standards(v_company uuid, v_year int, p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare c jsonb; v_center erp.cost_centers; v_prod uuid; n_r int := 0; n_l int := 0;
begin
  if v_year is null then raise exception 'Choose the year of the standard cost card'; end if;
  if p ? 'rates' then
    delete from erp.cost_standard_rates where company_id = v_company and year = v_year;
    for c in select * from jsonb_array_elements(p->'rates') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      insert into erp.cost_standard_rates (company_id, year, center_id, fixed_cost, variable_rate)
      values (v_company, v_year, v_center.id, coalesce((c->>'fixed_cost')::numeric, 0), coalesce((c->>'variable_rate')::numeric, 0));
      n_r := n_r + 1;
    end loop;
  end if;
  if p ? 'lines' then
    delete from erp.cost_standards where company_id = v_company and year = v_year;
    for c in select * from jsonb_array_elements(p->'lines') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      if c->>'kind' = 'material' and (c->>'std_price') is null then raise exception 'A material of the cost card needs its standard price'; end if;
      n_l := n_l + 1;
      insert into erp.cost_standards (company_id, year, product_id, center_id, kind, concept, unit, norm, std_price, sort)
      values (v_company, v_year, v_prod, v_center.id, c->>'kind',
              case when c->>'kind' = 'conversion' then 'conversion' else btrim(c->>'concept') end,
              nullif(c->>'unit', ''), (c->>'norm')::numeric,
              case when c->>'kind' = 'conversion' then null else (c->>'std_price')::numeric end, n_l);
    end loop;
  end if;
  return jsonb_build_object('rates', n_r, 'lines', n_l);
end $$;
revoke all on function erp.cost_put_standards(uuid, int, jsonb) from public, anon, authenticated;

-- La ficha de costo del año (escribe quien puede escribir en la empresa). Se fija una vez al año.
create or replace function erp.save_cost_standards(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  return erp.cost_put_standards(v_company, (p->>'year')::int, p);
end $$;

-- Las líneas de la ficha (interna): la de conversión se valora a la tasa estándar del centro
--   tasa estándar = costes fijos de un mes tipo / capacidad normal + coste variable por unidad
create or replace function erp.cost_standard_lines(p_company uuid, p_year int)
returns table (product_id uuid, center_id uuid, kind text, concept text, unit text, norm numeric, price numeric,
               amount numeric, sort int)
language sql stable security definer set search_path = erp, public as $$
  select s.product_id, s.center_id, s.kind, s.concept, coalesce(s.unit, c.out_unit), s.norm,
         case when s.kind = 'material' then s.std_price
              else round(r.fixed_cost / nullif(c.normal_capacity, 0) + r.variable_rate, 6) end,
         round(s.norm * case when s.kind = 'material' then s.std_price
                             else round(r.fixed_cost / nullif(c.normal_capacity, 0) + r.variable_rate, 6) end, 6),
         s.sort
  from erp.cost_standards s join erp.cost_centers c on c.id = s.center_id
  left join erp.cost_standard_rates r on r.company_id = s.company_id and r.year = s.year and r.center_id = s.center_id
  where s.company_id = p_company and s.year = p_year;
$$;
revoke all on function erp.cost_standard_lines(uuid, int) from public, anon, authenticated;

-- La pantalla «Ficha de costo»: las tasas de los centros y el estándar por caja, por producto, centro y concepto
create or replace function erp.cost_standard_sheet(p_company uuid, p_year int)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_rates jsonb; v_lines jsonb; v_products jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select jsonb_agg(jsonb_build_object('center', c.code, 'name', c.name, 'name_en', c.name_en, 'unit', c.out_unit, 'base', c.base,
           'capacity', c.normal_capacity, 'fixed_cost', r.fixed_cost, 'variable_rate', r.variable_rate,
           'fixed_rate', round(r.fixed_cost / nullif(c.normal_capacity, 0), 6),
           'rate', round(r.fixed_cost / nullif(c.normal_capacity, 0) + r.variable_rate, 6)) order by c.sort, c.code)
  into v_rates
  from erp.cost_standard_rates r join erp.cost_centers c on c.id = r.center_id
  where r.company_id = p_company and r.year = p_year;

  select jsonb_agg(jsonb_build_object('product', p.code, 'center', c.code, 'kind', l.kind, 'concept', l.concept, 'unit', l.unit,
           'norm', l.norm, 'price', l.price, 'amount', l.amount) order by p.sort, p.code, c.sort, c.code, l.kind desc, l.sort)
  into v_lines
  from erp.cost_standard_lines(p_company, p_year) l join erp.cost_products p on p.id = l.product_id join erp.cost_centers c on c.id = l.center_id;

  select jsonb_agg(jsonb_build_object('product', p.code, 'name', p.name, 'name_en', p.name_en, 'jars_per_box', p.jars_per_box,
           'per_box', (select round(sum(l.amount), 6) from erp.cost_standard_lines(p_company, p_year) l where l.product_id = p.id),
           'centers', (select jsonb_agg(jsonb_build_object('center', x.code, 'materials', x.m, 'conversion', x.cv, 'total', x.m + x.cv) order by x.sort, x.code)
                       from (select c.code, c.sort, round(coalesce(sum(l.amount) filter (where l.kind = 'material'), 0), 6) as m,
                                    round(coalesce(sum(l.amount) filter (where l.kind = 'conversion'), 0), 6) as cv
                             from erp.cost_standard_lines(p_company, p_year) l join erp.cost_centers c on c.id = l.center_id
                             where l.product_id = p.id group by c.code, c.sort) x)) order by p.sort, p.code)
  into v_products
  from erp.cost_products p
  where p.company_id = p_company and exists (select 1 from erp.cost_standards s where s.product_id = p.id and s.year = p_year);

  return jsonb_build_object('company_id', p_company, 'year', p_year,
    'years', coalesce((select jsonb_agg(distinct s.year) from erp.cost_standards s where s.company_id = p_company), '[]'),
    'rates', coalesce(v_rates, '[]'), 'lines', coalesce(v_lines, '[]'), 'products', coalesce(v_products, '[]'));
end $$;

-- ---------------------------------------------------------------------
-- 3) El cálculo
-- ---------------------------------------------------------------------
-- El trabajo hecho en el mes, por centro y producto (interna), en la unidad base del centro:
--   base «lo que entra»:  lo que entra (kg brutos, cajas recibidas)
--   base «lo que sale»:   material   = terminado + en curso final − en curso inicial
--                         conversión = terminado + en curso final × avance − en curso inicial × su avance
-- La conversión es la ACTIVIDAD REAL del centro (la subactividad la compara con la capacidad normal) y las dos son la
-- base de reparto. Con la producción en curso inicial en 0, es lo mismo que en la capa 2.
create or replace function erp.cost_activity(p_month uuid)
returns table (center_id uuid, product_id uuid, eu_mat numeric, eu_conv numeric)
language sql stable security definer set search_path = erp, public as $$
  select f.center_id, f.product_id,
         case c.base when 'in' then f.qty_in else f.qty_out + f.wip_qty - coalesce(w.qty, 0) end,
         round(case c.base when 'in' then f.qty_in else f.qty_out + f.wip_qty * f.wip_pct / 100 - coalesce(w.qty * w.pct / 100, 0) end, 3)
  from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id
  left join erp.cost_wip w on w.month_id = erp.cost_prev_month(p_month) and w.center_id = f.center_id and w.product_id = f.product_id
  where f.month_id = p_month;
$$;
revoke all on function erp.cost_activity(uuid) from public, anon, authenticated;

-- La subactividad de cada centro (interna). Resolución ICAC de 14-04-2015, norma 4.ª.2.b: los costes fijos se
-- imputan según la proporción entre la actividad real y la capacidad normal; lo que no se imputa es gasto del periodo.
--   subactividad = costes fijos reales × (1 − actividad real / capacidad normal), solo si la actividad es menor
create or replace function erp.cost_subactivity(p_month uuid)
returns table (center_id uuid, capacity numeric, activity numeric, fixed_cost numeric, variable_cost numeric, subactivity numeric)
language sql stable security definer set search_path = erp, public as $$
  with act as (select a.center_id, sum(a.eu_conv) as a from erp.cost_activity(p_month) a group by a.center_id),
  fx as (
    select i.center_id, coalesce(sum(i.amount) filter (where i.behavior = 'fixed'), 0) as fixed,
           coalesce(sum(i.amount) filter (where i.behavior is distinct from 'fixed'), 0) as variable
    from erp.cost_inputs i where i.month_id = p_month and i.concept <> 'material' group by i.center_id)
  select c.id, c.normal_capacity, coalesce(act.a, 0), coalesce(fx.fixed, 0), coalesce(fx.variable, 0),
         case when c.normal_capacity > 0 and coalesce(act.a, 0) < c.normal_capacity
              then round(coalesce(fx.fixed, 0) * (1 - coalesce(act.a, 0) / c.normal_capacity), 2) else 0 end
  from erp.cost_months m join erp.cost_centers c on c.company_id = m.company_id
  left join act on act.center_id = c.id left join fx on fx.center_id = c.id
  where m.id = p_month and c.kind in ('production', 'finished');
$$;
revoke all on function erp.cost_subactivity(uuid) from public, anon, authenticated;

-- Reparto por la base del centro (interna). v0.74.0: la base es el trabajo hecho en el mes (erp.cost_activity) y la
-- conversión que se reparte es la del centro MENOS su subactividad (que no entra en el coste: va a la PyG).
create or replace function erp.cost_allocations(p_month uuid)
returns table (center_id uuid, product_id uuid, materials numeric, conversion numeric)
language sql stable security definer set search_path = erp, public as $$
  with pool as (   -- lo que hay que repartir en cada centro: materiales y conversión sin producto (menos la subactividad)
    select i.center_id, sum(i.amount) filter (where i.concept = 'material') as mat,
           sum(i.amount) filter (where i.concept <> 'material')
             - coalesce((select s.subactivity from erp.cost_subactivity(p_month) s where s.center_id = i.center_id), 0) as conv
    from erp.cost_inputs i where i.month_id = p_month and i.product_id is null group by i.center_id),
  base as (
    select a.center_id, a.product_id, p.code, a.eu_mat as qm, a.eu_conv as qc
    from erp.cost_activity(p_month) a join erp.cost_products p on p.id = a.product_id),
  shares as (
    select b.center_id, b.product_id, b.code, b.qm, b.qc,
           sum(b.qm) over (partition by b.center_id) as tqm, sum(b.qc) over (partition by b.center_id) as tqc,
           row_number() over (partition by b.center_id order by b.code desc) as rn, pl.mat, pl.conv
    from base b join pool pl on pl.center_id = b.center_id),
  rounded as (
    select s.*, case when s.tqm > 0 then round(coalesce(s.mat, 0) * s.qm / s.tqm, 2) else 0 end as m0,
           case when s.tqc > 0 then round(coalesce(s.conv, 0) * s.qc / s.tqc, 2) else 0 end as c0 from shares s),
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
-- v0.74.0 · añade la subactividad (fuera del coste), el estándar y las desviaciones
create or replace function erp.cost_month_calc(p_month uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  m erp.cost_months; v_from date; v_to date; v_prev uuid; v_ready boolean;
  v_steps jsonb; v_products jsonb; v_scrap jsonb; v_wip jsonb; v_wh jsonb; v_balance jsonb; v_outside numeric; v_out jsonb;
  v_mat numeric; v_conv numeric; v_over numeric; v_prod numeric; v_fin numeric;
  v_finished numeric; v_wip_close numeric; v_wip_open numeric; v_abn numeric;
  v_sub numeric; v_subs jsonb; v_lines jsonb; v_by_center jsonb; v_by_product jsonb; v_standard jsonb;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  v_from := make_date(m.year, m.month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  v_prev := erp.cost_prev_month(p_month);
  -- ¿Están cerradas todas las anteriores? (si no, la existencia inicial aún puede cambiar)
  v_ready := not exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'draft'
                         and (x.year, x.month) < (m.year, m.month));

  -- Fase a fase, por producto: lo recibido del centro anterior + lo añadido en el centro − lo que se queda en curso −
  -- la merma anormal = lo que pasa al siguiente
  with recursive
  fl as (
    select f.product_id, f.center_id, c.code as center, c.sort, c.kind, c.out_unit, c.base, c.normal_scrap_pct,
           f.qty_in, f.qty_out, f.qty_scrap, f.wip_qty, f.wip_pct,
           case when c.normal_scrap_pct is null then f.qty_scrap
                else least(f.qty_scrap, round(f.qty_in * c.normal_scrap_pct / 100, 3)) end as normal_scrap,
           case when c.normal_scrap_pct is null then 0
                else greatest(f.qty_scrap - round(f.qty_in * c.normal_scrap_pct / 100, 3), 0) end as abnormal_scrap,
           coalesce(a.materials, 0) as materials, coalesce(a.conversion, 0) as conversion,
           coalesce(w.qty, 0) as open_qty, coalesce(w.value_material, 0) as open_m, coalesce(w.value_conversion, 0) as open_c,
           row_number() over (partition by f.product_id order by c.sort, c.code) as step
    from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id
    left join erp.cost_allocations(p_month) a on a.center_id = f.center_id and a.product_id = f.product_id
    left join erp.cost_wip w on w.month_id = v_prev and w.center_id = f.center_id and w.product_id = f.product_id
    where f.month_id = p_month),
  chain as (
    select fl.*, 0::numeric as received, s.*
    from fl cross join lateral erp.cost_step(0, fl.open_m, fl.open_c, fl.materials, fl.conversion, fl.qty_out, fl.wip_qty,
                                             fl.wip_pct, fl.abnormal_scrap) s
    where fl.step = 1
    union all
    select fl.*, ch.transferred, s.*
    from fl join chain ch on ch.product_id = fl.product_id and fl.step = ch.step + 1
    cross join lateral erp.cost_step(ch.transferred, fl.open_m, fl.open_c, fl.materials, fl.conversion, fl.qty_out, fl.wip_qty,
                                     fl.wip_pct, fl.abnormal_scrap) s)
  select jsonb_agg(jsonb_build_object('product', p.code, 'center', ch.center, 'step', ch.step, 'kind', ch.kind,
           'unit', ch.out_unit, 'base', ch.base, 'qty_in', ch.qty_in, 'qty_out', ch.qty_out, 'qty_scrap', ch.qty_scrap,
           'normal_scrap_pct', ch.normal_scrap_pct, 'normal_scrap', ch.normal_scrap, 'abnormal_scrap', ch.abnormal_scrap,
           'wip_qty', ch.wip_qty, 'wip_pct', ch.wip_pct, 'open_wip_qty', ch.open_qty, 'open_wip', ch.open_m + ch.open_c,
           'eq_mat', ch.eq_mat, 'eq_conv', ch.eq_conv, 'mat_unit', ch.mat_unit, 'conv_unit', ch.conv_unit,
           'received', ch.received, 'materials', ch.materials, 'conversion', ch.conversion,
           'added', ch.materials + ch.conversion, 'gross', ch.gross,
           'wip_material', ch.wip_mat, 'wip_conversion', ch.wip_conv, 'wip_value', ch.wip_mat + ch.wip_conv,
           'abnormal_cost', ch.abnormal_cost, 'accumulated', ch.transferred,
           'unit_cost', case when ch.qty_out > 0 then round(ch.transferred / ch.qty_out, 6) end)
           order by p.sort, p.code, ch.step) into v_steps
  from chain ch join erp.cost_products p on p.id = ch.product_id;

  -- Por producto: el coste de producción (lo que sale del último centro), las cajas y el coste por caja y por frasco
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

  -- La merma: la normal (informativa: al coste por unidad que entra, la absorben las unidades buenas) y la anormal
  -- (a la PyG: al coste por unidad buena esperada del centro)
  select jsonb_agg(jsonb_build_object('product', s->>'product', 'center', s->>'center', 'qty', (s->>'qty_scrap')::numeric,
           'normal_pct', (s->>'normal_scrap_pct')::numeric, 'normal_qty', (s->>'normal_scrap')::numeric,
           'unit_cost', round(((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 6),
           'cost', round((s->>'normal_scrap')::numeric * ((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 2),
           'abnormal_qty', (s->>'abnormal_scrap')::numeric,
           'abnormal_unit_cost', case when (s->>'abnormal_scrap')::numeric > 0
                                      then round((s->>'abnormal_cost')::numeric / (s->>'abnormal_scrap')::numeric, 6) end,
           'abnormal_cost', (s->>'abnormal_cost')::numeric)
           order by t.o) into v_scrap
  from jsonb_array_elements(coalesce(v_steps, '[]')) with ordinality as t(s, o)
  where (s->>'qty_scrap')::numeric > 0 and (s->>'qty_in')::numeric > 0;

  -- La producción en curso: la final (del mes) y la inicial (del mes anterior cerrado)
  select jsonb_agg(jsonb_build_object('product', s->>'product', 'center', s->>'center', 'unit', s->>'unit',
           'qty', (s->>'wip_qty')::numeric, 'pct', (s->>'wip_pct')::numeric,
           'eq_conv', (s->>'wip_qty')::numeric * (s->>'wip_pct')::numeric / 100,
           'mat_unit', (s->>'mat_unit')::numeric, 'conv_unit', (s->>'conv_unit')::numeric,
           'value_material', (s->>'wip_material')::numeric, 'value_conversion', (s->>'wip_conversion')::numeric,
           'value', (s->>'wip_value')::numeric, 'open_qty', (s->>'open_wip_qty')::numeric, 'open_value', (s->>'open_wip')::numeric)
           order by t.o) into v_wip
  from jsonb_array_elements(coalesce(v_steps, '[]')) with ordinality as t(s, o)
  where (s->>'wip_qty')::numeric > 0 or (s->>'open_wip')::numeric <> 0;

  -- Totales de la analítica
  select coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept = 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept <> 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'finished'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'outside'), 0)
  into v_mat, v_conv, v_over, v_outside
  from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month;
  v_prod := v_mat + v_conv + v_over;
  select coalesce(sum((x->>'cost')::numeric), 0) into v_finished from jsonb_array_elements(coalesce(v_products, '[]')) x;
  select coalesce(sum((x->>'wip_value')::numeric), 0), coalesce(sum((x->>'open_wip')::numeric), 0),
         coalesce(sum((x->>'abnormal_cost')::numeric), 0)
  into v_wip_close, v_wip_open, v_abn from jsonb_array_elements(coalesce(v_steps, '[]')) x;

  -- v0.74.0 · La subactividad de cada centro (norma 4.ª.2.b): fuera del coste, a la PyG
  select jsonb_agg(jsonb_build_object('center', c.code, 'name', c.name, 'name_en', c.name_en, 'unit', c.out_unit, 'base', c.base,
           'capacity', s.capacity, 'activity', s.activity,
           'pct', case when s.capacity > 0 then round(s.activity / s.capacity * 100, 2) end,
           'fixed', s.fixed_cost, 'variable', s.variable_cost, 'actual', s.fixed_cost + s.variable_cost,
           'subactivity', s.subactivity, 'absorbed', s.fixed_cost + s.variable_cost - s.subactivity,
           'rate', case when s.activity > 0 then round((s.fixed_cost + s.variable_cost - s.subactivity) / s.activity, 6) end)
           order by c.sort, c.code), coalesce(sum(s.subactivity), 0)
  into v_subs, v_sub
  from erp.cost_subactivity(p_month) s join erp.cost_centers c on c.id = s.center_id
  where exists (select 1 from erp.cost_flows f where f.month_id = p_month and f.center_id = s.center_id);

  -- v0.74.0 · Las desviaciones frente a la ficha de costo del año, sobre el trabajo hecho en el mes:
  --   precio:      (precio real − estándar) × cantidad real
  --   cantidad:    (cantidad real − norma × trabajo del mes) × precio estándar
  --   conversión:  conversión que entra en el coste (real − subactividad) − tasa estándar × actividad real
  --   rendimiento: la merma anormal (capa 2), que ya va a la PyG
  -- El trabajo del mes en cajas sale de la norma de la base del centro (la línea de conversión de la ficha): así cada
  -- centro se mide en su unidad y la producción en curso inicial no se compara con el estándar del mes.
  with act as (select * from erp.cost_activity(p_month)),
  al as (select * from erp.cost_allocations(p_month)),
  sl as (select * from erp.cost_standard_lines(m.company_id, m.year)),
  conv_std as (select sl.product_id, sl.center_id, sl.norm, sl.price from sl where sl.kind = 'conversion'),
  real_m as (
    select i.center_id, i.product_id, i.description, sum(coalesce(i.quantity, 0)) as q, sum(i.amount) as a
    from erp.cost_inputs i where i.month_id = p_month and i.concept = 'material' and i.product_id is not null
    group by i.center_id, i.product_id, i.description),
  std_m as (
    select sl.* from sl where sl.kind = 'material'
      and exists (select 1 from act where act.center_id = sl.center_id and act.product_id = sl.product_id)),
  mat as (
    select coalesce(s.center_id, r.center_id) as center_id, coalesce(s.product_id, r.product_id) as product_id,
           coalesce(s.concept, r.description) as concept, s.unit, coalesce(r.q, 0) as q, coalesce(r.a, 0) as a, s.price as sp,
           case when s.product_id is not null then round(a.eu_mat * s.norm / nullif(cs.norm, 0), 3) end as sq, coalesce(s.sort, 999) as sort
    from std_m s full join real_m r on r.center_id = s.center_id and r.product_id = s.product_id and r.description = s.concept
    left join conv_std cs on cs.center_id = coalesce(s.center_id, r.center_id) and cs.product_id = coalesce(s.product_id, r.product_id)
    left join act a on a.center_id = coalesce(s.center_id, r.center_id) and a.product_id = coalesce(s.product_id, r.product_id)),
  lines as (
    -- materiales: precio y cantidad
    select x.center_id, x.product_id, 'price' as type, x.concept, x.unit, x.q as actual_qty, x.sq as std_qty,
           case when x.q > 0 then round(x.a / x.q, 6) end as actual_price, x.sp as std_price,
           x.a as actual, round(coalesce(x.sq, 0) * coalesce(x.sp, 0), 2) as standard,
           case when x.sp is null then 0 else round(x.a - x.q * x.sp, 2) end as amount, x.sort
    from mat x
    union all
    select x.center_id, x.product_id, 'quantity', x.concept, x.unit, x.q, x.sq,
           case when x.q > 0 then round(x.a / x.q, 6) end, x.sp, x.a, round(coalesce(x.sq, 0) * coalesce(x.sp, 0), 2),
           case when x.sp is null then x.a else round((x.q - coalesce(x.sq, 0)) * x.sp, 2) end, x.sort
    from mat x
    union all
    -- conversión: presupuesto (ya sin la subactividad)
    select a.center_id, a.product_id, 'conversion', 'conversion', c.out_unit, a.eu_conv, a.eu_conv, null, cs.price,
           coalesce(al.conversion, 0), round(a.eu_conv * cs.price, 2), coalesce(al.conversion, 0) - round(a.eu_conv * cs.price, 2), 1000
    from act a join conv_std cs on cs.center_id = a.center_id and cs.product_id = a.product_id
    join erp.cost_centers c on c.id = a.center_id
    left join al on al.center_id = a.center_id and al.product_id = a.product_id
    union all
    -- rendimiento: la merma anormal (ya va a la PyG)
    select c.id, p.id, 'yield', 'abnormal_scrap', s->>'unit', (s->>'abnormal_scrap')::numeric, 0, null, null,
           (s->>'abnormal_cost')::numeric, 0, (s->>'abnormal_cost')::numeric, 1001
    from jsonb_array_elements(coalesce(v_steps, '[]')) s
    join erp.cost_centers c on c.company_id = m.company_id and c.code = s->>'center'
    join erp.cost_products p on p.company_id = m.company_id and p.code = s->>'product'
    where (s->>'abnormal_cost')::numeric <> 0)
  select jsonb_agg(jsonb_build_object('center', c.code, 'product', p.code, 'type', l.type, 'concept', l.concept, 'unit', l.unit,
           'actual_qty', l.actual_qty, 'std_qty', l.std_qty, 'actual_price', l.actual_price, 'std_price', l.std_price,
           'actual', l.actual, 'standard', l.standard, 'amount', l.amount)
           order by c.sort, c.code, p.sort, p.code, l.sort, l.type desc)
  into v_lines
  from lines l join erp.cost_centers c on c.id = l.center_id join erp.cost_products p on p.id = l.product_id
;

  -- Resumen por centro y por producto: precio + cantidad + conversión = desviación; el rendimiento, aparte (a la PyG)
  select jsonb_agg(jsonb_build_object('center', z.k, 'price', z.pr, 'quantity', z.qt, 'conversion', z.cv, 'yield', z.yl,
           'total', z.pr + z.qt + z.cv) order by z.o, z.k) into v_by_center
  from (select x->>'center' as k, min(c.sort) as o,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'price'), 0) as pr,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'quantity'), 0) as qt,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'conversion'), 0) as cv,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'yield'), 0) as yl
        from jsonb_array_elements(coalesce(v_lines, '[]')) x join erp.cost_centers c on c.company_id = m.company_id and c.code = x->>'center'
        group by x->>'center') z;
  select jsonb_agg(jsonb_build_object('product', z.k, 'price', z.pr, 'quantity', z.qt, 'conversion', z.cv, 'yield', z.yl,
           'total', z.pr + z.qt + z.cv) order by z.o, z.k) into v_by_product
  from (select x->>'product' as k, min(p.sort) as o,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'price'), 0) as pr,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'quantity'), 0) as qt,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'conversion'), 0) as cv,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'yield'), 0) as yl
        from jsonb_array_elements(coalesce(v_lines, '[]')) x join erp.cost_products p on p.company_id = m.company_id and p.code = x->>'product'
        group by x->>'product') z;

  -- Real frente a estándar, por producto: real + en curso final + merma anormal = en curso inicial + estándar del
  -- trabajo del mes + desviaciones (check = 0). Sin producción en curso, real − cajas × estándar por caja = desviación.
  select jsonb_agg(jsonb_build_object('product', y.code, 'boxes', y.boxes, 'std_per_box', y.spb,
           'std_cost', round(y.boxes * y.spb, 2), 'std_work', y.sw, 'opening_wip', y.ow, 'closing_wip', y.cw, 'abnormal', y.ab,
           'real', y.real, 'real_per_box', case when y.boxes > 0 then round(y.real / y.boxes, 6) end,
           'per_box_difference', case when y.boxes > 0 and y.spb is not null then round(y.real / y.boxes - y.spb, 6) end,
           'variance', y.var, 'check', y.real + y.cw + y.ab - y.ow - y.sw - y.var) order by y.sort, y.code)
  into v_standard
  from (
    select p.code, p.sort, (x->>'boxes')::numeric as boxes, (x->>'cost')::numeric as real,
           (select round(sum(sl.amount), 6) from erp.cost_standard_lines(m.company_id, m.year) sl where sl.product_id = p.id) as spb,
           coalesce((select sum((l->>'standard')::numeric) from jsonb_array_elements(coalesce(v_lines, '[]')) l
                     where l->>'product' = p.code and l->>'type' in ('price', 'conversion')), 0) as sw,
           coalesce((select sum((s->>'open_wip')::numeric) from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code), 0) as ow,
           coalesce((select sum((s->>'wip_value')::numeric) from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code), 0) as cw,
           coalesce((select sum((s->>'abnormal_cost')::numeric) from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code), 0) as ab,
           coalesce((select (b->>'total')::numeric from jsonb_array_elements(coalesce(v_by_product, '[]')) b where b->>'product' = p.code), 0) as var
    from erp.cost_products p join jsonb_array_elements(coalesce(v_products, '[]')) x on x->>'product' = p.code
    where p.company_id = m.company_id
      and exists (select 1 from erp.cost_standards s where s.product_id = p.id and s.year = m.year)) y;

  -- El almacén de productos terminados a precio medio ponderado, con la existencia inicial del mes anterior cerrado:
  -- coste medio = (valor inicial + coste del mes) / (cajas iniciales + producidas); valor final = cajas finales × valor
  -- total / cajas totales, redondeado a céntimos
  select jsonb_agg(jsonb_build_object('product', z.code, 'opening_boxes', z.ob, 'opening_value', z.ov, 'produced', z.boxes,
           'production_cost', z.cost, 'sold', z.sold, 'closing_boxes', z.ob + z.boxes - z.sold,
           'unit_cost', round((z.ov + z.cost) / nullif(z.ob + z.boxes, 0), 6),
           'closing_value', coalesce(round((z.ob + z.boxes - z.sold) * (z.ov + z.cost) / nullif(z.ob + z.boxes, 0), 2), 0))
           order by z.sort, z.code) into v_wh
  from (
    select p.code, p.sort, (x->>'boxes')::numeric as boxes, (x->>'cost')::numeric as cost, coalesce((x->>'sold')::numeric, 0) as sold,
           coalesce(v.closing_boxes, 0) as ob, coalesce(v.closing_value, 0) as ov
    from erp.cost_products p
    join jsonb_array_elements(coalesce(v_products, '[]')) x on x->>'product' = p.code
    left join erp.cost_valuations v on v.month_id = v_prev and v.product_id = p.id
    where p.company_id = m.company_id) z;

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
               'from', v_from, 'to', v_to, 'previous_closed', v_ready,
               'close_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                               from erp.journal_entries e where e.id = m.close_entry_id),
               'reverse_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                                 from erp.journal_entries e where e.id = m.reverse_entry_id),
               'wip_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                             from erp.journal_entries e where e.id = m.wip_entry_id),
               'wip_reverse_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                                     from erp.journal_entries e where e.id = m.wip_reverse_entry_id)),
    'steps', coalesce(v_steps, '[]'), 'products', coalesce(v_products, '[]'), 'scrap', coalesce(v_scrap, '[]'),
    'wip', coalesce(v_wip, '[]'), 'warehouse', coalesce(v_wh, '[]'),
    'outside', coalesce(v_out, '[]'),
    'totals', jsonb_build_object('materials', v_mat, 'conversion', v_conv, 'overhead', v_over, 'production', v_prod,
               'outside', v_outside, 'analytic', v_prod + v_outside, 'financial', v_fin, 'difference', v_prod + v_outside - v_fin,
               'finished', v_finished, 'wip_closing', v_wip_close, 'wip_opening', v_wip_open, 'abnormal', v_abn,
               'wip_variation', v_wip_close - v_wip_open, 'subactivity', v_sub),
    -- Dónde ha ido el coste incurrido en fábrica: terminado + en curso (variación) + merma anormal + subactividad = incurrido
    'destination', jsonb_build_object('incurred', v_prod, 'finished', v_finished, 'wip', v_wip_close, 'wip_opening', v_wip_open,
               'abnormal', v_abn, 'subactivity', v_sub, 'outside', v_outside,
               'difference', v_prod + v_wip_open - v_finished - v_wip_close - v_abn - v_sub),
    -- v0.74.0 · la subactividad por centro y las desviaciones frente a la ficha de costo del año
    'subactivity', coalesce(v_subs, '[]'),
    'variances', jsonb_build_object('lines', coalesce(v_lines, '[]'), 'by_center', coalesce(v_by_center, '[]'),
               'by_product', coalesce(v_by_product, '[]'), 'standard', coalesce(v_standard, '[]'),
               'total', coalesce((select sum((b->>'total')::numeric) from jsonb_array_elements(coalesce(v_by_product, '[]')) b), 0)),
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
-- 4) Permisos de las funciones nuevas o que cambian
-- ---------------------------------------------------------------------
revoke all on function erp.save_cost_setup(jsonb), erp.save_cost_month(jsonb), erp.cost_month_calc(uuid),
  erp.save_cost_standards(jsonb), erp.cost_standard_sheet(uuid, int) from public, anon;
grant execute on function erp.save_cost_setup(jsonb), erp.save_cost_month(jsonb), erp.cost_month_calc(uuid),
  erp.save_cost_standards(jsonb), erp.cost_standard_sheet(uuid, int) to authenticated;

-- ---------------------------------------------------------------------
-- 5) El caso «Salsas Laurisilva, S. L. (ficticia)»: la ficha 2026 y marzo
-- ---------------------------------------------------------------------
-- La ficha de costo 2026 del caso (interna; la llaman el cargador y el arreglo de las empresas que ya existen).
-- Normas = recetas de enero; precios estándar = los de enero (aceite 5,00 €/kg). Las normas del CC 02 por kg de mojo
-- (R: aceite 0,45 · vinagre 0,125 · especias 0,05; V: 0,45 · 0,10 · 0,05; P: 0,50 · 0,15 · 0,05) van por caja (× 3 kg).
-- Tasas a capacidad normal: 01 2.000 / 1.000 + 0,20 = 2,20 €/kg · 02 3.300 / 2.500 + 0,20 = 1,52 €/kg ·
-- 03 2.900 / 10.000 + 0,01 = 0,30 €/frasco · 04 1.700 / 850 + 0,20 = 2,20 €/caja · 05 2.125 / 850 = 2,50 €/caja.
create or replace function erp.cost_case_salsas_standards(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
begin
  -- desde la web, solo quien administra la empresa (la migración lo llama sin sesión para las empresas que ya existen)
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform erp.cost_put_standards(e, 2026, '{
    "rates": [
      {"center": "01", "fixed_cost": 2000, "variable_rate": 0.20},
      {"center": "02", "fixed_cost": 3300, "variable_rate": 0.20},
      {"center": "03", "fixed_cost": 2900, "variable_rate": 0.01},
      {"center": "04", "fixed_cost": 1700, "variable_rate": 0.20},
      {"center": "05", "fixed_cost": 2125, "variable_rate": 0}],
    "lines": [
      {"product": "R", "center": "01", "kind": "material", "concept": "Pimiento rojo", "unit": "kg", "norm": 1.25, "std_price": 3.00},
      {"product": "R", "center": "01", "kind": "conversion", "unit": "kg", "norm": 1.25},
      {"product": "R", "center": "02", "kind": "material", "concept": "Aceite", "unit": "kg", "norm": 1.35, "std_price": 5.00},
      {"product": "R", "center": "02", "kind": "material", "concept": "Vinagre", "unit": "kg", "norm": 0.375, "std_price": 1.00},
      {"product": "R", "center": "02", "kind": "material", "concept": "Sal y especias", "unit": "kg", "norm": 0.15, "std_price": 8.00},
      {"product": "R", "center": "02", "kind": "conversion", "unit": "kg", "norm": 3},
      {"product": "R", "center": "03", "kind": "material", "concept": "Frasco y tapa", "unit": "unit", "norm": 12, "std_price": 0.30},
      {"product": "R", "center": "03", "kind": "conversion", "unit": "jar", "norm": 12},
      {"product": "R", "center": "04", "kind": "material", "concept": "Etiqueta", "unit": "unit", "norm": 12, "std_price": 0.05},
      {"product": "R", "center": "04", "kind": "material", "concept": "Caja de cartón", "unit": "unit", "norm": 1, "std_price": 0.60},
      {"product": "R", "center": "04", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "R", "center": "05", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "V", "center": "01", "kind": "material", "concept": "Pimiento verde y cilantro", "unit": "kg", "norm": 1.333333, "std_price": 4.00},
      {"product": "V", "center": "01", "kind": "conversion", "unit": "kg", "norm": 1.333333},
      {"product": "V", "center": "02", "kind": "material", "concept": "Aceite", "unit": "kg", "norm": 1.35, "std_price": 5.00},
      {"product": "V", "center": "02", "kind": "material", "concept": "Vinagre", "unit": "kg", "norm": 0.30, "std_price": 1.00},
      {"product": "V", "center": "02", "kind": "material", "concept": "Sal y especias", "unit": "kg", "norm": 0.15, "std_price": 8.00},
      {"product": "V", "center": "02", "kind": "conversion", "unit": "kg", "norm": 3},
      {"product": "V", "center": "03", "kind": "material", "concept": "Frasco y tapa", "unit": "unit", "norm": 12, "std_price": 0.30},
      {"product": "V", "center": "03", "kind": "conversion", "unit": "jar", "norm": 12},
      {"product": "V", "center": "04", "kind": "material", "concept": "Etiqueta", "unit": "unit", "norm": 12, "std_price": 0.05},
      {"product": "V", "center": "04", "kind": "material", "concept": "Caja de cartón", "unit": "unit", "norm": 1, "std_price": 0.60},
      {"product": "V", "center": "04", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "V", "center": "05", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "P", "center": "01", "kind": "material", "concept": "Pimienta picona", "unit": "kg", "norm": 1.00, "std_price": 6.00},
      {"product": "P", "center": "01", "kind": "conversion", "unit": "kg", "norm": 1.00},
      {"product": "P", "center": "02", "kind": "material", "concept": "Aceite", "unit": "kg", "norm": 1.50, "std_price": 5.00},
      {"product": "P", "center": "02", "kind": "material", "concept": "Vinagre", "unit": "kg", "norm": 0.45, "std_price": 1.00},
      {"product": "P", "center": "02", "kind": "material", "concept": "Sal y especias", "unit": "kg", "norm": 0.15, "std_price": 8.00},
      {"product": "P", "center": "02", "kind": "conversion", "unit": "kg", "norm": 3},
      {"product": "P", "center": "03", "kind": "material", "concept": "Frasco y tapa", "unit": "unit", "norm": 12, "std_price": 0.30},
      {"product": "P", "center": "03", "kind": "conversion", "unit": "jar", "norm": 12},
      {"product": "P", "center": "04", "kind": "material", "concept": "Etiqueta", "unit": "unit", "norm": 12, "std_price": 0.05},
      {"product": "P", "center": "04", "kind": "material", "concept": "Caja de cartón", "unit": "unit", "norm": 1, "std_price": 0.60},
      {"product": "P", "center": "04", "kind": "conversion", "unit": "box", "norm": 1},
      {"product": "P", "center": "05", "kind": "conversion", "unit": "box", "norm": 1}]}'::jsonb);
end $$;
revoke all on function erp.cost_case_salsas_standards(uuid) from public, anon;
grant execute on function erp.cost_case_salsas_standards(uuid) to authenticated;

update erp.cases set
  title = 'Salsas Laurisilva, S. L. (ficticia) · el coste de un frasco, fase a fase',
  title_en = 'Salsas Laurisilva, S. L. (fictitious) · the cost of a jar, stage by stage',
  description = 'Fábrica de mojos de Tenerife (IGIC), enero a marzo de 2026: compras, nóminas, suministros, amortización y ventas en la financiera, y en la analítica cinco centros en cadena (recepción, molienda, envasado, etiquetado y terminado) por los que pasan tres mojos. En febrero se pudre un lote de pimiento verde (merma anormal, a la PyG) y quedan 100 kg de mojo verde en reposo (producción en curso). En marzo sube el aceite y se fabrica por debajo de la capacidad normal: la ficha de costo 2026 explica las desviaciones y la subactividad va a la PyG. Al cerrar cada mes, el coste por caja a precio medio ponderado y los asientos de variación de existencias (35 / 712 y 33 / 710). En «hasta el cierre», los tres meses quedan en borrador para cerrarlos tú; en «completo», enero y febrero cerrados y marzo en borrador.',
  description_en = 'A mojo sauce factory in Tenerife (IGIC), January to March 2026: purchases, payroll, utilities, depreciation and sales in financial accounting, and in cost accounting five chained centres (receiving, grinding, filling, labelling and finished goods) that three sauces go through. In February a batch of green peppers rots (abnormal scrap, to the P&L) and 100 kg of green mojo are left resting (work in progress). In March oil goes up and the factory works below its normal capacity: the 2026 standard cost card explains the variances and the idle capacity cost goes to the P&L. At each month end, the cost per box at weighted average and the change in inventories entries (35 / 712 and 33 / 710). In «until closing», the three months are left as drafts for you to close; in «complete», January and February are closed and March is a draft.'
where key = 'salsas_laurisilva';

delete from erp.case_steps where case_key = 'salsas_laurisilva' and n >= 17;
insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 17, 'year', '5 y 7 de marzo', '5 and 7 March', 'Compras de marzo', 'March purchases',
 '601 / 602 y 472 a 400 · 14.000', 'El aceite sube a 5,20 €/kg (la ficha de costo lo tiene a 5,00) y el pimiento verde vuelve a 4,00 €/kg. Se compra para 800 cajas: menos que la capacidad normal.',
 'Oil goes up to €5.20/kg (the standard cost card has €5.00) and green peppers go back to €4.00/kg. Purchases for 800 boxes: below normal capacity.', 'invoices', null),
('salsas_laurisilva', 18, 'year', '31 de marzo', '31 March', 'Suministros y gestoría de marzo', 'March utilities and accounting services',
 '628 y 623 y 472 a 410 (y 4751)', 'Agua, energía y otros suministros (916 €) a los centros: son costes variables. La gestoría (300 €), a administración.',
 'Water, energy and other utilities (€916) to the centres: they are variable costs. The accounting firm (€300), to administration.', 'invoices', null),
('salsas_laurisilva', 19, 'year', '31 de marzo', '31 March', 'Nóminas de marzo', 'March payroll',
 '640 y 642 a 572 · 12.675', 'Las mismas nóminas que en febrero aunque se fabrique menos: la mano de obra es un coste fijo.',
 'The same payroll as in February even if less is produced: labour is a fixed cost.', 'entries', null),
('salsas_laurisilva', 20, 'year', '31 de marzo', '31 March', 'Seguro de la fábrica de marzo', 'March factory insurance',
 '625 a 572 · 450', 'General de fábrica y fijo: al centro Terminado.', 'General factory cost, fixed: to the Finished goods centre.', 'entries', null),
('salsas_laurisilva', 21, 'year', '31 de marzo', '31 March', 'Amortización de marzo', 'March depreciation',
 '681 a 281 · 900', 'El molino (400 €) y la envasadora (500 €): fijos, trabajen lo que trabajen.', 'The grinder (€400) and the filling machine (€500): fixed, however much they work.', 'assets', null),
('salsas_laurisilva', 22, 'year', 'Marzo', 'March', 'Ventas de marzo', 'March sales',
 '430 a 701 y 477 · 52.200', '840 cajas vendidas: 420 de rojo, 300 de verde y 120 de picón. Quedan 100 cajas en el almacén.',
 '840 boxes sold: 420 red, 300 green and 120 hot. 100 boxes remain in the warehouse.', 'invoices', null),
('salsas_laurisilva', 23, 'closing', '31 de marzo', '31 March', 'Cerrar el mes de costes de marzo', 'Close the March costing month',
 '712 a 350 · 1.299,49 y 710 a 330 · 625', 'La fábrica trabajó por debajo de su capacidad normal: 639 € de costes fijos (subactividad) no entran en el coste y van a la PyG (Resolución del ICAC de 14-04-2015, norma 4.ª.2.b). El aceite subió: el mojo rojo cuesta 0,27 €/caja más que su ficha (desviación de precio). El almacén baja y se termina la producción en curso de febrero.',
 'The factory worked below its normal capacity: €639 of fixed costs (idle capacity) do not enter the cost and go to the P&L (ICAC Resolution of 14-04-2015, rule 4.2.b). Oil went up: red mojo costs €0.27/box more than its standard (price variance). The warehouse goes down and the February work in progress is finished.', 'cost_month', null);

-- Las empresas del caso que ya existen (cargadas con la 0111 o la 0112): capacidades, fijo o variable y la ficha 2026.
-- Marzo no se carga en ellas (necesita sus facturas y asientos): para verlo, se crea la empresa del caso otra vez.
update erp.cost_centers c set normal_capacity = v.cap
from erp.companies co, (values ('01', 1000), ('02', 2500), ('03', 10000), ('04', 850), ('05', 850)) v(code, cap)
where co.id = c.company_id and co.case_key = 'salsas_laurisilva' and c.code = v.code and c.normal_capacity is null;
update erp.cost_inputs i set behavior = erp.cost_default_behavior(i.concept, i.account)
where i.behavior is null and i.concept <> 'material';
do $$ declare e uuid; begin
  for e in select co.id from erp.companies co where co.case_key = 'salsas_laurisilva'
           and exists (select 1 from erp.cost_centers c where c.company_id = co.id)
           and not exists (select 1 from erp.cost_standards s where s.company_id = co.id and s.year = 2026) loop
    perform erp.cost_case_salsas_standards(e);
  end loop;
end $$;

-- El cargador (lo llama erp.load_case, que ya ha comprobado quién lo carga y que la empresa está vacía)
-- v0.74.0: la ficha de costo 2026, las capacidades normales y marzo (en borrador)
create or replace function erp.cost_case_salsas(e uuid, p_mode text)
returns void language plpgsql set search_path = erp, public set jit = off as $$
declare
  c text; agri uuid; dist uuid; envs uuid; maq uuid; sumi uuid; gest uuid; cli1 uuid; cli2 uuid;
  f uuid; v_jan uuid; v_feb uuid; v_mar uuid;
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
    '21300002:Envasadora', '35000001:Productos terminados', '71200001:Variación de existencias de productos terminados',
    '33000001:Productos en curso', '71000001:Variación de existencias de productos en curso'] loop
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

  -- ============================== ENERO ==============================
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
  -- 3. Compras de materiales (601 y 602). AF-67: la verdura y el aceite, con IGIC 0 %
  perform erp.case_invoice(e, 'purchase', agri, '2026-01-05', 'AG-1', 'Verdura de enero',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1600, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 1200, "tax_code": "IGIC0", "description": "Pimienta picona · 200 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-01-05', 'DA-1', 'Aceite, vinagre y especias de enero',
    '[{"account_no": "60100001", "amount": 6225, "tax_code": "IGIC0", "description": "Aceite · 1.245 kg"},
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
  -- 8. Ventas de enero (AF-68: el tipo de las ventas de mojo, pendiente de validar)
  perform erp.case_invoice(e, 'sale', cli1, '2026-01-20', null, 'Mojos · enero',
    '[{"account_no": "70100001", "amount": 21000, "tax_code": "IGIC7", "description": "Mojo rojo · 350 cajas"},
      {"account_no": "70100001", "amount": 17360, "tax_code": "IGIC7", "description": "Mojo verde · 280 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-01-25', null, 'Mojo picón · enero',
    '[{"account_no": "70100001", "amount": 10500, "tax_code": "IGIC7", "description": "Mojo picón · 150 cajas"}]');
  perform erp.case_mark(e, 8);

  -- ============================= FEBRERO =============================
  -- 10. Compras de febrero: el pimiento verde, a 4,30 €/kg
  perform erp.case_invoice(e, 'purchase', agri, '2026-02-05', 'AG-2', 'Verdura de febrero',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1720, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 1200, "tax_code": "IGIC0", "description": "Pimienta picona · 200 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-02-05', 'DA-2', 'Aceite, vinagre y especias de febrero',
    '[{"account_no": "60100001", "amount": 6125, "tax_code": "IGIC0", "description": "Aceite · 1.225 kg"},
      {"account_no": "60100001", "amount": 330, "tax_code": "IGIC7", "description": "Vinagre · 330 kg"},
      {"account_no": "60100001", "amount": 1000, "tax_code": "IGIC7", "description": "Sal y especias · 125 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-02-07', 'EN-2', 'Envases de febrero',
    '[{"account_no": "60200001", "amount": 3060, "tax_code": "IGIC7", "description": "Frasco y tapa · 10.200 u"},
      {"account_no": "60200001", "amount": 510, "tax_code": "IGIC7", "description": "Etiqueta · 10.200 u"},
      {"account_no": "60200001", "amount": 510, "tax_code": "IGIC7", "description": "Caja de cartón · 850 u"}]');
  perform erp.case_mark(e, 10);
  -- 11. Suministros y gestoría de febrero
  perform erp.case_invoice(e, 'purchase', sumi, '2026-02-28', 'SU-2', 'Suministros de febrero',
    '[{"account_no": "62800001", "amount": 200, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 760, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 170, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-02-28', 'GE-2', 'Gestoría de febrero',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 11);
  -- 12. Nóminas de febrero
  perform erp.case_entry(e, '2026-02-28', 'Nóminas de febrero (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 9675, 0], ["64200001", 3000, 0], ["57200001", 0, 12675]]');
  perform erp.case_mark(e, 12);
  -- 13. Seguro de la fábrica de febrero
  perform erp.case_entry(e, '2026-02-28', 'Seguro de la fábrica · febrero', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 13);
  -- 14. Amortización de febrero
  perform erp.post_depreciation(e, '2026-02-28');
  perform erp.case_mark(e, 14);
  -- 15. Ventas de febrero
  perform erp.case_invoice(e, 'sale', cli1, '2026-02-20', null, 'Mojos · febrero',
    '[{"account_no": "70100001", "amount": 22800, "tax_code": "IGIC7", "description": "Mojo rojo · 380 cajas"},
      {"account_no": "70100001", "amount": 14880, "tax_code": "IGIC7", "description": "Mojo verde · 240 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-02-25', null, 'Mojo picón · febrero',
    '[{"account_no": "70100001", "amount": 14700, "tax_code": "IGIC7", "description": "Mojo picón · 210 cajas"}]');
  perform erp.case_mark(e, 15);

  -- ============================== MARZO ==============================
  -- v0.74.0 · El aceite sube a 5,20 €/kg, el pimiento verde vuelve a 4,00 €/kg y se fabrica menos (800 cajas)
  -- 17. Compras de marzo
  perform erp.case_invoice(e, 'purchase', agri, '2026-03-05', 'AG-3', 'Verdura de marzo',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1400, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 350 kg"},
      {"account_no": "60100001", "amount": 600, "tax_code": "IGIC0", "description": "Pimienta picona · 100 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-03-05', 'DA-3', 'Aceite, vinagre y especias de marzo',
    '[{"account_no": "60100001", "amount": 5460, "tax_code": "IGIC0", "description": "Aceite · 1.050 kg a 5,20"},
      {"account_no": "60100001", "amount": 280, "tax_code": "IGIC7", "description": "Vinagre · 280 kg"},
      {"account_no": "60100001", "amount": 920, "tax_code": "IGIC7", "description": "Sal y especias · 115 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-03-07', 'EN-3', 'Envases de marzo',
    '[{"account_no": "60200001", "amount": 2880, "tax_code": "IGIC7", "description": "Frasco y tapa · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Etiqueta · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Caja de cartón · 800 u"}]');
  perform erp.case_mark(e, 17);
  -- 18. Suministros y gestoría de marzo
  perform erp.case_invoice(e, 'purchase', sumi, '2026-03-31', 'SU-3', 'Suministros de marzo',
    '[{"account_no": "62800001", "amount": 190, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 566, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 160, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-03-31', 'GE-3', 'Gestoría de marzo',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 18);
  -- 19. Nóminas de marzo
  perform erp.case_entry(e, '2026-03-31', 'Nóminas de marzo (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 9675, 0], ["64200001", 3000, 0], ["57200001", 0, 12675]]');
  perform erp.case_mark(e, 19);
  -- 20. Seguro de la fábrica de marzo
  perform erp.case_entry(e, '2026-03-31', 'Seguro de la fábrica · marzo', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 20);
  -- 21. Amortización de marzo
  perform erp.post_depreciation(e, '2026-03-31');
  perform erp.case_mark(e, 21);
  -- 22. Ventas de marzo
  perform erp.case_invoice(e, 'sale', cli1, '2026-03-20', null, 'Mojos · marzo',
    '[{"account_no": "70100001", "amount": 25200, "tax_code": "IGIC7", "description": "Mojo rojo · 420 cajas"},
      {"account_no": "70100001", "amount": 18600, "tax_code": "IGIC7", "description": "Mojo verde · 300 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-03-25', null, 'Mojo picón · marzo',
    '[{"account_no": "70100001", "amount": 8400, "tax_code": "IGIC7", "description": "Mojo picón · 120 cajas"}]');
  perform erp.case_mark(e, 22);

  -- La analítica: centros y productos
  perform erp.save_cost_setup(jsonb_build_object('company_id', e,
    'centers', '[
      {"code": "01", "name": "Recepción y limpieza", "name_en": "Receiving and cleaning", "kind": "production", "sort": 10, "out_unit": "kg", "base": "in", "normal_scrap_pct": 10, "normal_capacity": 1000,
       "description": "Lava, limpia y pesa la verdura (merma normal del 10 %)", "description_en": "Washes, cleans and weighs the vegetables (10 % normal scrap)"},
      {"code": "02", "name": "Molienda y mezcla", "name_en": "Grinding and mixing", "kind": "production", "sort": 20, "out_unit": "kg", "base": "out", "normal_capacity": 2500,
       "description": "Muele y mezcla con aceite, vinagre y especias; el mojo reposa antes de envasarse", "description_en": "Grinds and mixes with oil, vinegar and spices; the mojo rests before filling"},
      {"code": "03", "name": "Envasado", "name_en": "Filling", "kind": "production", "sort": 30, "out_unit": "jar", "base": "out", "normal_capacity": 10000,
       "description": "Llena y tapa los frascos de 250 g", "description_en": "Fills and caps the 250 g jars"},
      {"code": "04", "name": "Etiquetado y embalado", "name_en": "Labelling and packing", "kind": "production", "sort": 40, "out_unit": "box", "base": "out", "normal_capacity": 850,
       "description": "Dos procesos en un centro: etiqueta y mete 12 frascos en cada caja", "description_en": "Two processes in one centre: labels and packs 12 jars per box"},
      {"code": "05", "name": "Terminado", "name_en": "Finished goods", "kind": "finished", "sort": 50, "out_unit": "box", "base": "in", "normal_capacity": 850,
       "description": "Recibe lo acabado y acumula lo general de fábrica que no se puede asignar", "description_en": "Receives finished goods and collects the general factory costs that cannot be assigned"},
      {"code": "47", "name": "Mermas", "name_en": "Scrap", "kind": "scrap", "sort": 60,
       "description": "Los kilos perdidos y su coste (informativo)", "description_en": "The kilos lost and their cost (for information)"},
      {"code": "90", "name": "Administración (no incorporable)", "name_en": "Administration (not a production cost)", "kind": "outside", "sort": 90,
       "description": "Lo que no es coste de producción: va a la PyG", "description_en": "What is not a production cost: it goes to the P&L"}]'::jsonb,
    'products', '[
      {"code": "R", "name": "Mojo rojo", "name_en": "Red mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 60},
      {"code": "V", "name": "Mojo verde", "name_en": "Green mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 62},
      {"code": "P", "name": "Mojo picón", "name_en": "Hot mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 70}]'::jsonb));

  -- v0.74.0 · La ficha de costo 2026 (§3.2 del diseño v0.74.0)
  perform erp.cost_case_salsas_standards(e);

  -- El parte de enero
  v_jan := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 1,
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

  -- El parte de febrero (§4 del diseño v0.73.0): 20 kg de merma anormal en el verde (CC 01) y 100 kg de mojo verde en
  -- reposo al 50 % de la conversión (CC 02)
  v_feb := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 2,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 400, "unit": "kg", "amount": 1720},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 200, "unit": "kg", "amount": 1200},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 200},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2700},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 385, "unit": "kg", "amount": 1925},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 300, "unit": "kg", "amount": 1500},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 35, "unit": "kg", "amount": 280},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 30, "unit": "kg", "amount": 240},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2900},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 600},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3000, "unit": "unit", "amount": 900},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 2400, "unit": "unit", "amount": 720},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2400},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 160},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3000, "unit": "unit", "amount": 150},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 2400, "unit": "unit", "amount": 120},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 250, "unit": "unit", "amount": 150},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 200, "unit": "unit", "amount": 120},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1700},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 170},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1675},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 400, "qty_out": 340, "qty_scrap": 60},
      {"center": "01", "product": "P", "qty_in": 200, "qty_out": 180, "qty_scrap": 20},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 340, "qty_out": 750, "wip_qty": 100, "wip_pct": 50},
      {"center": "02", "product": "P", "qty_in": 180, "qty_out": 600},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 750, "qty_out": 3000},
      {"center": "03", "product": "P", "qty_in": 600, "qty_out": 2400},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3000, "qty_out": 250},
      {"center": "04", "product": "P", "qty_in": 2400, "qty_out": 200},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 250, "qty_out": 250},
      {"center": "05", "product": "P", "qty_in": 200, "qty_out": 200}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 380}, {"product": "V", "boxes": 240}, {"product": "P", "boxes": 210}]'::jsonb));

  -- v0.74.0 · El parte de marzo (§3.3 del diseño v0.74.0): aceite a 5,20 €/kg; 800 cajas, por debajo de la capacidad
  -- normal; los 100 kg de mojo verde en curso de febrero se terminan. Mano de obra, amortización, jefe de planta y
  -- seguro, fijos; agua, energía y otros, variables (la regla de siempre de erp.cost_default_behavior)
  v_mar := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 3,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 350, "unit": "kg", "amount": 1400},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 100, "unit": "kg", "amount": 600},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000, "behavior": "fixed"},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 190, "behavior": "variable"},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2808},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 360, "unit": "kg", "amount": 1872},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 150, "unit": "kg", "amount": 780},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 85, "unit": "kg", "amount": 85},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 45, "unit": "kg", "amount": 45},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 40, "unit": "kg", "amount": 320},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 15, "unit": "kg", "amount": 120},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2900, "behavior": "fixed"},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 470, "behavior": "variable"},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400, "behavior": "fixed"},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3600, "unit": "unit", "amount": 1080},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 1200, "unit": "unit", "amount": 360},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2400, "behavior": "fixed"},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 96, "behavior": "variable"},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500, "behavior": "fixed"},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3600, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 1200, "unit": "unit", "amount": 60},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 300, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 100, "unit": "unit", "amount": 60},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1700, "behavior": "fixed"},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 160, "behavior": "variable"},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1675, "behavior": "fixed"},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450, "behavior": "fixed"},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 350, "qty_out": 315, "qty_scrap": 35},
      {"center": "01", "product": "P", "qty_in": 100, "qty_out": 90, "qty_scrap": 10},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 315, "qty_out": 900},
      {"center": "02", "product": "P", "qty_in": 90, "qty_out": 300},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 900, "qty_out": 3600},
      {"center": "03", "product": "P", "qty_in": 300, "qty_out": 1200},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3600, "qty_out": 300},
      {"center": "04", "product": "P", "qty_in": 1200, "qty_out": 100},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 300, "qty_out": 300},
      {"center": "05", "product": "P", "qty_in": 100, "qty_out": 100}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 420}, {"product": "V", "boxes": 300}, {"product": "P", "boxes": 120}]'::jsonb));

  -- 9 y 16. Cerrar enero y luego febrero (en «hasta el cierre», los dos quedan en borrador: los cierra quien estudia)
  if p_mode = 'full' then
    perform erp.close_cost_month(v_jan);
    perform erp.close_cost_month(v_feb);
  end if;
  -- 23. Marzo queda en borrador en los dos modos: se cierra después de febrero (v0.74.0)
end $$;
