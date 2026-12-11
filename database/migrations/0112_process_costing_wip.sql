-- =====================================================================
-- 0112 · v0.73.0 · COSTES II: producción en curso, merma anormal y precio medio (ADR 0084)
-- ---------------------------------------------------------------------
-- Diseño v0.73.0 (11-12-2026), capa 2 del plan de costes, sobre la capa 1 (0111, ADR 0083):
--   · Merma normal por centro (cost_centers.normal_scrap_pct). La merma del mes (cost_flows.qty_scrap) que supera la
--     normal es ANORMAL: no la paga el producto, va a la PyG (gasto del periodo), valorada al coste por unidad buena
--     esperada del centro (lectura A de Diosvely, AF-70: Resolución ICAC 14-04-2015, norma 6.ª.1, y NIC 2, párr. 16.a).
--   · Producción en curso final por centro y producto (cost_flows.wip_qty y wip_pct): UNIDADES EQUIVALENTES por el
--     método de la media. El material y lo recibido del centro anterior entran al 100 %; la conversión, según el avance.
--     La inicial sale del mes anterior cerrado (erp.cost_wip, que guarda el cierre).
--   · Precio medio ponderado con la existencia inicial del mes anterior cerrado; valor final redondeado a céntimos de
--     cajas finales × valor total / cajas totales.
--   · Cierre: 350 / 712 por la variación de los productos terminados y 330 / 710 por la de la producción en curso (solo
--     si no son 0). Orden de los meses: no se cierra uno con un mes anterior abierto, ni se reabre con uno posterior
--     cerrado (ya lo hacía la 0111; la fase 96 lo prueba).
--   · Cuentas controladas: la 33 y la 710, del inventario del cierre y de costes (como la 35 y la 712).
--   · Caso «Salsas Laurisilva»: IGIC 0 % en la verdura y el aceite (AF-67) y el mes de febrero; los dos meses en
--     borrador en «hasta el cierre», cerrados en «completo».
--   · AF-63 (solo texto): el comentario de la 39 en erp.cash_cycle.
-- Pruebas: fase 96 (nueva), fase 95 (la capa 1 sigue cuadrando) y fase 80. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Columnas y tabla nuevas
-- ---------------------------------------------------------------------
alter table erp.cost_centers add column if not exists normal_scrap_pct numeric(5, 2)
  check (normal_scrap_pct between 0 and 100);
comment on column erp.cost_centers.normal_scrap_pct is 'Normal scrap of the centre, as % of what enters: above it, the scrap is abnormal and goes to the P&L';

alter table erp.cost_flows add column if not exists wip_qty numeric(14, 3) not null default 0 check (wip_qty >= 0);
alter table erp.cost_flows add column if not exists wip_pct numeric(5, 2) not null default 0 check (wip_pct between 0 and 100);
comment on column erp.cost_flows.qty_scrap is 'Total scrap of the month (normal + abnormal), in the unit that enters the centre';
comment on column erp.cost_flows.wip_qty is 'Work in progress at month end (in the centre output unit): it has all its materials';
comment on column erp.cost_flows.wip_pct is 'Degree of completion of the work in progress for conversion costs (%)';

alter table erp.cost_months add column if not exists wip_entry_id uuid references erp.journal_entries (id) on delete set null;
alter table erp.cost_months add column if not exists wip_reverse_entry_id uuid references erp.journal_entries (id) on delete set null;
create index if not exists cost_months_wip_entry_idx on erp.cost_months (wip_entry_id);
create index if not exists cost_months_wip_reverse_entry_idx on erp.cost_months (wip_reverse_entry_id);
comment on column erp.cost_months.wip_entry_id is 'The change in work in progress entry (33 / 710) of the close';

create table if not exists erp.cost_wip (
  month_id          uuid not null references erp.cost_months (id) on delete cascade,
  company_id        uuid not null references erp.companies (id) on delete cascade,
  center_id         uuid not null references erp.cost_centers (id) on delete cascade,
  product_id        uuid not null references erp.cost_products (id) on delete cascade,
  qty               numeric(14, 3) not null,
  pct               numeric(5, 2) not null,
  value_material    numeric(14, 2) not null,     -- lo recibido y el material (al 100 %)
  value_conversion  numeric(14, 2) not null,     -- la conversión (según el avance)
  value             numeric(14, 2) not null,
  primary key (month_id, center_id, product_id)
);
comment on table erp.cost_wip is 'Work in progress at the close of a costing month, by centre and product (equivalent units, average method)';
create index if not exists cost_wip_company_idx on erp.cost_wip (company_id);
create index if not exists cost_wip_center_idx on erp.cost_wip (center_id);
create index if not exists cost_wip_product_idx on erp.cost_wip (product_id);
alter table erp.cost_wip enable row level security;
drop policy if exists read on erp.cost_wip;
create policy read on erp.cost_wip for select to authenticated using (erp.can_read(company_id));
revoke all on erp.cost_wip from anon, public;
revoke insert, update, delete, truncate on erp.cost_wip from authenticated;
grant select on erp.cost_wip to authenticated;

