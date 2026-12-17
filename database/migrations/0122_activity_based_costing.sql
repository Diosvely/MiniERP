-- =====================================================================
-- 0122 · v0.83.0 · COSTES IX: costes ABC (por actividades) en la imprenta (ADR 0094)
-- ---------------------------------------------------------------------
-- Diseño v0.83.0 (17-12-2026). Mismo caso que la v0.82 (Imprenta Tabaiba Azul, mayo de 2026): los mismos 7.950 € de
-- indirectos y los mismos tres pedidos, repartidos de otra forma. El ABC no tiene norma propia; Control (AF-110) lo
-- apoya en la Resolución ICAC 14-04-2015 (BOE-A-2015-4394), norma 4.ª: criterios de reparto definidos y uniformes y
-- subactividad a gasto.
--   · Actividades del mes (abc_activities): su coste (el reparto de los indirectos reales del mes entre actividades,
--     a mano), su inductor y la cantidad normal del inductor al mes.
--   · Consumo de inductores de cada pedido (abc_driver_usage).
--   · Coste por inductor = coste / cantidad normal (si la real la supera, coste / real y no queda capacidad sin usar).
--     Asignado = coste por inductor × consumo real del pedido. Capacidad no usada = coste por inductor × (normal −
--     real): gasto del periodo, no va a los pedidos. Cuadre: Σ asignado + Σ no usada = coste de las actividades, y se
--     avisa si no son los indirectos reales del mes.
--   · Comparación con el reparto tradicional (erp.order_month, 0121: tasa por hora de máquina): indirectos, coste y
--     margen de cada pedido con los dos métodos, quién estaba sobrecosteado o subcosteado, y la conciliación de los dos.
--   · SOLO ANALÍTICO: no crea asientos. La contabilidad y la 330 / 710 siguen con la tasa por hora de máquina (cambiarlo
--     sería un cambio de criterio). Comercial y administración quedan fuera (normas 7.ª y 8.ª).
--   · Caso «imprenta_tabaiba»: las cuatro actividades y los consumos de mayo (§3 del diseño). Las empresas del caso
--     que ya existen reciben los datos al ejecutar esta migración.
--   · Control sobre la v0.82, AF-108: con el almacén activo, el paso 8 del cierre (inventario) no cuenta la 31 / 32
--     (las deja el cierre mensual del almacén): queda «no aplica» o «revisar» si no hay otras existencias.
-- Pruebas: fase 106 (nueva) y fase 104 (AF-108). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.abc_activities (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  year         int  not null,
  month        int  not null check (month between 1 and 12),
  code         text not null check (code ~ '^[0-9A-Z_-]{1,12}$'),
  name         text not null check (length(btrim(name)) between 1 and 80),
  name_en      text check (length(name_en) <= 80),
  driver       text not null check (length(btrim(driver)) between 1 and 80),      -- el inductor: lo que hace que cueste
  driver_en    text check (length(driver_en) <= 80),
  cost         numeric(14, 2) not null check (cost >= 0),                          -- coste de la actividad en el mes
  normal_qty   numeric(12, 2) not null check (normal_qty > 0),                     -- cantidad normal del inductor al mes
  sort         int  not null default 0,
  updated_at   timestamptz not null default now(),
  unique (company_id, year, month, code)
);
comment on table erp.abc_activities is 'Activity-based costing (analytical only): activities of a month with their cost (the real overhead split by hand), their cost driver and the normal driver quantity of the month';

create table if not exists erp.abc_driver_usage (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  activity_id  uuid not null references erp.abc_activities (id) on delete cascade,
  order_id     uuid not null references erp.work_orders (id) on delete cascade,
  qty          numeric(12, 2) not null check (qty >= 0),
  unique (activity_id, order_id)
);
comment on table erp.abc_driver_usage is 'Driver quantity that each order used of each activity in the month';

create index if not exists abc_activities_company_idx on erp.abc_activities (company_id, year, month);
create index if not exists abc_driver_usage_company_idx on erp.abc_driver_usage (company_id);
create index if not exists abc_driver_usage_order_idx on erp.abc_driver_usage (order_id);

do $$ declare t text; begin
  foreach t in array array['abc_activities', 'abc_driver_usage'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) Funciones puras (las mismas reglas que frontend/src/abc.js)