-- ---------------------------------------------------------------------
-- 2) Datos maestros y parte del mes: la merma normal del centro y la producción en curso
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
    insert into erp.cost_centers (company_id, code, name, name_en, description, description_en, kind, sort, out_unit, base, normal_scrap_pct)
    values (v_company, upper(btrim(c->>'code')), btrim(c->>'name'), nullif(btrim(c->>'name_en'), ''),
            nullif(btrim(c->>'description'), ''), nullif(btrim(c->>'description_en'), ''), c->>'kind',
            coalesce((c->>'sort')::int, 0), nullif(c->>'out_unit', ''), nullif(c->>'base', ''),
            (nullif(c->>'normal_scrap_pct', ''))::numeric)
    on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en,
      description = excluded.description, description_en = excluded.description_en, kind = excluded.kind,
      sort = excluded.sort, out_unit = excluded.out_unit, base = excluded.base, normal_scrap_pct = excluded.normal_scrap_pct;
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
create or replace function erp.save_cost_month(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int;
  v_month int := (p->>'month')::int;
  m erp.cost_months; c jsonb; v_center erp.cost_centers; v_prod uuid; i int := 0; v_wq numeric; v_wp numeric;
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

-- ---------------------------------------------------------------------
-- 3) El cálculo
-- ---------------------------------------------------------------------
-- Reparto por la base del centro. v0.73.0: la base «lo que sale» cuenta en unidades equivalentes: el material por lo
-- terminado + lo que queda en curso (al 100 %) y la conversión por lo terminado + lo que queda en curso × su avance.
create or replace function erp.cost_allocations(p_month uuid)
returns table (center_id uuid, product_id uuid, materials numeric, conversion numeric)
language sql stable security definer set search_path = erp, public as $$
  with pool as (   -- lo que hay que repartir en cada centro: materiales y conversión sin producto
    select i.center_id, sum(i.amount) filter (where i.concept = 'material') as mat,
           sum(i.amount) filter (where i.concept <> 'material') as conv
    from erp.cost_inputs i where i.month_id = p_month and i.product_id is null group by i.center_id),
  base as (
    select f.center_id, f.product_id, p.code,
           case c.base when 'in' then f.qty_in else f.qty_out + f.wip_qty end as qm,
           case c.base when 'in' then f.qty_in else f.qty_out + f.wip_qty * f.wip_pct / 100 end as qc
    from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id join erp.cost_products p on p.id = f.product_id
    where f.month_id = p_month),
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

-- Un centro y un producto (interna): con lo que entra al centro, lo que queda en curso, la merma anormal y lo que pasa
-- al siguiente. Método de la media: la producción en curso inicial se suma a lo del mes.
--   material (100 %):  pool_m = curso inicial (material) + recibido + materiales  ÷ (terminado + en curso + anormal)
--   conversión:        pool_c = curso inicial (conversión) + conversión          ÷ (terminado + en curso × avance + anormal)
create or replace function erp.cost_step(p_received numeric, p_open_m numeric, p_open_c numeric, p_materials numeric,
  p_conversion numeric, p_out numeric, p_wip numeric, p_pct numeric, p_abnormal numeric)
returns table (eq_mat numeric, eq_conv numeric, mat_unit numeric, conv_unit numeric, wip_mat numeric, wip_conv numeric,
               abnormal_cost numeric, gross numeric, transferred numeric)
language sql immutable as $$
  with b as (
    select p_open_m + p_received + p_materials as pm, p_open_c + p_conversion as pc,
           p_out + p_wip + p_abnormal as em, p_out + p_wip * p_pct / 100 + p_abnormal as ec),
  u as (select b.*, case when b.em > 0 then b.pm / b.em end as mu, case when b.ec > 0 then b.pc / b.ec end as cu from b),
  v as (select u.*, coalesce(round(p_wip * u.mu, 2), 0) as wm, coalesce(round(p_wip * p_pct / 100 * u.cu, 2), 0) as wc,
               coalesce(round(p_abnormal * coalesce(u.mu, 0) + p_abnormal * coalesce(u.cu, 0), 2), 0) as ab from u)
  select v.em, v.ec, round(v.mu, 6), round(v.cu, 6), v.wm, v.wc, v.ab, v.pm + v.pc, v.pm + v.pc - v.wm - v.wc - v.ab from v;
$$;
revoke all on function erp.cost_step(numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric) from public, anon, authenticated;

-- El mes de costes cerrado más reciente antes de este (de donde salen la producción en curso y el almacén iniciales)
create or replace function erp.cost_prev_month(p_month uuid)
returns uuid language sql stable security definer set search_path = erp, public as $$
  select x.id from erp.cost_months m join erp.cost_months x on x.company_id = m.company_id
  where m.id = p_month and x.status = 'closed' and (x.year, x.month) < (m.year, m.month)
  order by x.year desc, x.month desc limit 1;
$$;
revoke all on function erp.cost_prev_month(uuid) from public, anon, authenticated;

create or replace function erp.cost_month_calc(p_month uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  m erp.cost_months; v_from date; v_to date; v_prev uuid; v_ready boolean;
  v_steps jsonb; v_products jsonb; v_scrap jsonb; v_wip jsonb; v_wh jsonb; v_balance jsonb; v_outside numeric; v_out jsonb;
  v_mat numeric; v_conv numeric; v_over numeric; v_prod numeric; v_fin numeric;
  v_finished numeric; v_wip_close numeric; v_wip_open numeric; v_abn numeric;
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
               'wip_variation', v_wip_close - v_wip_open),
    -- Dónde ha ido el coste incurrido en fábrica: terminado + en curso (variación) + merma anormal = incurrido
    'destination', jsonb_build_object('incurred', v_prod, 'finished', v_finished, 'wip', v_wip_close, 'wip_opening', v_wip_open,
               'abnormal', v_abn, 'outside', v_outside, 'difference', v_prod + v_wip_open - v_finished - v_wip_close - v_abn),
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
-- 4) Cerrar y reabrir el mes: 350 / 712 (productos terminados) y 330 / 710 (producción en curso)
-- ---------------------------------------------------------------------
-- Un asiento de variación de existencias (interna): existencias al Debe y variación al Haber si sube; al revés si baja
create or replace function erp.cost_variation_entry(m erp.cost_months, p_fy uuid, p_date date, p_stock text, p_stock_name text,
  p_var text, p_var_name text, p_amount numeric, p_desc text, p_line text)
returns uuid language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_stock uuid; v_vacc uuid; v_entry uuid; v_digits int;
begin
  select posting_account_digits into v_digits from erp.companies where id = m.company_id;
  select id into v_stock from erp.gl_accounts where company_id = m.company_id and account_type = 'posting' and account_no like p_stock || '%' order by account_no limit 1;
  if v_stock is null then v_stock := erp.create_posting_account(m.company_id, rpad(p_stock, v_digits - 1, '0') || '1', p_stock_name); end if;
  select id into v_vacc from erp.gl_accounts where company_id = m.company_id and account_type = 'posting' and account_no like p_var || '%' order by account_no limit 1;
  if v_vacc is null then v_vacc := erp.create_posting_account(m.company_id, rpad(p_var, v_digits - 1, '0') || '1', p_var_name); end if;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (m.company_id, p_fy, p_date, p_desc || ' · costes ' || lpad(m.month::text, 2, '0') || '/' || m.year)
  returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
    (v_entry, m.company_id, 1, case when p_amount > 0 then v_stock else v_vacc end, abs(p_amount), 0, p_line),
    (v_entry, m.company_id, 2, case when p_amount > 0 then v_vacc else v_stock end, 0, abs(p_amount), p_line);
  return v_entry;
end $$;
revoke all on function erp.cost_variation_entry(erp.cost_months, uuid, date, text, text, text, text, numeric, text, text) from public, anon, authenticated;