-- ---------------------------------------------------------------------
-- Coste por inductor = coste / cantidad normal; si la real supera la normal, coste / real (§2.3)
create or replace function erp.abc_rate(p_cost numeric, p_normal numeric, p_actual numeric)
returns numeric language sql immutable set search_path = erp, public as $$
  select case when greatest(coalesce(p_normal, 0), coalesce(p_actual, 0)) > 0
              then round(p_cost / greatest(coalesce(p_normal, 0), coalesce(p_actual, 0)), 6) else 0 end;
$$;
-- Capacidad no usada = coste por inductor × (normal − real), solo si la real es menor (§2.3)
create or replace function erp.abc_unused(p_cost numeric, p_normal numeric, p_actual numeric)
returns numeric language sql immutable set search_path = erp, public as $$
  select case when p_normal > 0 and coalesce(p_actual, 0) < p_normal then round(p_cost * (p_normal - coalesce(p_actual, 0)) / p_normal, 2) else 0 end;
$$;
revoke all on function erp.abc_rate(numeric, numeric, numeric), erp.abc_unused(numeric, numeric, numeric) from public, anon;
grant execute on function erp.abc_rate(numeric, numeric, numeric), erp.abc_unused(numeric, numeric, numeric) to authenticated;

-- ---------------------------------------------------------------------
-- 3) Guardar actividades y consumos (análisis: no toca la contabilidad)
-- ---------------------------------------------------------------------
-- Las actividades de un mes: { company_id, year, month, activities: [{ code, name, name_en, driver, driver_en, cost,
-- normal }] }. Sustituye las del mes (las que faltan se quitan con sus consumos; las que siguen guardan los suyos).
create or replace function erp.save_abc_activities(p jsonb)
returns int
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int; v_month int := (p->>'month')::int;
  x jsonb; n int := 0; v_code text; v_codes text[] := '{}';
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_month is null or v_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  for x in select * from jsonb_array_elements(coalesce(p->'activities', '[]')) loop
    n := n + 1;
    v_code := upper(btrim(coalesce(x->>'code', '')));
    if v_code !~ '^[0-9A-Z_-]{1,12}$' then raise exception 'Activity %: a code of up to 12 letters, digits or hyphens', n; end if;
    if v_code = any (v_codes) then raise exception 'Activity %: the code % is repeated', n, v_code; end if;
    if nullif(btrim(x->>'name'), '') is null then raise exception 'Activity %: give it a name', n; end if;
    if nullif(btrim(x->>'driver'), '') is null then raise exception 'Activity %: say its cost driver', n; end if;
    if coalesce((x->>'cost')::numeric, -1) < 0 then raise exception 'Activity %: the cost cannot be negative', n; end if;
    if coalesce((x->>'normal')::numeric, 0) <= 0 then raise exception 'Activity %: the normal quantity of the driver must be above zero', n; end if;
    v_codes := v_codes || v_code;
    insert into erp.abc_activities (company_id, year, month, code, name, name_en, driver, driver_en, cost, normal_qty, sort)
    values (v_company, v_year, v_month, v_code, btrim(x->>'name'), nullif(btrim(x->>'name_en'), ''), btrim(x->>'driver'),
            nullif(btrim(x->>'driver_en'), ''), round((x->>'cost')::numeric, 2), round((x->>'normal')::numeric, 2), n * 10)
    on conflict (company_id, year, month, code) do update set name = excluded.name, name_en = excluded.name_en,
      driver = excluded.driver, driver_en = excluded.driver_en, cost = excluded.cost, normal_qty = excluded.normal_qty,
      sort = excluded.sort, updated_at = now();
  end loop;
  delete from erp.abc_activities where company_id = v_company and year = v_year and month = v_month and code <> all (v_codes);
  return n;
end $$;

-- El consumo de un pedido en un mes: { company_id, year, month, order (código), lines: [{ activity (código), qty }] }.
-- Sustituye el consumo de ese pedido en ese mes.
create or replace function erp.save_abc_usage(p jsonb)
returns int
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int; v_month int := (p->>'month')::int;
  v_order uuid; v_act uuid; x jsonb; n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_month is null or v_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  select id into v_order from erp.work_orders where company_id = v_company and code = upper(btrim(coalesce(p->>'order', '')));
  if v_order is null then raise exception 'Unknown order: %', p->>'order'; end if;
  delete from erp.abc_driver_usage u using erp.abc_activities a
  where u.activity_id = a.id and u.order_id = v_order and a.company_id = v_company and a.year = v_year and a.month = v_month;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    n := n + 1;
    select id into v_act from erp.abc_activities where company_id = v_company and year = v_year and month = v_month
      and code = upper(btrim(coalesce(x->>'activity', '')));
    if v_act is null then raise exception 'Unknown activity in that month: %', x->>'activity'; end if;
    if coalesce((x->>'qty')::numeric, -1) < 0 then raise exception 'Line %: the quantity cannot be negative', n; end if;
    insert into erp.abc_driver_usage (company_id, activity_id, order_id, qty) values (v_company, v_act, v_order, round((x->>'qty')::numeric, 2))
    on conflict (activity_id, order_id) do update set qty = excluded.qty;
  end loop;
  return n;