create or replace function erp.close_cost_month(p_month uuid)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  m erp.cost_months; calc jsonb; v_fy erp.fiscal_years; v_date date; v_entry uuid; v_wentry uuid; v_no int; v_wno int;
  v_var numeric; v_wvar numeric; v_case text; v_step int;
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
  -- El orden de los meses: no se cierra uno con un mes posterior cerrado ni con uno anterior abierto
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

  -- El almacén a precio medio ponderado (NRV 10.ª), con la existencia inicial del mes anterior cerrado
  delete from erp.cost_valuations where month_id = m.id;
  insert into erp.cost_valuations (month_id, company_id, product_id, opening_boxes, opening_value, produced, production_cost,
                                   sold, closing_boxes, unit_cost, closing_value)
  select m.id, m.company_id, p.id, (w->>'opening_boxes')::numeric, (w->>'opening_value')::numeric, (w->>'produced')::numeric,
         (w->>'production_cost')::numeric, (w->>'sold')::numeric, (w->>'closing_boxes')::numeric,
         coalesce((w->>'unit_cost')::numeric, 0), (w->>'closing_value')::numeric
  from jsonb_array_elements(calc->'warehouse') w join erp.cost_products p on p.company_id = m.company_id and p.code = w->>'product';
  if exists (select 1 from erp.cost_valuations where month_id = m.id and closing_boxes < 0) then
    raise exception 'More boxes sold than available: check the sales of the month';
  end if;

  -- La producción en curso final (la inicial del mes siguiente)
  delete from erp.cost_wip where month_id = m.id;
  insert into erp.cost_wip (month_id, company_id, center_id, product_id, qty, pct, value_material, value_conversion, value)
  select m.id, m.company_id, c.id, p.id, (w->>'qty')::numeric, (w->>'pct')::numeric, (w->>'value_material')::numeric,
         (w->>'value_conversion')::numeric, (w->>'value')::numeric
  from jsonb_array_elements(calc->'wip') w
  join erp.cost_centers c on c.company_id = m.company_id and c.code = w->>'center'
  join erp.cost_products p on p.company_id = m.company_id and p.code = w->>'product'
  where (w->>'qty')::numeric > 0;

  -- Los asientos: la variación de las existencias finales frente a las iniciales (solo si no es 0)
  select coalesce(sum(closing_value - opening_value), 0) into v_var from erp.cost_valuations where month_id = m.id;
  v_wvar := (calc#>>'{totals,wip_variation}')::numeric;
  if v_var <> 0 then
    v_entry := erp.cost_variation_entry(m, v_fy.id, v_date, '350', 'Productos terminados', '712',
                 'Variación de existencias de productos terminados', v_var, 'Variación de existencias de productos terminados',
                 'Existencias finales a precio medio ponderado');
    update erp.cost_months set close_entry_id = v_entry where id = m.id;   -- antes de contabilizar: ya no es un asiento manual
    v_no := erp.post_entry(v_entry);
  end if;
  if v_wvar <> 0 then
    v_wentry := erp.cost_variation_entry(m, v_fy.id, v_date, '330', 'Productos en curso', '710',
                  'Variación de existencias de productos en curso', v_wvar, 'Variación de existencias de productos en curso',
                  'Producción en curso por unidades equivalentes');
    update erp.cost_months set wip_entry_id = v_wentry where id = m.id;
    v_wno := erp.post_entry(v_wentry);
  end if;
  update erp.cost_months set status = 'closed', closed_at = now(), close_entry_id = v_entry, wip_entry_id = v_wentry where id = m.id;

  -- Si la empresa es la de un caso, los asientos cuentan como el paso «cerrar el mes» que le toca (el 1.º mes, el
  -- primer paso de cierre de costes; el 2.º, el segundo…)
  select case_key into v_case from erp.companies where id = m.company_id;
  if v_case is not null and (v_entry is not null or v_wentry is not null) then
    select s.n into v_step from erp.case_steps s where s.case_key = v_case and s.screen = 'cost_month' order by s.n
    offset (select count(*) from erp.cost_months x where x.company_id = m.company_id and (x.year, x.month) < (m.year, m.month))
    limit 1;
    if v_step is not null then
      insert into erp.case_entries (company_id, n, entry_id)
      select m.company_id, v_step, x from unnest(array[v_entry, v_wentry]) x where x is not null
      on conflict do nothing;
    end if;
  end if;
  return jsonb_build_object('month_id', m.id, 'entry_no', v_no, 'amount', v_var, 'wip_entry_no', v_wno, 'wip_amount', v_wvar);
end $$;

create or replace function erp.reopen_cost_month(p_month uuid)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare m erp.cost_months; v_rev uuid; v_wrev uuid; v_no int; v_wno int; v_date date;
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
  if m.wip_entry_id is not null then
    select posting_date into v_date from erp.journal_entries where id = m.wip_entry_id;
    v_wno := erp.adjust_reverse(m.wip_entry_id, v_date, 'Mes de costes reabierto');
    select reversed_by into v_wrev from erp.journal_entries where id = m.wip_entry_id;
    delete from erp.case_entries where entry_id = m.wip_entry_id;
  end if;
  delete from erp.cost_valuations where month_id = m.id;
  delete from erp.cost_wip where month_id = m.id;
  update erp.cost_months set status = 'draft', closed_at = null, reverse_entry_id = v_rev, wip_reverse_entry_id = v_wrev where id = m.id;
  return jsonb_build_object('month_id', m.id, 'entry_no', v_no, 'wip_entry_no', v_wno);
end $$;

revoke all on function erp.save_cost_setup(jsonb), erp.save_cost_month(jsonb), erp.cost_month_calc(uuid),
  erp.close_cost_month(uuid), erp.reopen_cost_month(uuid) from public, anon;
grant execute on function erp.save_cost_setup(jsonb), erp.save_cost_month(jsonb), erp.cost_month_calc(uuid),
  erp.close_cost_month(uuid), erp.reopen_cost_month(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 5) Cuentas controladas: la 33 y la 710, también del cierre del mes de costes
-- ---------------------------------------------------------------------
insert into erp.control_rules (account_prefix, modules, side, note, note_en) values
('33',  '{inventory,costs}', 'both', 'Productos en curso: los mueve el inventario del cierre o el cierre del mes de costes.',
        'Work in progress: posted by the year-end count or by the close of a costing month.'),
('710', '{inventory,costs}', 'both', 'Variación de existencias de productos en curso: la contabiliza el inventario del cierre o el cierre del mes de costes.',
        'Change in work in progress: posted by the year-end count or by the close of a costing month.')
on conflict (account_prefix) do update set modules = excluded.modules, side = excluded.side, note = excluded.note, note_en = excluded.note_en;

-- ---------------------------------------------------------------------
-- 6) Funciones que ya existían y cambian
-- ---------------------------------------------------------------------
-- 0112 · los asientos del cierre de un mes de costes (350 / 712 y 330 / 710) no son manuales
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
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- 0112 · el cierre de un mes de costes, con su origen (también el asiento de la producción en curso)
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
              WHERE ((COALESCE(e.reversal_of, e.id) IN (cm.close_entry_id, cm.wip_entry_id)) OR (e.id IN (cm.reverse_entry_id, cm.wip_reverse_entry_id)) OR (e.reversed_by IN (cm.reverse_entry_id, cm.wip_reverse_entry_id))))) THEN 'costs'::text
            WHEN (e.reversal_of IS NOT NULL) THEN 'reversal'::text
            ELSE 'manual'::text
        END;
$function$
;

-- 0112 · los asientos del cierre de un mes de costes solo se deshacen reabriendo el mes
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
    if exists (select 1 from erp.cost_months where new.reversal_of in (close_entry_id, wip_entry_id)) then
      raise exception 'This entry belongs to a costing month: undo it by reopening the month in Costs';
    end if;
  end if;
  return new;
end $function$
;

-- 0112 · AF-63: el comentario de la 39 en el ciclo del dinero (las fases no la suman; en las NOF resta por el prefijo 3).
--   Solo cambia el comentario; el cálculo es el de la 0109.
create or replace function erp.cash_cycle(p_company uuid, p_year integer, p_to_date date default null)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_fy    erp.fiscal_years;
  v_to    date;
  v_days  integer;
  v_open  boolean;
  a       record;
  -- saldos medios (activo en positivo, pasivo en positivo) y movimientos del periodo
  merch numeric := 0; mp numeric := 0; wip numeric := 0; fg numeric := 0; cust numeric := 0; supp numeric := 0;
  cons_merch numeric := 0; cons_mp numeric := 0; purch numeric := 0; prod numeric := 0; var71 numeric := 0; sales numeric := 0;
  nof_a numeric := 0; nof_p numeric := 0; inv_now numeric := 0; cust_now numeric := 0; supp_now numeric := 0;
  v_avg numeric;
  industrial boolean;
  pm_a numeric; pm_f numeric; pm_v numeric; pm_c numeric; pm_p numeric; cogs numeric;
  fm numeric;
  b jsonb;
  d numeric;