end $$;

revoke all on function erp.save_abc_activities(jsonb), erp.save_abc_usage(jsonb) from public, anon;
grant execute on function erp.save_abc_activities(jsonb), erp.save_abc_usage(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 4) El mes con ABC (§2) y la comparación con el reparto tradicional (erp.order_month)
-- ---------------------------------------------------------------------
create or replace function erp.abc_month(p_company uuid, p_year int, p_month int)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  om jsonb; a record; u record; v_acts jsonb := '[]'; v_alloc jsonb := '{}'; v_orders jsonb := '[]'; o jsonb;
  v_actual numeric; v_base numeric; v_rate numeric; v_cum numeric; v_prev numeric; v_share numeric; v_assigned numeric; v_unused numeric;
  v_cost_total numeric := 0; v_assigned_total numeric := 0; v_unused_total numeric := 0; v_real numeric;
  v_abc numeric; v_trad numeric; v_cost_trad numeric; v_cost_abc numeric; v_sold boolean; v_codes text[];
  v_mh_total numeric; v_lesson jsonb; v_rec jsonb; g jsonb;
  t_sold numeric := 0; t_fin numeric := 0; t_wip numeric := 0; a_sold numeric := 0; a_fin numeric := 0; a_wip numeric := 0;
  v_months jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'ABC month not found (or no permission)'; end if;
  om := erp.order_month(p_company, p_year, p_month);
  v_real := coalesce((om#>>'{overhead,real}')::numeric, 0);

  -- Las actividades: coste por inductor, asignado a cada pedido (redondeo acumulado en orden de código) y no usada
  for a in select * from erp.abc_activities where company_id = p_company and year = p_year and month = p_month order by sort, code loop
    select coalesce(sum(qty), 0) into v_actual from erp.abc_driver_usage where activity_id = a.id;
    v_base := greatest(a.normal_qty, v_actual);
    v_rate := erp.abc_rate(a.cost, a.normal_qty, v_actual);
    v_cum := 0; v_prev := 0; v_assigned := 0;
    for u in select w.code, d.qty from erp.abc_driver_usage d join erp.work_orders w on w.id = d.order_id
             where d.activity_id = a.id order by w.code loop
      v_cum := v_cum + u.qty;
      v_share := round(a.cost * v_cum / v_base, 2) - v_prev;
      v_prev := v_prev + v_share;
      v_assigned := v_assigned + v_share;
      v_alloc := jsonb_set(v_alloc, array[u.code], coalesce(v_alloc->u.code, '{}') || jsonb_build_object(a.code, jsonb_build_object('qty', u.qty, 'amount', v_share)));
    end loop;
    v_unused := a.cost - v_assigned;
    v_cost_total := v_cost_total + a.cost; v_assigned_total := v_assigned_total + v_assigned; v_unused_total := v_unused_total + v_unused;
    v_acts := v_acts || jsonb_build_object('code', a.code, 'name', a.name, 'name_en', a.name_en, 'driver', a.driver, 'driver_en', a.driver_en,
      'cost', a.cost, 'normal', a.normal_qty, 'actual', v_actual, 'idle_qty', greatest(a.normal_qty - v_actual, 0),
      'over_normal', v_actual > a.normal_qty, 'rate', v_rate, 'assigned', v_assigned, 'unused', v_unused);
  end loop;

  -- Los pedidos: los del mes de pedidos (tradicional) y los que tienen consumo de inductores
  v_codes := array(select distinct c from (
      select o2->>'code' as c from jsonb_array_elements(coalesce(om->'orders', '[]')) o2
      union select k from jsonb_object_keys(v_alloc) k) z order by c);
  v_mh_total := (select coalesce(sum((o2->>'machine_hours')::numeric), 0) from jsonb_array_elements(coalesce(om->'orders', '[]')) o2);
  for u in select unnest(v_codes) as code loop
    select o2 into o from jsonb_array_elements(coalesce(om->'orders', '[]')) o2 where o2->>'code' = u.code;
    v_abc := coalesce((select sum((e.value->>'amount')::numeric) from jsonb_each(coalesce(v_alloc->u.code, '{}')) e), 0);
    v_trad := coalesce((o->>'applied')::numeric, 0) + coalesce((o->>'adjustment')::numeric, 0);
    v_cost_trad := coalesce((o->>'cost')::numeric, 0);
    v_cost_abc := v_cost_trad - v_trad + v_abc;
    v_sold := coalesce(o->>'state', 'wip') in ('finished', 'delivered');
    if coalesce(o->>'state', 'wip') = 'delivered' then t_sold := t_sold + v_cost_trad; a_sold := a_sold + v_cost_abc;
    elsif o->>'state' = 'finished' then t_fin := t_fin + v_cost_trad; a_fin := a_fin + v_cost_abc;
    else t_wip := t_wip + v_cost_trad; a_wip := a_wip + v_cost_abc; end if;
    v_orders := v_orders || jsonb_build_object(
      'order_id', coalesce(o->>'order_id', (select id::text from erp.work_orders where company_id = p_company and code = u.code)),
      'code', u.code,
      'description', coalesce(o->>'description', (select description from erp.work_orders where company_id = p_company and code = u.code)),
      'description_en', coalesce(o->>'description_en', (select description_en from erp.work_orders where company_id = p_company and code = u.code)),
      'state', coalesce(o->>'state', 'wip'), 'price', (o->>'price')::numeric,
      'material', coalesce((o->>'material')::numeric, 0), 'labour', coalesce((o->>'labour')::numeric, 0),
      'previous', coalesce((o->>'previous')::numeric, 0), 'machine_hours', coalesce((o->>'machine_hours')::numeric, 0),
      'activities', coalesce(v_alloc->u.code, '{}'),
      'overhead_traditional', v_trad, 'overhead_abc', v_abc, 'difference', v_abc - v_trad,
      'verdict', case when v_abc > v_trad then 'under' when v_abc < v_trad then 'over' else 'equal' end,
      'cost_traditional', v_cost_trad, 'cost_abc', v_cost_abc,
      'margin_traditional', case when v_sold and o->>'price' is not null then (o->>'price')::numeric - v_cost_trad end,
      'margin_abc', case when v_sold and o->>'price' is not null then (o->>'price')::numeric - v_cost_abc end,
      'margin_traditional_pct', case when v_sold and (o->>'price')::numeric > 0 then round(((o->>'price')::numeric - v_cost_trad) * 100 / (o->>'price')::numeric, 1) end,
      'margin_abc_pct', case when v_sold and (o->>'price')::numeric > 0 then round(((o->>'price')::numeric - v_cost_abc) * 100 / (o->>'price')::numeric, 1) end);
  end loop;

  -- La lección: el pedido vendido más subcosteado y la actividad que más consume por encima de sus horas de máquina
  select x into o from jsonb_array_elements(v_orders) x
  where x->>'margin_abc' is not null and (x->>'difference')::numeric > 0 order by (x->>'difference')::numeric desc, x->>'code' limit 1;
  if o is not null then
    select jsonb_build_object('code', o->>'code', 'description', o->>'description', 'description_en', o->>'description_en',
             'margin_traditional_pct', o->'margin_traditional_pct', 'margin_abc_pct', o->'margin_abc_pct',
             'margin_traditional', o->'margin_traditional', 'margin_abc', o->'margin_abc', 'difference', o->'difference',
             'activity', ac->>'code', 'activity_name', ac->>'name', 'activity_name_en', ac->>'name_en', 'driver', ac->>'driver',
             'driver_en', ac->>'driver_en', 'qty', (o#>>array['activities', ac->>'code', 'qty'])::numeric)
    into v_lesson
    from jsonb_array_elements(v_acts) ac
    order by coalesce((o#>>array['activities', ac->>'code', 'amount'])::numeric, 0)
             - case when v_mh_total > 0 then (ac->>'assigned')::numeric * (o->>'machine_hours')::numeric / v_mh_total else 0 end desc, ac->>'code'
    limit 1;
  end if;

  -- La conciliación de los dos métodos (§2.7): lo mismo repartido de otra forma
  g := om->'management';
  v_rec := jsonb_build_object(
    'traditional', jsonb_build_object('sold', t_sold, 'finished', t_fin, 'wip', t_wip, 'idle', coalesce((om#>>'{overhead,idle}')::numeric, 0),
      'remainder', coalesce((om#>>'{overhead,remainder_to_cos}')::numeric, 0),
      'total', t_sold + t_fin + t_wip + coalesce((om#>>'{overhead,idle}')::numeric, 0) + coalesce((om#>>'{overhead,remainder_to_cos}')::numeric, 0)),
    'abc', jsonb_build_object('sold', a_sold, 'finished', a_fin, 'wip', a_wip, 'unused', v_unused_total,
      'difference', v_cost_total - v_real,   -- si las actividades no suman los indirectos reales
      'total', a_sold + a_fin + a_wip + v_unused_total));
  v_rec := v_rec || jsonb_build_object('equal', (v_rec#>>'{traditional,total}')::numeric = (v_rec#>>'{abc,total}')::numeric - (v_cost_total - v_real));

  v_months := coalesce((select jsonb_agg(jsonb_build_object('year', year, 'month', month) order by year, month)
                        from (select distinct year, month from erp.abc_activities where company_id = p_company) z), '[]');

  return jsonb_build_object('year', p_year, 'month', p_month, 'months', v_months,
    'order_month_status', om->>'status',
    'activities', v_acts, 'orders', v_orders,
    'totals', jsonb_build_object('cost', v_cost_total, 'assigned', v_assigned_total, 'unused', v_unused_total,
      'balanced', v_assigned_total + v_unused_total = v_cost_total,
      'real_overhead', v_real, 'matches_real', v_cost_total = v_real, 'difference', v_cost_total - v_real,
      'overhead_traditional', (select coalesce(sum((x->>'overhead_traditional')::numeric), 0) from jsonb_array_elements(v_orders) x),
      'idle_traditional', coalesce((om#>>'{overhead,idle}')::numeric, 0),
      'remainder_traditional', coalesce((om#>>'{overhead,remainder_to_cos}')::numeric, 0)),
    'warning', case when not exists (select 1 from erp.abc_activities where company_id = p_company and year = p_year and month = p_month) then 'no_activities'
                    when v_cost_total <> v_real then 'not_real_overhead' end,
    'reconciliation', v_rec,
    'lesson', v_lesson,
    -- solo analítico: la contabilidad sigue con la tasa por hora de máquina (sin asientos)
    'accounting', jsonb_build_object('result', om#>'{accounting,result}', 'management_result', g->'result',
      'wip_booked', om->'wip', 'wip_abc', a_wip, 'abc_result', coalesce((g->>'result')::numeric, 0) + (t_sold - a_sold) + coalesce((g->>'remainder')::numeric, 0)
        + coalesce((g->>'idle')::numeric, 0) - v_unused_total));
end $$;
revoke all on function erp.abc_month(uuid, int, int) from public, anon;
grant execute on function erp.abc_month(uuid, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 5) El caso «Imprenta Tabaiba Azul»: actividades e inductores de mayo (§3 del diseño)
-- ---------------------------------------------------------------------
--   Planchas 2.000 / 20 preparaciones = 100 · Imprimir 4.000 / 400 h = 10 · Acabado 1.200 / 120 h = 10 ·
--   Gestión 750 / 5 pedidos = 150. Total 7.950 = indirectos reales de mayo (v0.82).
--   Consumos: P-101 4 / 140 / 50 / 1 · P-102 6 / 60 / 10 / 1 · P-103 6 / 160 / 40 / 1.
-- Interna: la llaman el cargador del caso y esta migración (para las empresas del caso que ya existen).
create or replace function erp.abc_case_tabaiba(e uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a record; o record;
begin
  if exists (select 1 from erp.abc_activities where company_id = e and year = 2026 and month = 5) then return; end if;
  insert into erp.abc_activities (company_id, year, month, code, name, name_en, driver, driver_en, cost, normal_qty, sort) values
    (e, 2026, 5, 'PLANCHAS', 'Preparar planchas', 'Plate preparation', 'n.º de preparaciones', 'number of set-ups', 2000, 20, 10),
    (e, 2026, 5, 'IMPRIMIR', 'Imprimir', 'Printing', 'horas de máquina', 'machine hours', 4000, 400, 20),
    (e, 2026, 5, 'ACABADO', 'Acabado', 'Finishing', 'horas de acabado', 'finishing hours', 1200, 120, 30),
    (e, 2026, 5, 'GESTION', 'Gestionar el pedido', 'Order handling', 'n.º de pedidos', 'number of orders', 750, 5, 40);
  for o in select w.id, w.code, x.p, x.m, x.f, x.g from erp.work_orders w
           join (values ('P-101', 4, 140, 50, 1), ('P-102', 6, 60, 10, 1), ('P-103', 6, 160, 40, 1)) as x(code, p, m, f, g) on x.code = w.code
           where w.company_id = e loop
    for a in select id, code from erp.abc_activities where company_id = e and year = 2026 and month = 5 loop
      insert into erp.abc_driver_usage (company_id, activity_id, order_id, qty)
      values (e, a.id, o.id, case a.code when 'PLANCHAS' then o.p when 'IMPRIMIR' then o.m when 'ACABADO' then o.f else o.g end)
      on conflict (activity_id, order_id) do nothing;
    end loop;
  end loop;
end $$;
revoke all on function erp.abc_case_tabaiba(uuid) from public, anon, authenticated;

-- 0122 · el cargador del caso añade las actividades ABC de mayo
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
  -- 11. v0.83.0 · Costes ABC: las actividades y los consumos de mayo (solo análisis, sin asientos)
  perform erp.abc_case_tabaiba(e);
end $$;
revoke all on function erp.order_case_tabaiba(uuid, text) from public, anon;
grant execute on function erp.order_case_tabaiba(uuid, text) to authenticated;

-- Las empresas del caso que ya existen reciben las actividades y los consumos (se puede ejecutar dos veces)
do $$ declare c uuid; begin
  for c in select id from erp.companies where case_key = 'imprenta_tabaiba'
           and exists (select 1 from erp.work_orders w where w.company_id = companies.id and w.code = 'P-101') loop
    perform erp.abc_case_tabaiba(c);
  end loop;
end $$;

-- El caso: la descripción y un paso nuevo (sin asiento)
update erp.cases set
  description = 'Imprenta de Tenerife (IGIC), mayo de 2026. Cada encargo es distinto, así que el coste se calcula por pedido: el papel y la tinta salen del almacén con vales al pedido, la mano de obra va por horas y los gastos generales se aplican con una tasa fijada a principio de año (20 € por hora de máquina). Tres pedidos: catálogos y carteles se entregan y se venden; los folletos siguen en la máquina a 31 de mayo y van al balance como producción en curso (330). Al cerrar el mes, 610 € de subactividad van a gasto y 140 € aplicados de menos, al coste de ventas. Después, los mismos gastos se reparten por actividades (ABC): los carteles, que parecían dejar un 25 %, dejan un 19,8 %. En «hasta el cierre», el cierre del mes lo haces tú.',
  description_en = 'A print shop in Tenerife (IGIC), May 2026. Each job is different, so the cost is worked out per order: paper and ink leave the warehouse with vouchers to the order, labour goes by hours and overhead is applied with a rate set at the start of the year (€20 per machine hour). Three orders: catalogues and posters are delivered and sold; the leaflets are still on the press on 31 May and go to the balance sheet as work in progress (330). At month end, €610 of idle capacity goes to expense and €140 under-applied goes to cost of sales. Then the same overhead is split by activities (ABC): the posters, which seemed to leave 25 %, leave 19.8 %. In «until closing», you close the month.'
where key = 'imprenta_tabaiba';
insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('imprenta_tabaiba', 11, 'closing', 'Junio', 'June', 'El mismo gasto, repartido por actividades (ABC)', 'The same overhead, split by activities (ABC)',
 'Sin asiento (solo análisis)', 'Los 7.950 € de indirectos se reparten entre cuatro actividades (planchas, imprimir, acabado y gestión), cada una con su inductor. Los carteles cambiaron de diseño varias veces: 6 preparaciones de planchas que las horas de máquina no ven. Con ABC su margen baja del 25,0 % al 19,8 %. La contabilidad no cambia: sigue con la tasa por hora de máquina.',
 'The €7,950 of overhead is split among four activities (plates, printing, finishing and order handling), each with its cost driver. The posters changed design several times: 6 plate set-ups that machine hours do not see. With ABC their margin falls from 25.0 % to 19.8 %. The accounts do not change: they still use the machine-hour rate.', 'abc', null)
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

-- ---------------------------------------------------------------------
-- 6) Control sobre la v0.82 · AF-108: el paso 8 del cierre (inventario) con el almacén activo
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.closing_checklist(p_company uuid, p_year integer)
 RETURNS TABLE(step integer, code text, status text, detail jsonb, screen text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy    erp.fiscal_years;
  v_type  text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  v_n     int;
  v_m     int;
  v_txt   text;
begin
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found or not erp.can_read(p_company) then return; end if;

  -- 1) Liquidaciones de IVA / IGIC de los cuatro trimestres
  select count(*) into v_n from erp.tax_settlements s
  where s.company_id = p_company and s.year = p_year and s.status = 'posted' and s.tax_type = v_type;
  select count(*) into v_m from erp.invoices i where i.company_id = p_company and i.fiscal_year_id = v_fy.id;
  step := 1; code := 'settlements'; screen := 'settlement';
  status := case when v_n >= 4 then 'done' when v_m = 0 and v_n = 0 then 'na' else 'pending' end;
  detail := jsonb_build_object('settled', v_n, 'tax', v_type); return next;

  -- 2) Periodificaciones del año anterior revertidas
  select count(*) into v_n from erp.accruals a where a.company_id = p_company and a.status = 'active' and a.cutoff_date < v_fy.starting_date;
  step := 2; code := 'accruals_reversed'; screen := 'adjustments';
  status := case when v_n = 0 then 'done' else 'pending' end; detail := jsonb_build_object('pending', v_n); return next;

  -- 3) Amortización del inmovilizado hasta el 31/12
  select count(*), count(*) filter (where erp.asset_depr_at(a.id, v_fy.ending_date) > erp.asset_posted(a.id)) into v_m, v_n
  from erp.fixed_assets a where a.company_id = p_company and a.status = 'active' and a.start_date <= v_fy.ending_date;
  step := 3; code := 'depreciation'; screen := 'assets';
  status := case when v_m = 0 then 'na' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('assets', v_m, 'pending', v_n); return next;

  -- 4) Deterioro del inmovilizado: el valor recuperable lo estima la empresa
  step := 4; code := 'asset_impairment'; screen := 'assets';
  status := case when v_m = 0 then 'na' else 'review' end;
  detail := jsonb_build_object('impaired', (select count(distinct ev.asset_id) from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
                                            where ev.company_id = p_company and ev.kind = 'impairment' and a.status = 'active')); return next;

  -- 5) Periodificaciones del cierre (las de este año)
  select count(*) into v_n from erp.accruals a where a.company_id = p_company and a.status <> 'cancelled'
    and a.cutoff_date between v_fy.starting_date and v_fy.ending_date;
  step := 5; code := 'accruals'; screen := 'adjustments';
  status := case when v_n > 0 then 'done' else 'review' end; detail := jsonb_build_object('accruals', v_n); return next;

  -- 6) Deterioro de clientes: vencidas hace más de 6 meses sin deterioro, y deterioros de facturas ya cobradas
  select count(*) into v_n from erp.open_items(p_company, v_fy.ending_date) o
  where o.invoice_type = 'sale' and o.pending > 0 and o.due_date + interval '6 months' <= v_fy.ending_date
    and not exists (select 1 from erp.receivable_impairments i where i.invoice_id = o.invoice_id and i.status = 'active');
  select count(*) into v_m from erp.receivable_impairments i join erp.open_items(p_company, v_fy.ending_date) o on o.invoice_id = i.invoice_id
  where i.company_id = p_company and i.status = 'active' and i.method = 'individual' and o.pending <= 0;
  step := 6; code := 'bad_debts'; screen := 'adjustments';
  status := case when v_m > 0 then 'pending' when v_n > 0 then 'review' else 'done' end;
  detail := jsonb_build_object('overdue_6m', v_n, 'collected', v_m); return next;

  -- 7) Provisiones revisadas este año
  select count(*), count(*) filter (where not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                                                      and m.movement_date between v_fy.starting_date and v_fy.ending_date))
  into v_m, v_n from erp.provisions pv where pv.company_id = p_company and pv.status = 'active'
    and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date <= v_fy.ending_date);
  step := 7; code := 'provisions'; screen := 'adjustments';
  status := case when v_m = 0 then 'review' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('active', v_m, 'not_reviewed', v_n); return next;

  -- 8) Inventario del cierre (si hay existencias o compras de aprovisionamientos)
  select count(*) into v_n from erp.inventory_counts c where c.fiscal_year_id = v_fy.id and c.status = 'posted';
  -- v0.37.0 (0048): con cuentas de existencias, falta; sin ellas pero con compras de aprovisionamientos, revisar
  select count(*) into v_m from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^3[0-6]';
  -- v0.83.0 (0122) · AF-108: con el almacén activo, la 31 / 32 la deja el cierre mensual del almacén (post_inventory la
  -- rechaza, AF-105): no cuenta aquí. Sin otras existencias, el paso queda «revisar» (hay compras) o «no aplica».
  if exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= v_fy.ending_date) then
    select count(*) into v_m from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting'
      and g.account_no ~ '^3[0-6]' and g.account_no !~ '^3[12]';
  end if;
  step := 8; code := 'inventory'; screen := 'adjustments';
  status := case when v_n > 0 then 'done' when v_m > 0 then 'pending'
                 when exists (select 1 from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id
                              join erp.gl_accounts g on g.id = l.gl_account_id
                              where e.fiscal_year_id = v_fy.id and e.status = 'posted' and g.account_no ~ '^60[0-2]') then 'review'
                 else 'na' end;
  detail := jsonb_build_object('posted', v_n > 0, 'stock_active', exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= v_fy.ending_date)); return next;

  -- 9) v0.43.0 · Financiación: intereses devengados y reclasificación a corto de los préstamos vivos (y ninguna cuota
  --    vencida sin contabilizar)
  select count(*) into v_m from erp.loans l where l.company_id = p_company and l.status = 'active' and l.start_date <= v_fy.ending_date;
  step := 9; code := 'financing'; screen := 'financing';
  if v_m = 0 then
    status := 'na'; detail := jsonb_build_object('loans', 0);
  else
    declare pv jsonb := erp.loan_year_end_preview(p_company, v_fy.ending_date);
    begin
      status := case when (pv->>'overdue')::int > 0 or (pv->>'accrual_total')::numeric <> 0 or (pv->>'reclassification_total')::numeric <> 0
                     then 'pending' else 'done' end;
      detail := jsonb_build_object('loans', v_m, 'accrual', pv->'accrual_total', 'reclassification', pv->'reclassification_total', 'overdue', pv->'overdue');
    end;
  end if;
  return next;

  -- 10) v0.44.0 · Subvenciones: la imputación del año de las de capital (después de la amortización, paso 3)
  select count(*) into v_m from erp.grants g where g.company_id = p_company and g.kind = 'capital' and g.status = 'active' and g.grant_date <= v_fy.ending_date;
  step := 10; code := 'grants'; screen := 'grants';
  if v_m = 0 then
    status := 'na'; detail := jsonb_build_object('grants', 0);
  else
    declare gy jsonb := erp.grant_year_end_preview(p_company, v_fy.ending_date);
    begin
      status := case when (gy->>'imputation_total')::numeric > 0 or (gy->>'tax_total')::numeric > 0 or (gy->>'depreciation_pending')::int > 0 then 'pending' else 'done' end;
      detail := jsonb_build_object('grants', v_m, 'imputation', gy->'imputation_total', 'depreciation_pending', gy->'depreciation_pending');
    end;
  end if;
  return next;

  -- 11) Comprobaciones del auditor sin avisos ni errores
  select count(*), string_agg(c.code, ', ' order by c.sort) into v_n, v_txt
  from erp.run_audit_checks(p_company, p_year, v_fy.ending_date) c where c.status in ('warning', 'error');
  step := 11; code := 'audit_checks'; screen := 'checks';
  status := case when v_n = 0 then 'done' else 'pending' end; detail := jsonb_build_object('open', v_n, 'codes', v_txt); return next;

  -- 12) v0.41.0 · Impuesto sobre Sociedades (antes de la regularización)
  step := 12; code := 'corporate_tax'; screen := 'corporate_tax';
  status := case when exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then 'done'
                 when erp.pre_tax_result(p_company, v_fy.id) = 0 then 'na' else 'pending' end;
  detail := jsonb_build_object('pre_tax_result', erp.pre_tax_result(p_company, v_fy.id)); return next;

  -- 13) Cierre del ejercicio (regularización, cierre y apertura)
  step := 13; code := 'close'; screen := 'closing';
  status := case when v_fy.status = 'closed' then 'done' else 'pending' end;
  detail := jsonb_build_object('fiscal_year_status', v_fy.status); return next;
end $function$
;