begin
  if not erp.can_report(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then return null; end if;
  v_to := least(coalesce(p_to_date, v_fy.ending_date), v_fy.ending_date);
  v_days := v_to - v_fy.starting_date + 1;
  v_open := exists (select 1 from erp.journal_entries e where e.fiscal_year_id = v_fy.id and e.entry_type = 'opening' and e.status = 'posted');

  for a in select * from erp.cycle_accounts(p_company, p_year, v_to) loop
    v_avg := case when v_open then (a.opening + a.closing) / 2 else a.closing end;
    -- existencias de cada fase (las fases no suman el deterioro, la 39; en las NOF sí resta, porque entra con el prefijo 3)
    if a.account_no like '30%' then merch := merch + v_avg; end if;
    if a.account_no ~ '^3[12]' then mp := mp + v_avg; end if;
    if a.account_no ~ '^3[34]' then wip := wip + v_avg; end if;
    if a.account_no like '35%' then fg := fg + v_avg; end if;
    -- clientes (sin anticipos de clientes ni envases) y proveedores (sin anticipos ni envases)
    if a.account_no ~ '^43[0-6]' then cust := cust + v_avg; cust_now := cust_now + a.closing; end if;
    if a.account_no ~ '^40[0-5]' then supp := supp - v_avg; supp_now := supp_now - a.closing; end if;
    -- movimientos del periodo (los gastos en positivo, las ventas en positivo)
    if a.account_no ~ '^(600|6060|6080|6090|610)' then cons_merch := cons_merch + a.flow; end if;
    if a.account_no ~ '^(60[12]|606[12]|608[12]|609[12]|61[12])' then cons_mp := cons_mp + a.flow; end if;
    if a.account_no like '60%' then purch := purch + a.flow; end if;
    if a.account_no ~ '^(60[12]|606[12]|608[12]|609[12]|61[12]|607|62|64|68)' then prod := prod + a.flow; end if;
    if a.account_no like '71%' then var71 := var71 + a.flow; end if;
    if a.account_no like '70%' then sales := sales - a.flow; end if;
    -- NOF a la fecha (H3): activo y pasivo corriente de la explotación, sin tesorería
    if a.account_no ~ '^(3|407|43[0-6]|44|460|47[0-3]|490)' then nof_a := nof_a + a.closing; end if;
    if a.account_no ~ '^(40[0-5]|41|438|465|466|47[5-7])' then nof_p := nof_p - a.closing; end if;
    if a.account_no like '3%' then inv_now := inv_now + a.closing; end if;
  end loop;

  industrial := abs(mp) + abs(wip) + abs(fg) + abs(cons_mp) > 0;
  cogs := prod + var71;                                   -- coste de ventas: producción ± variación de existencias (71)
  d := v_days::numeric;
  pm_a := case when industrial then case when cons_mp > 0 then round(mp / cons_mp * d, 1) end
               else case when cons_merch > 0 then round(merch / cons_merch * d, 1) end end;
  pm_f := case when industrial and prod > 0 then round(wip / prod * d, 1) end;
  pm_v := case when industrial and cogs > 0 then round(fg / cogs * d, 1) end;
  pm_c := case when sales > 0 then round(cust / sales * d, 1) end;
  pm_p := case when purch > 0 then round(supp / purch * d, 1) end;

  select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance', v_to) f;
  fm := coalesce((b->>'AC')::numeric, 0) - coalesce((b->>'PC')::numeric, 0);

  return jsonb_build_object(
    'to_date', v_to, 'days', v_days, 'with_opening', v_open, 'industrial', industrial,
    'pm_storage', pm_a, 'pm_production', pm_f, 'pm_sale', pm_v, 'pm_collection', pm_c, 'pm_payment', pm_p,
    'pmm_economic', case when pm_c is not null then coalesce(pm_a, 0) + coalesce(pm_f, 0) + coalesce(pm_v, 0) + pm_c end,
    'pmm_financial', case when pm_c is not null then coalesce(pm_a, 0) + coalesce(pm_f, 0) + coalesce(pm_v, 0) + pm_c - coalesce(pm_p, 0) end,
    'avg', jsonb_build_object('merch', merch, 'mp', mp, 'wip', wip, 'fg', fg, 'customers', cust, 'suppliers', supp),
    'flows', jsonb_build_object('cons_merch', cons_merch, 'cons_mp', cons_mp, 'purchases', purch, 'production', prod,
                                'cogs', cogs, 'sales', sales),
    'nof_assets', nof_a, 'nof_liabilities', nof_p, 'nof', nof_a - nof_p, 'fm', fm, 'fm_minus_nof', fm - (nof_a - nof_p),
    'inventory', inv_now, 'customers', cust_now, 'suppliers', supp_now);
end $$;

-- ---------------------------------------------------------------------
-- 7) El caso «Salsas Laurisilva, S. L. (ficticia)»: enero y febrero de 2026
--    AF-67: la verdura y el aceite, con IGIC 0 % (Ley 4/2012 de Canarias, art. 52); el resto, al 7 %.
--    AF-68: el tipo del IGIC de las ventas de mojo (7 %) queda pendiente de validar por Diosvely.
-- ---------------------------------------------------------------------
insert into erp.cases (key, sort, title, title_en, description, description_en, tax_territory, legal_form, year, company_name) values
('salsas_laurisilva', 20, 'Salsas Laurisilva, S. L. (ficticia) · el coste de un frasco, fase a fase',
 'Salsas Laurisilva, S. L. (fictitious) · the cost of a jar, stage by stage',
 'Fábrica de mojos de Tenerife (IGIC), enero y febrero de 2026: compras, nóminas, suministros, amortización y ventas en la financiera, y en la analítica cinco centros en cadena (recepción, molienda, envasado, etiquetado y terminado) por los que pasan tres mojos. En febrero se pudre un lote de pimiento verde (merma anormal, a la PyG) y quedan 100 kg de mojo verde en reposo (producción en curso). Al cerrar cada mes, el coste por caja a precio medio ponderado y los asientos de variación de existencias (35 / 712 y 33 / 710). En «hasta el cierre», los dos meses quedan en borrador para cerrarlos tú.',
 'A mojo sauce factory in Tenerife (IGIC), January and February 2026: purchases, payroll, utilities, depreciation and sales in financial accounting, and in cost accounting five chained centres (receiving, grinding, filling, labelling and finished goods) that three sauces go through. In February a batch of green peppers rots (abnormal scrap, to the P&L) and 100 kg of green mojo are left resting (work in progress). At each month end, the cost per box at weighted average and the change in inventories entries (35 / 712 and 33 / 710). In «until closing», both months are left as drafts for you to close.',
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
 '601 / 602 y 472 a 400 · 16.255', 'Verdura, aceite, vinagre y especias (601); frascos, etiquetas y cajas (602). La verdura y el aceite llevan IGIC del 0 % (Ley 4/2012 de Canarias, art. 52); el resto, del 7 %. En la analítica, cada material va a su centro y a su producto.',
 'Vegetables, oil, vinegar and spices (601); jars, labels and boxes (602). Vegetables and oil carry 0 % IGIC (Canary Islands Act 4/2012, art. 52); the rest, 7 %. In cost accounting, each material goes to its centre and product.', 'invoices', null),
('salsas_laurisilva', 4, 'year', '31 de enero', '31 January', 'Suministros y gestoría', 'Utilities and accounting services',
 '628 y 623 y 472 a 410 (y 4751)', 'Agua y energía (628) van a los centros de producción; la gestoría (623) es de administración: no es coste de producción.',
 'Water and energy (628) go to the production centres; the accounting firm (623) is administration: not a production cost.', 'invoices', null),
('salsas_laurisilva', 5, 'year', '31 de enero', '31 January', 'Nóminas de enero', 'January payroll',
 '640 y 642 a 572 · 13.100', 'Simplificación: sueldos y Seguridad Social juntos en el grupo 64, pagados en el mes. Cada centro recibe su mano de obra; la de administración (2.000 €) va a la PyG.',
 'Simplification: wages and social security together in group 64, paid in the month. Each centre gets its labour; administration (€2,000) goes to the P&L.', 'entries', null),
('salsas_laurisilva', 6, 'year', '31 de enero', '31 January', 'Seguro de la fábrica', 'Factory insurance',
 '625 a 572 · 450', 'Es general de fábrica y no se puede asignar a un centro: va al centro Terminado y se reparte por cajas producidas.',
 'It is a general factory cost that cannot be assigned to a centre: it goes to the Finished goods centre and is spread by boxes produced.', 'entries', null),
('salsas_laurisilva', 7, 'year', '31 de enero', '31 January', 'Amortización de enero', 'January depreciation',
 '681 a 281 · 900', 'La amortización de cada máquina es coste del centro donde trabaja.', 'Each machine depreciation is a cost of the centre where it works.', 'assets', null),
('salsas_laurisilva', 8, 'year', 'Enero', 'January', 'Ventas de enero', 'January sales',
 '430 a 701 y 477 · 48.860', '780 cajas vendidas: 350 de rojo, 280 de verde y 150 de picón. Quedan 120 cajas en el almacén.',
 '780 boxes sold: 350 red, 280 green and 150 hot. 120 boxes remain in the warehouse.', 'invoices', null),
('salsas_laurisilva', 9, 'closing', '31 de enero', '31 January', 'Cerrar el mes de costes de enero', 'Close the January costing month',
 '350 a 712 · 4.023,25', 'Si la analítica cuadra con el grupo 6, las 120 cajas del almacén se valoran a precio medio ponderado (NRV 10.ª) y la variación de existencias pasa a la financiera.',
 'If cost accounting balances with group 6, the 120 boxes in the warehouse are valued at weighted average cost (NRV 10) and the change in inventories goes to financial accounting.', 'cost_month', null),
('salsas_laurisilva', 10, 'year', '5 y 7 de febrero', '5 and 7 February', 'Compras de febrero', 'February purchases',
 '601 / 602 y 472 a 400 · 15.955', 'Los mismos precios que en enero, salvo el pimiento verde: 4,30 €/kg (antes 4,00). La verdura y el aceite, con IGIC del 0 %.',
 'The same prices as in January, except green peppers: €4.30/kg (was €4.00). Vegetables and oil, with 0 % IGIC.', 'invoices', null),
('salsas_laurisilva', 11, 'year', '28 de febrero', '28 February', 'Suministros y gestoría de febrero', 'February utilities and accounting services',
 '628 y 623 y 472 a 410 (y 4751)', 'Agua, energía y otros suministros (1.130 €) a los centros; la gestoría (300 €), a administración.',
 'Water, energy and other utilities (€1,130) to the centres; the accounting firm (€300), to administration.', 'invoices', null),
('salsas_laurisilva', 12, 'year', '28 de febrero', '28 February', 'Nóminas de febrero', 'February payroll',
 '640 y 642 a 572 · 12.675', 'La mano de obra de cada centro, el jefe de planta (1.675 €) y la administración (2.000 €).',
 'The labour of each centre, the plant manager (€1,675) and administration (€2,000).', 'entries', null),
('salsas_laurisilva', 13, 'year', '28 de febrero', '28 February', 'Seguro de la fábrica de febrero', 'February factory insurance',
 '625 a 572 · 450', 'General de fábrica: al centro Terminado, repartido por cajas producidas.',
 'General factory cost: to the Finished goods centre, spread by boxes produced.', 'entries', null),
('salsas_laurisilva', 14, 'year', '28 de febrero', '28 February', 'Amortización de febrero', 'February depreciation',
 '681 a 281 · 900', 'El molino (400 €) y la envasadora (500 €), como en enero.', 'The grinder (€400) and the filling machine (€500), as in January.', 'assets', null),
('salsas_laurisilva', 15, 'year', 'Febrero', 'February', 'Ventas de febrero', 'February sales',
 '430 a 701 y 477 · 52.380', '830 cajas vendidas: 380 de rojo, 240 de verde y 210 de picón. Quedan 140 cajas en el almacén.',
 '830 boxes sold: 380 red, 240 green and 210 hot. 140 boxes remain in the warehouse.', 'invoices', null),
('salsas_laurisilva', 16, 'closing', '28 de febrero', '28 February', 'Cerrar el mes de costes de febrero', 'Close the February costing month',
 '350 a 712 · 641,44 y 330 a 710 · 625', 'Se pudrió un lote de pimiento verde: la merma que pasa del 10 % normal (140 €) va a la PyG. Quedan 100 kg de mojo verde en reposo a medio hacer (625 €, por unidades equivalentes). El almacén se valora a precio medio ponderado con las cajas de enero.',
 'A batch of green peppers rotted: the scrap above the normal 10 % (€140) goes to the P&L. 100 kg of green mojo are left resting, half done (€625, by equivalent units). The warehouse is valued at weighted average with the January boxes.', 'cost_month', null);

-- El cargador (lo llama erp.load_case, que ya ha comprobado quién lo carga y que la empresa está vacía)
create or replace function erp.cost_case_salsas(e uuid, p_mode text)
returns void language plpgsql set search_path = erp, public set jit = off as $$
declare
  c text; agri uuid; dist uuid; envs uuid; maq uuid; sumi uuid; gest uuid; cli1 uuid; cli2 uuid;
  f uuid; v_jan uuid; v_feb uuid;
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

  -- La analítica: centros y productos
  perform erp.save_cost_setup(jsonb_build_object('company_id', e,
    'centers', '[
      {"code": "01", "name": "Recepción y limpieza", "name_en": "Receiving and cleaning", "kind": "production", "sort": 10, "out_unit": "kg", "base": "in", "normal_scrap_pct": 10,
       "description": "Lava, limpia y pesa la verdura (merma normal del 10 %)", "description_en": "Washes, cleans and weighs the vegetables (10 % normal scrap)"},
      {"code": "02", "name": "Molienda y mezcla", "name_en": "Grinding and mixing", "kind": "production", "sort": 20, "out_unit": "kg", "base": "out",
       "description": "Muele y mezcla con aceite, vinagre y especias; el mojo reposa antes de envasarse", "description_en": "Grinds and mixes with oil, vinegar and spices; the mojo rests before filling"},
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

  -- 9 y 16. Cerrar enero y luego febrero (en «hasta el cierre», los dos quedan en borrador: los cierra quien estudia)
  if p_mode = 'full' then
    perform erp.close_cost_month(v_jan);
    perform erp.close_cost_month(v_feb);
  end if;
end $$;
revoke all on function erp.cost_case_salsas(uuid, text) from public, anon;
grant execute on function erp.cost_case_salsas(uuid, text) to authenticated;

-- Las empresas del caso que ya existen (cargadas con la 0111): el centro 01 con su merma normal del 10 %
update erp.cost_centers c set normal_scrap_pct = 10
from erp.companies co where co.id = c.company_id and co.case_key = 'salsas_laurisilva' and c.code = '01' and c.normal_scrap_pct is null;
