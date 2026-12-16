-- =====================================================================
-- 0120 · v0.81.0 · COSTES VII: almacén con inventario permanente (vales, precio medio y FIFO) (ADR 0092)
-- ---------------------------------------------------------------------
-- Diseño v0.81.0 (16-12-2026). La base de los costes por pedidos (0.82): sin vales de almacén no hay hoja de costes.
--   · Norma: NRV 10.ª del PGC (precio medio ponderado o FIFO; el LIFO no se admite); cuentas 31 y 32 (existencias),
--     601 y 602 (compras) y 611 y 612 (variación de existencias).
--   · Inventario permanente EXTRACONTABLE: el kárdex sabe el saldo cada día; la contabilidad sigue el método del PGC
--     (las compras a la 601 / 602) y recoge el saldo a fin de mes con un asiento 31 / 611 (o 32 / 612).
--   · Tablas: stock_settings (cuándo empieza el almacén), stock_methods (el método de cada año), materials,
--     stock_moves (el kárdex; order_id queda preparado y vacío para la 0.82), stock_lots (los lotes del FIFO) y
--     stock_months (el cierre de almacén de cada mes).
--   · El kárdex se valora siempre de nuevo desde el primer movimiento (erp.stock_valuate): así lo guardado y la
--     comparación de métodos salen de la misma cuenta. Sin movimientos con fecha anterior al último (el kárdex va en
--     orden) ni dentro de un mes de almacén cerrado.
--   · Funciones: save_stock_settings, save_material, stock_post_move (compra, vale y devolución), stock_count (recuento),
--     stock_month, stock_close_month, stock_reopen_month, stock_kardex, stock_compare_methods y stock_overview.
--   · La factura de compra con material (líneas con "material" y "quantity") crea su entrada en el kárdex.
--   · Costes: con el almacén activo, el material de cada centro sale de los vales (erp.cost_month_inputs) y el cuadre
--     con el grupo 6 suma la variación de existencias (611 / 612) a sus compras (601 / 602). Enero a abril no cambian:
--     el almacén del caso empieza en mayo.
--   · Caso «Salsas Laurisilva, S. L. (ficticia)»: el aceite de mayo a precio medio (§3 del diseño), con su cierre de
--     almacén en «completo» (en «hasta el cierre», el cierre lo hace quien estudia).
-- Pruebas: fase 104 (nueva). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.stock_settings (
  company_id  uuid primary key references erp.companies (id) on delete cascade,
  start_date  date not null,                       -- el primer día del almacén (desde ese mes, el material sale de los vales)
  updated_at  timestamptz not null default now()
);
comment on table erp.stock_settings is 'Permanent inventory of the company: the day the warehouse starts';

create table if not exists erp.stock_methods (
  company_id  uuid not null references erp.companies (id) on delete cascade,
  year        int  not null,
  method      text not null check (method in ('average', 'fifo')),   -- NRV 10.ª: precio medio ponderado o FIFO (el LIFO no)
  primary key (company_id, year)
);
comment on table erp.stock_methods is 'Valuation method of each year (weighted average or FIFO, NRV 10); a year without a row keeps the previous one';

create table if not exists erp.materials (
  id                uuid primary key default gen_random_uuid(),
  company_id        uuid not null references erp.companies (id) on delete cascade,
  code              text not null check (code ~ '^[0-9A-Z]{1,10}$'),
  name              text not null check (length(btrim(name)) between 1 and 80),
  name_en           text check (length(name_en) <= 80),
  unit              text not null check (unit in ('kg', 'l', 'unit')),
  stock_account     text not null check (stock_account ~ '^3[12][0-9]$'),     -- 310 materias primas · 320 otros aprovisionamientos
  purchase_account  text not null check (purchase_account ~ '^60[12]$'),      -- 601 · 602
  sort              int  not null default 0,
  unique (company_id, code),
  check (substr(stock_account, 2, 1) = substr(purchase_account, 3, 1))       -- 31 con 601; 32 con 602
);
comment on table erp.materials is 'Materials of the warehouse: unit, inventory account (31 or 32) and purchase account (601 or 602)';

create table if not exists erp.stock_moves (
  id            uuid primary key default gen_random_uuid(),
  company_id    uuid not null references erp.companies (id) on delete cascade,
  material_id   uuid not null references erp.materials (id) on delete cascade,
  seq           bigint generated always as identity,                 -- el orden dentro del mismo día
  move_date     date not null,
  kind          text not null check (kind in ('purchase', 'issue', 'return', 'count')),
  qty_input     numeric(14, 3) not null check (qty_input >= 0),      -- compra, vale y devolución: la cantidad; recuento: lo contado
  amount_input  numeric(14, 2) check (amount_input >= 0),            -- compra: el importe sin impuestos
  center_id     uuid references erp.cost_centers (id) on delete restrict,   -- vale y devolución: el centro de coste
  order_id      uuid,                                                 -- v0.82: el pedido (hoy siempre vacío)
  return_of     uuid references erp.stock_moves (id) on delete restrict,    -- devolución: el vale del que vuelve
  invoice_id    uuid references erp.invoices (id) on delete restrict,       -- compra: la factura recibida
  invoice_line  smallint,
  note          text check (length(note) <= 200),
  -- la valoración (la escribe erp.stock_revalue con el método del año)
  qty           numeric(14, 3),                                       -- con signo: + entra, − sale
  unit_cost     numeric(18, 6),
  amount        numeric(14, 2),                                       -- sin signo
  balance_qty   numeric(14, 3),
  balance_value numeric(14, 2),
  avg_cost      numeric(18, 6),                                       -- precio medio después del movimiento
  lots          jsonb,                                                -- FIFO: de qué lotes sale o a cuáles vuelve
  created_by    uuid default auth.uid(),
  created_at    timestamptz not null default now(),
  check ((kind = 'purchase') = (amount_input is not null)),
  check ((kind in ('issue', 'return')) = (center_id is not null)),
  check ((kind = 'return') = (return_of is not null))
);
comment on table erp.stock_moves is 'Kardex: purchases, issue vouchers to a cost centre, returns and stock counts, valued with the method of the year';
comment on column erp.stock_moves.order_id is 'v0.82 (job costing): the order the voucher goes to; empty until then';

create table if not exists erp.stock_lots (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  material_id  uuid not null references erp.materials (id) on delete cascade,
  move_id      uuid references erp.stock_moves (id) on delete cascade,   -- la entrada que abrió el lote (vacío: el saldo al pasar a FIFO)
  lot_date     date not null,
  unit_cost    numeric(18, 6) not null,
  qty_in       numeric(14, 3) not null,
  qty_left     numeric(14, 3) not null check (qty_left >= 0)
);
comment on table erp.stock_lots is 'FIFO lots of each material (each entry is a lot); refreshed with the kardex';

create table if not exists erp.stock_months (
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
comment on table erp.stock_months is 'Warehouse close of a month: the change in inventories entry (31 / 611, 32 / 612) and its balance check';

-- La factura de compra con material
alter table erp.invoice_lines add column if not exists material_id uuid references erp.materials (id) on delete restrict;
alter table erp.invoice_lines add column if not exists quantity numeric(14, 3) check (quantity > 0);

-- Índices de las claves foráneas (fase 23)
create index if not exists materials_company_idx on erp.materials (company_id);
create index if not exists stock_moves_company_idx on erp.stock_moves (company_id);
create index if not exists stock_moves_material_idx on erp.stock_moves (material_id, move_date, seq);
create index if not exists stock_moves_center_idx on erp.stock_moves (center_id);
create index if not exists stock_moves_return_idx on erp.stock_moves (return_of);
create index if not exists stock_moves_invoice_idx on erp.stock_moves (invoice_id);
create index if not exists stock_lots_company_idx on erp.stock_lots (company_id);
create index if not exists stock_lots_material_idx on erp.stock_lots (material_id);
create index if not exists stock_lots_move_idx on erp.stock_lots (move_id);
create index if not exists stock_months_entry_idx on erp.stock_months (entry_id);
create index if not exists stock_months_reverse_idx on erp.stock_months (reverse_entry_id);
create index if not exists invoice_lines_material_idx on erp.invoice_lines (material_id);

do $$ declare t text; begin
  foreach t in array array['stock_settings', 'stock_methods', 'materials', 'stock_moves', 'stock_lots', 'stock_months'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) Ajustes y materiales
-- ---------------------------------------------------------------------
-- El método de un año: el suyo o el del último año anterior que lo diga; por defecto, precio medio ponderado (interna)
create or replace function erp.stock_method(p_company uuid, p_year int)
returns text language sql stable security definer set search_path = erp, public as $$
  select coalesce((select m.method from erp.stock_methods m where m.company_id = p_company and m.year <= p_year
                   order by m.year desc limit 1), 'average');
$$;
revoke all on function erp.stock_method(uuid, int) from public, anon, authenticated;

-- ¿Tiene el almacén activo ese mes? (interna; la leen los costes)
create or replace function erp.stock_active(p_company uuid, p_year int, p_month int)
returns boolean language sql stable security definer set search_path = erp, public as $$
  select exists (select 1 from erp.stock_settings s where s.company_id = p_company
                 and make_date(p_year, p_month, 1) >= date_trunc('month', s.start_date)::date);
$$;
revoke all on function erp.stock_active(uuid, int, int) from public, anon, authenticated;

-- Activar el almacén y elegir el método del año. El método no cambia en un año con movimientos (NRV 10.ª: se aplica
-- de forma uniforme; cambiarlo a mitad de año rompería la comparación de los meses).
create or replace function erp.save_stock_settings(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_start date := nullif(p->>'start_date', '')::date;
  v_method text := nullif(p->>'method', '');
  v_year int := coalesce((p->>'year')::int, extract(year from v_start)::int);
  v_old erp.stock_settings;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_old from erp.stock_settings where company_id = v_company;
  if v_start is null then v_start := v_old.start_date; end if;
  if v_start is null then raise exception 'Choose the day the warehouse starts'; end if;
  if v_method is not null and v_method not in ('average', 'fifo') then
    raise exception 'Valuation method: weighted average or FIFO (LIFO is not allowed, NRV 10)';
  end if;
  if v_old.start_date is distinct from v_start and exists (select 1 from erp.stock_moves where company_id = v_company and move_date < v_start) then
    raise exception 'There are warehouse moves before %: the warehouse cannot start later', v_start;
  end if;
  if v_method is not null and v_year is not null and erp.stock_method(v_company, v_year) <> v_method
     and exists (select 1 from erp.stock_moves where company_id = v_company and extract(year from move_date) = v_year) then
    raise exception 'The valuation method cannot change in a year with warehouse moves (%): choose it for the next year', v_year;
  end if;
  insert into erp.stock_settings (company_id, start_date) values (v_company, v_start)
  on conflict (company_id) do update set start_date = excluded.start_date, updated_at = now();
  if v_method is not null and v_year is not null then
    insert into erp.stock_methods (company_id, year, method) values (v_company, v_year, v_method)
    on conflict (company_id, year) do update set method = excluded.method;
  end if;
  return jsonb_build_object('start_date', v_start, 'year', v_year, 'method', erp.stock_method(v_company, coalesce(v_year, extract(year from v_start)::int)));
end $$;

create or replace function erp.save_material(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_old erp.materials; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,10}$' then raise exception 'Material code: up to 10 letters or digits'; end if;
  select * into v_old from erp.materials where company_id = v_company and code = v_code;
  if found and (v_old.stock_account <> p->>'stock_account' or v_old.purchase_account <> p->>'purchase_account' or v_old.unit <> p->>'unit')
     and exists (select 1 from erp.stock_moves where material_id = v_old.id) then
    raise exception 'Material % already has moves: its unit and accounts cannot change', v_code;
  end if;
  insert into erp.materials (company_id, code, name, name_en, unit, stock_account, purchase_account, sort)
  values (v_company, v_code, btrim(p->>'name'), nullif(btrim(p->>'name_en'), ''), p->>'unit', p->>'stock_account',
          p->>'purchase_account', coalesce((p->>'sort')::int, 0))
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en, unit = excluded.unit,
    stock_account = excluded.stock_account, purchase_account = excluded.purchase_account, sort = excluded.sort
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- 3) La valoración: el kárdex desde el primer movimiento, con el método de cada año (o con uno forzado, para comparar)
-- ---------------------------------------------------------------------
--   Precio medio ponderado: se recalcula en cada entrada (compra o devolución) con las cantidades y los precios:
--     (cantidad anterior × precio medio anterior + importe que entra) / (cantidad anterior + cantidad que entra).
--     Las salidas van al precio medio del momento, redondeadas a céntimos; el saldo en € es el acumulado (si la salida
--     se lleva todo, se lleva el saldo exacto).
--   FIFO: cada entrada es un lote; las salidas toman primero del lote más antiguo, y pueden tomar de varios.
--   Devolución: al coste con el que salió (precio medio: el de esa salida; FIFO: vuelve a sus lotes, del último que
--     tomó hacia atrás).
--   Recuento: la cantidad contada sustituye a la teórica. Si falta, sale como una salida; si sobra, entra al precio
--     medio (FIFO: al coste del lote más reciente).
create or replace function erp.stock_valuate(p_material uuid, p_method text default null)
returns table (move_id uuid, move_date date, kind text, method text, qty numeric, unit_cost numeric, amount numeric,
               balance_qty numeric, balance_value numeric, avg_cost numeric, lots jsonb, state jsonb)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
#variable_conflict use_variable
declare
  r record; v_co uuid; v_method text; v_new text; v_year int;
  bq numeric := 0; bv numeric := 0; av numeric;
  l_id uuid[] := '{}'; l_date date[] := '{}'; l_cost numeric[] := '{}'; l_left numeric[] := '{}'; l_in numeric[] := '{}';
  taken jsonb := '{}'; tk jsonb; e jsonb; out_lots jsonb;
  q numeric; t numeric; a numeric; uc numeric; d numeric; i int; n int; rem numeric;
begin
  select m.company_id into v_co from erp.materials m where m.id = p_material;
  if v_co is null then return; end if;
  for r in select * from erp.stock_moves sm where sm.material_id = p_material order by sm.move_date, sm.seq loop
    -- El método del año (al cambiar de año con otro método, el saldo pasa entero de uno a otro)
    if v_year is distinct from extract(year from r.move_date)::int then
      v_year := extract(year from r.move_date)::int;
      v_new := coalesce(p_method, erp.stock_method(v_co, v_year));
      if v_method is not null and v_new <> v_method and bq > 0 then
        if v_new = 'fifo' then
          l_id := array[null::uuid]; l_date := array[make_date(v_year, 1, 1)]; l_cost := array[round(bv / bq, 6)];
          l_left := array[bq]; l_in := array[bq];
        else
          av := round(bv / bq, 6); l_id := '{}'; l_date := '{}'; l_cost := '{}'; l_left := '{}'; l_in := '{}';
        end if;
        taken := '{}';
      end if;
      v_method := v_new;
    end if;

    out_lots := null; a := 0; uc := null;
    if r.kind = 'purchase' then
      q := r.qty_input; a := r.amount_input; uc := round(a / q, 6);
      if v_method = 'average' then
        av := case when bq <= 0 or av is null then uc else round((bq * av + a) / (bq + q), 6) end;
      else
        l_id := l_id || r.id; l_date := l_date || r.move_date; l_cost := l_cost || uc; l_left := l_left || q; l_in := l_in || q;
      end if;
      bq := bq + q; bv := bv + a;

    elsif r.kind = 'issue' or (r.kind = 'count' and r.qty_input < bq) then
      q := case when r.kind = 'issue' then r.qty_input else bq - r.qty_input end;
      if q > bq then
        raise exception 'Not enough stock on %: there are % and the voucher asks for %', r.move_date, bq, q;
      end if;
      if v_method = 'average' then
        uc := av;
        a := case when q = bq then bv else round(q * av, 2) end;
        tk := jsonb_build_array(jsonb_build_object('qty', q, 'cost', av));
      else
        tk := '[]'; rem := q; n := coalesce(array_length(l_left, 1), 0);
        for i in 1 .. n loop
          exit when rem <= 0;
          if l_left[i] > 0 then
            t := least(rem, l_left[i]);
            l_left[i] := l_left[i] - t; rem := rem - t;
            a := a + round(t * l_cost[i], 2);
            tk := tk || jsonb_build_object('lot', i, 'date', l_date[i], 'qty', t, 'cost', l_cost[i]);
          end if;
        end loop;
        if q = bq then a := bv; end if;
        uc := case when q > 0 then round(a / q, 6) end;
        out_lots := tk;
      end if;
      if r.kind = 'issue' then taken := taken || jsonb_build_object(r.id::text, tk); end if;
      bq := bq - q; bv := bv - a; q := -q;

    elsif r.kind = 'return' then
      q := r.qty_input; tk := taken->(r.return_of::text);
      if tk is null then raise exception 'The return must refer to an issue voucher of this material in the same year'; end if;
      if q > (select coalesce(sum((x->>'qty')::numeric), 0) from jsonb_array_elements(tk) x) then
        raise exception 'More is returned than what that voucher took (or than what is left to return)';
      end if;
      if v_method = 'average' then
        uc := (tk->0->>'cost')::numeric;
        a := round(q * uc, 2);
        av := case when bq <= 0 or av is null then uc else round((bq * av + q * uc) / (bq + q), 6) end;
        tk := jsonb_build_array(jsonb_build_object('qty', (tk->0->>'qty')::numeric - q, 'cost', uc));
      else
        out_lots := '[]'; rem := q;
        for i in reverse jsonb_array_length(tk) - 1 .. 0 loop
          exit when rem <= 0;
          e := tk->i;
          t := least(rem, (e->>'qty')::numeric);
          if t > 0 then
            l_left[(e->>'lot')::int] := l_left[(e->>'lot')::int] + t;
            a := a + round(t * (e->>'cost')::numeric, 2);
            rem := rem - t;
            tk := jsonb_set(tk, array[i::text, 'qty'], to_jsonb((e->>'qty')::numeric - t));
            out_lots := out_lots || jsonb_build_object('lot', (e->>'lot')::int, 'date', e->>'date', 'qty', t, 'cost', (e->>'cost')::numeric);
          end if;
        end loop;
        uc := round(a / q, 6);
      end if;
      taken := taken || jsonb_build_object(r.return_of::text, tk);
      bq := bq + q; bv := bv + a;

    else   -- recuento que sobra o que cuadra
      d := r.qty_input - bq; q := d;
      if d > 0 then
        if v_method = 'average' then
          if av is null then raise exception 'There is no cost to value the surplus: register a purchase first'; end if;
          uc := av; a := round(d * av, 2);
        else
          n := coalesce(array_length(l_cost, 1), 0);
          if n = 0 then raise exception 'There is no cost to value the surplus: register a purchase first'; end if;
          uc := l_cost[n]; a := round(d * uc, 2);
          l_id := l_id || r.id; l_date := l_date || r.move_date; l_cost := l_cost || uc; l_left := l_left || d; l_in := l_in || d;
        end if;
        bq := bq + d; bv := bv + a;
      else
        uc := coalesce(av, case when coalesce(array_length(l_cost, 1), 0) > 0 then l_cost[array_length(l_cost, 1)] end);
      end if;
    end if;

    move_id := r.id; move_date := r.move_date; kind := r.kind; method := v_method;
    qty := q; unit_cost := uc; amount := a; balance_qty := bq; balance_value := bv;
    avg_cost := case when v_method = 'average' then av when bq > 0 then round(bv / bq, 6) end;
    lots := out_lots;
    state := case when v_method = 'fifo' then
      (select coalesce(jsonb_agg(jsonb_build_object('lot', k, 'move_id', l_id[k], 'date', l_date[k], 'cost', l_cost[k],
                                                    'qty_in', l_in[k], 'qty', l_left[k]) order by k), '[]')
       from generate_series(1, coalesce(array_length(l_left, 1), 0)) k) end;
    return next;
  end loop;
end $$;
revoke all on function erp.stock_valuate(uuid, text) from public, anon, authenticated;

-- Guarda la valoración en el kárdex y refresca los lotes del FIFO (interna)
create or replace function erp.stock_revalue(p_material uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_last record; v_co uuid;
begin
  select company_id into v_co from erp.materials where id = p_material;
  with v as (select * from erp.stock_valuate(p_material))
  update erp.stock_moves m set qty = v.qty, unit_cost = v.unit_cost, amount = v.amount, balance_qty = v.balance_qty,
    balance_value = v.balance_value, avg_cost = v.avg_cost, lots = v.lots
  from v where v.move_id = m.id;
  delete from erp.stock_lots where material_id = p_material;
  select v.* into v_last from erp.stock_valuate(p_material) v join erp.stock_moves m on m.id = v.move_id
  order by v.move_date desc, m.seq desc limit 1;
  if found and v_last.method = 'fifo' then
    insert into erp.stock_lots (company_id, material_id, move_id, lot_date, unit_cost, qty_in, qty_left)
    select v_co, p_material, nullif(l->>'move_id', '')::uuid, (l->>'date')::date, (l->>'cost')::numeric,
           (l->>'qty_in')::numeric, (l->>'qty')::numeric
    from jsonb_array_elements(v_last.state) l;
  end if;
end $$;
revoke all on function erp.stock_revalue(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) Movimientos: compra, vale, devolución y recuento
-- ---------------------------------------------------------------------
-- Las comprobaciones comunes de un movimiento nuevo (interna): permiso, almacén activo, ejercicio abierto, mes de
-- almacén abierto y el kárdex en orden de fecha
create or replace function erp.stock_check_move(p_company uuid, p_material uuid, p_date date)
returns void language plpgsql stable security definer set search_path = erp, public as $$
declare v_start date; v_last date; v_fy erp.fiscal_years;
begin
  select start_date into v_start from erp.stock_settings where company_id = p_company;
  if v_start is null then raise exception 'The warehouse is not active in this company'; end if;
  if p_date is null then raise exception 'Choose the date'; end if;
  if p_date < v_start then raise exception 'The warehouse starts on %: no moves before that day', v_start; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', p_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if exists (select 1 from erp.stock_months sm where sm.company_id = p_company and sm.status = 'closed'
             and (sm.year, sm.month) >= (extract(year from p_date)::int, extract(month from p_date)::int)) then
    raise exception 'The warehouse of %/% (or a later month) is closed: reopen it to add moves',
      lpad(extract(month from p_date)::text, 2, '0'), extract(year from p_date);
  end if;
  select max(move_date) into v_last from erp.stock_moves where material_id = p_material;
  if v_last > p_date then
    raise exception 'The kardex goes in date order: the last move of this material is on %', v_last;
  end if;
end $$;
revoke all on function erp.stock_check_move(uuid, uuid, date) from public, anon, authenticated;

-- Un movimiento en jsonb para las pantallas (interna)
create or replace function erp.stock_move_json(p_move uuid)
returns jsonb language sql stable security definer set search_path = erp, public as $$
  select jsonb_build_object('id', m.id, 'date', m.move_date, 'kind', m.kind, 'material', ma.code, 'qty_input', m.qty_input,
    'qty', m.qty, 'unit_cost', m.unit_cost, 'amount', m.amount, 'balance_qty', m.balance_qty, 'balance_value', m.balance_value,
    'avg_cost', m.avg_cost, 'center', c.code, 'return_of', m.return_of, 'invoice_id', m.invoice_id, 'note', m.note, 'lots', m.lots)
  from erp.stock_moves m join erp.materials ma on ma.id = m.material_id left join erp.cost_centers c on c.id = m.center_id
  where m.id = p_move;
$$;
revoke all on function erp.stock_move_json(uuid) from public, anon, authenticated;

-- Compra, vale o devolución.
--   { company_id, material (código) o material_id, kind: purchase | issue | return, date, qty,
--     amount o price (compra), center (vale), return_of (devolución: el id del vale), note }
create or replace function erp.stock_post_move(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_kind text := p->>'kind';
  v_date date := nullif(p->>'date', '')::date;
  v_qty numeric := round((p->>'qty')::numeric, 3);
  v_amount numeric;
  v_mat erp.materials; v_center erp.cost_centers; v_issue erp.stock_moves;
  v_bal numeric; v_left numeric; v_id uuid;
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
  select coalesce((select m.balance_qty from erp.stock_moves m where m.material_id = v_mat.id order by m.move_date desc, m.seq desc limit 1), 0)
  into v_bal;

  if v_kind = 'purchase' then
    v_amount := round(coalesce((p->>'amount')::numeric, v_qty * (p->>'price')::numeric), 2);
    if v_amount is null or v_amount <= 0 then raise exception 'The purchase needs its amount without taxes'; end if;
  elsif v_kind = 'issue' then
    select * into v_center from erp.cost_centers where company_id = v_company and code = upper(btrim(p->>'center'));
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
  end if;

  insert into erp.stock_moves (company_id, material_id, move_date, kind, qty_input, amount_input, center_id, return_of,
                               invoice_id, invoice_line, note)
  values (v_company, v_mat.id, v_date, v_kind, v_qty, v_amount, v_center.id, v_issue.id,
          nullif(p->>'invoice_id', '')::uuid, (p->>'invoice_line')::smallint, nullif(btrim(p->>'note'), ''))
  returning id into v_id;
  perform erp.stock_revalue(v_mat.id);
  return erp.stock_move_json(v_id);
end $$;

-- Recuento: la cantidad contada sustituye a la teórica. diferencia = (físico − teórico) × coste unitario
--   { company_id, material, date, counted, note }
create or replace function erp.stock_count(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(p->>'date', '')::date;
  v_counted numeric := round((p->>'counted')::numeric, 3);
  v_mat erp.materials; v_bal numeric; v_id uuid; r jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_mat from erp.materials where company_id = v_company
    and (id = nullif(p->>'material_id', '')::uuid or code = upper(btrim(p->>'material')));
  if not found then raise exception 'Unknown material: %', coalesce(p->>'material', p->>'material_id'); end if;
  if v_counted is null or v_counted < 0 then raise exception 'Enter the counted quantity (zero or more)'; end if;
  perform erp.stock_check_move(v_company, v_mat.id, v_date);
  select coalesce((select m.balance_qty from erp.stock_moves m where m.material_id = v_mat.id order by m.move_date desc, m.seq desc limit 1), 0)
  into v_bal;
  insert into erp.stock_moves (company_id, material_id, move_date, kind, qty_input, note)
  values (v_company, v_mat.id, v_date, 'count', v_counted, nullif(btrim(p->>'note'), ''))
  returning id into v_id;
  perform erp.stock_revalue(v_mat.id);
  r := erp.stock_move_json(v_id);
  return r || jsonb_build_object('theoretical', v_bal, 'counted', v_counted, 'difference', v_counted - v_bal,
    -- gasto del periodo si falta (positivo), ingreso si sobra (negativo)
    'expense', case when v_counted < v_bal then (r->>'amount')::numeric else -(r->>'amount')::numeric end);
end $$;

-- ---------------------------------------------------------------------
-- 5) Lo que se ve: kárdex, comparación de métodos y resumen
-- ---------------------------------------------------------------------
-- Los totales de un mes a partir de una valoración (interna): existencia inicial, compras, consumo de los vales
-- (vales − devoluciones), diferencias de inventario (gasto si falta) y existencia final
create or replace function erp.stock_period_totals(p_rows jsonb, p_from date, p_to date)
returns jsonb language sql immutable as $$
  with r as (select x, (x->>'date')::date as d, x->>'kind' as k, (x->>'amount')::numeric as a, (x->>'qty')::numeric as q
             from jsonb_array_elements(coalesce(p_rows, '[]')) x),
  op as (select x from r where d < p_from order by d desc, (x->>'n')::int desc limit 1),
  cl as (select x from r where d <= p_to order by d desc, (x->>'n')::int desc limit 1)
  select jsonb_build_object(
    'opening_qty', coalesce((select (x->>'balance_qty')::numeric from op), 0),
    'opening_value', coalesce((select (x->>'balance_value')::numeric from op), 0),
    'purchases', coalesce((select sum(a) from r where d between p_from and p_to and k = 'purchase'), 0),
    'purchases_qty', coalesce((select sum(q) from r where d between p_from and p_to and k = 'purchase'), 0),
    'issues', coalesce((select sum(a) from r where d between p_from and p_to and k = 'issue'), 0),
    'returns', coalesce((select sum(a) from r where d between p_from and p_to and k = 'return'), 0),
    'consumption', coalesce((select sum(case k when 'issue' then a else -a end) from r where d between p_from and p_to and k in ('issue', 'return')), 0),
    'consumption_qty', coalesce((select sum(-q) from r where d between p_from and p_to and k in ('issue', 'return')), 0),
    'differences', coalesce((select sum(case when q < 0 then a else -a end) from r where d between p_from and p_to and k = 'count'), 0),
    'differences_qty', coalesce((select sum(q) from r where d between p_from and p_to and k = 'count'), 0),
    'closing_qty', coalesce((select (x->>'balance_qty')::numeric from cl), 0),
    'closing_value', coalesce((select (x->>'balance_value')::numeric from cl), 0));
$$;
revoke all on function erp.stock_period_totals(jsonb, date, date) from public, anon, authenticated;

-- La valoración como lista jsonb, con el centro y el vale de cada devolución (interna)
create or replace function erp.stock_rows(p_material uuid, p_method text default null)
returns jsonb language sql stable security definer set search_path = erp, public set jit = off as $$
  select coalesce(jsonb_agg(jsonb_build_object('n', v.n, 'id', v.move_id, 'date', v.move_date, 'kind', v.kind, 'method', v.method,
           'qty_input', m.qty_input, 'qty', v.qty, 'unit_cost', v.unit_cost, 'amount', v.amount,
           'balance_qty', v.balance_qty, 'balance_value', v.balance_value, 'avg_cost', v.avg_cost,
           'lots', v.lots, 'state', v.state, 'center', c.code, 'center_name', c.name, 'center_name_en', c.name_en,
           'return_of', m.return_of, 'return_of_date', ri.move_date, 'order_id', m.order_id, 'note', m.note,
           'invoice_id', m.invoice_id, 'invoice_no', i.invoice_no, 'invoice_ext', i.external_document_no,
           'returnable', case when m.kind = 'issue' then m.qty_input - coalesce((select sum(x.qty_input) from erp.stock_moves x where x.return_of = m.id), 0) end)
           order by v.n), '[]')
  from (select row_number() over () as n, s.* from erp.stock_valuate(p_material, p_method) s) v
  join erp.stock_moves m on m.id = v.move_id
  left join erp.cost_centers c on c.id = m.center_id
  left join erp.stock_moves ri on ri.id = m.return_of
  left join erp.invoices i on i.id = m.invoice_id;
$$;
revoke all on function erp.stock_rows(uuid, text) from public, anon, authenticated;

-- El kárdex de un material en un mes (la tabla del §3.1), con la existencia inicial y la final
create or replace function erp.stock_kardex(p_company uuid, p_material text, p_year int, p_month int)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_mat erp.materials; v_from date; v_to date; v_rows jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Material not found (or no permission)'; end if;
  select * into v_mat from erp.materials where company_id = p_company and code = upper(btrim(p_material));
  if not found then raise exception 'Material not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  v_rows := erp.stock_rows(v_mat.id);
  return jsonb_build_object(
    'material', jsonb_build_object('code', v_mat.code, 'name', v_mat.name, 'name_en', v_mat.name_en, 'unit', v_mat.unit,
                  'stock_account', v_mat.stock_account, 'purchase_account', v_mat.purchase_account),
    'year', p_year, 'month', p_month, 'from', v_from, 'to', v_to,
    'method', erp.stock_method(p_company, p_year),
    'closed', exists (select 1 from erp.stock_months s where s.company_id = p_company and s.year = p_year and s.month = p_month and s.status = 'closed'),
    'moves', coalesce((select jsonb_agg(x order by (x->>'n')::int) from jsonb_array_elements(v_rows) x
                       where (x->>'date')::date between v_from and v_to), '[]'),
    'totals', erp.stock_period_totals(v_rows, v_from, v_to),
    'lots', (select x->'state' from jsonb_array_elements(v_rows) x where (x->>'date')::date <= v_to
             order by (x->>'n')::int desc limit 1));
end $$;

-- Precio medio o FIFO: el mismo mes con los dos métodos, sin guardar nada (la tabla del §3.3)
create or replace function erp.stock_compare_methods(p_company uuid, p_material text, p_year int, p_month int)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_mat erp.materials; v_from date; v_to date; ra jsonb; rf jsonb; ta jsonb; tf jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Material not found (or no permission)'; end if;
  select * into v_mat from erp.materials where company_id = p_company and code = upper(btrim(p_material));
  if not found then raise exception 'Material not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  ra := erp.stock_rows(v_mat.id, 'average');
  rf := erp.stock_rows(v_mat.id, 'fifo');
  ta := erp.stock_period_totals(ra, v_from, v_to);
  tf := erp.stock_period_totals(rf, v_from, v_to);
  return jsonb_build_object(
    'material', jsonb_build_object('code', v_mat.code, 'name', v_mat.name, 'name_en', v_mat.name_en, 'unit', v_mat.unit),
    'year', p_year, 'month', p_month, 'method', erp.stock_method(p_company, p_year),
    'average', ta || jsonb_build_object('total', (ta->>'consumption')::numeric + (ta->>'differences')::numeric + (ta->>'closing_value')::numeric),
    'fifo', tf || jsonb_build_object('total', (tf->>'consumption')::numeric + (tf->>'differences')::numeric + (tf->>'closing_value')::numeric),
    'difference', jsonb_build_object(
      'consumption', (ta->>'consumption')::numeric - (tf->>'consumption')::numeric,
      'differences', (ta->>'differences')::numeric - (tf->>'differences')::numeric,
      'closing_value', (ta->>'closing_value')::numeric - (tf->>'closing_value')::numeric,
      'total', (ta->>'consumption')::numeric + (ta->>'differences')::numeric + (ta->>'closing_value')::numeric
             - (tf->>'consumption')::numeric - (tf->>'differences')::numeric - (tf->>'closing_value')::numeric),
    'moves_average', coalesce((select jsonb_agg(x order by (x->>'n')::int) from jsonb_array_elements(ra) x where (x->>'date')::date between v_from and v_to), '[]'),
    'moves_fifo', coalesce((select jsonb_agg(x order by (x->>'n')::int) from jsonb_array_elements(rf) x where (x->>'date')::date between v_from and v_to), '[]'));
end $$;

-- ---------------------------------------------------------------------
-- 6) El cierre de almacén del mes: el saldo final del kárdex contra la variación de existencias
-- ---------------------------------------------------------------------
--   31 D / 611 H por el aumento (o al revés por la disminución); 32 con 612.
--   Cuadre obligatorio: compras (601 / 602 de la contabilidad del mes) − variación = consumo de los vales + diferencias.
create or replace function erp.stock_month(p_company uuid, p_year int, p_month int)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_from date; v_to date; v_rows jsonb; v_accounts jsonb; v_mats jsonb; v_centers jsonb; v_fin numeric; v_fin_rows jsonb;
  v_pur numeric; v_cons numeric; v_diff numeric; v_var numeric; v_sm erp.stock_months; v_start date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  select start_date into v_start from erp.stock_settings where company_id = p_company;
  if v_start is null then raise exception 'Warehouse not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  select * into v_sm from erp.stock_months where company_id = p_company and year = p_year and month = p_month;

  -- por material: la valoración guardada (la del método de cada año)
  with mats as (select m.*, erp.stock_period_totals(erp.stock_rows(m.id), v_from, v_to) as t
                from erp.materials m where m.company_id = p_company)
  select jsonb_agg(jsonb_build_object('code', code, 'name', name, 'name_en', name_en, 'unit', unit, 'stock_account', stock_account,
                     'purchase_account', purchase_account) || t order by sort, code)
  into v_mats from mats;

  -- por cuenta de existencias: inicial, final y la variación (el asiento)
  select jsonb_agg(jsonb_build_object('stock_account', a.acc, 'variation_account', '61' || substr(a.acc, 2, 1),
           'opening', a.op, 'closing', a.cl, 'variation', a.cl - a.op) order by a.acc),
         coalesce(sum(a.cl - a.op), 0), coalesce(sum(a.pur), 0), coalesce(sum(a.cons), 0), coalesce(sum(a.dif), 0)
  into v_accounts, v_var, v_pur, v_cons, v_diff
  from (select x->>'stock_account' as acc, sum((x->>'opening_value')::numeric) as op, sum((x->>'closing_value')::numeric) as cl,
               sum((x->>'purchases')::numeric) as pur, sum((x->>'consumption')::numeric) as cons, sum((x->>'differences')::numeric) as dif
        from jsonb_array_elements(coalesce(v_mats, '[]')) x group by 1) a;

  -- las compras de la contabilidad del mes en las cuentas de compras de los materiales
  select jsonb_agg(jsonb_build_object('account', f.account_no, 'amount', f.amount) order by f.account_no), coalesce(sum(f.amount), 0)
  into v_fin_rows, v_fin
  from (select g.account_no, sum(l.debit - l.credit) as amount
        from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
          and e.posting_date between v_from and v_to
          and exists (select 1 from erp.materials m where m.company_id = p_company and g.account_no like m.purchase_account || '%')
        group by g.account_no) f;

  -- el consumo de los vales por centro (lo que leen los costes)
  select jsonb_agg(jsonb_build_object('center', c.code, 'name', c.name, 'name_en', c.name_en, 'account', x.acc, 'amount', x.amount) order by c.sort, c.code, x.acc)
  into v_centers
  from (select m.center_id, ma.purchase_account as acc, sum(case m.kind when 'issue' then m.amount else -m.amount end) as amount
        from erp.stock_moves m join erp.materials ma on ma.id = m.material_id
        where m.company_id = p_company and m.kind in ('issue', 'return') and m.move_date between v_from and v_to
        group by 1, 2) x join erp.cost_centers c on c.id = x.center_id;

  return jsonb_build_object('year', p_year, 'month', p_month, 'from', v_from, 'to', v_to, 'start_date', v_start,
    'active', v_from >= date_trunc('month', v_start)::date,
    'method', erp.stock_method(p_company, p_year),
    'status', case when v_sm.status = 'closed' then 'closed' else 'open' end,
    'entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date) from erp.journal_entries e where e.id = v_sm.entry_id),
    'materials', coalesce(v_mats, '[]'), 'accounts', coalesce(v_accounts, '[]'), 'centers', coalesce(v_centers, '[]'),
    'purchases_financial', v_fin, 'purchases_financial_rows', coalesce(v_fin_rows, '[]'), 'purchases_kardex', v_pur,
    'variation', v_var, 'consumption', v_cons, 'differences', v_diff,
    'check', jsonb_build_object('left', v_fin - v_var, 'right', v_cons + v_diff, 'difference', v_fin - v_var - v_cons - v_diff,
                                'balanced', v_fin - v_var = v_cons + v_diff),
    'previous_closed', not exists (
      select 1 from generate_series(date_trunc('month', v_start)::date, v_from - interval '1 month', interval '1 month') g
      where not exists (select 1 from erp.stock_months s where s.company_id = p_company and s.status = 'closed'
                        and s.year = extract(year from g)::int and s.month = extract(month from g)::int)));
end $$;

create or replace function erp.stock_close_month(p_company uuid, p_year int, p_month int)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  s jsonb; a jsonb; v_date date; v_fy erp.fiscal_years; v_entry uuid; v_no int; v_n int := 0; v_id uuid;
  v_stock uuid; v_var_acc uuid; v_digits int; v_amt numeric; v_case text;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  perform pg_advisory_xact_lock(hashtext('stock_close:' || p_company::text));
  s := erp.stock_month(p_company, p_year, p_month);
  if not (s->>'active')::boolean then raise exception 'The warehouse starts on %: nothing to close in %/%', s->>'start_date', lpad(p_month::text, 2, '0'), p_year; end if;
  if s->>'status' = 'closed' then raise exception 'The warehouse of this month is already closed'; end if;
  if not (s->>'previous_closed')::boolean then raise exception 'An earlier warehouse month is still open: close it first'; end if;
  v_date := (s->>'to')::date;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if not (s#>>'{check,balanced}')::boolean then
    raise exception 'The warehouse does not balance: purchases % − change in inventories % = % but vouchers and stock differences add up to % (difference %). Every purchase of a material must enter through its invoice.',
      s->>'purchases_financial', s->>'variation', s#>>'{check,left}', s#>>'{check,right}', s#>>'{check,difference}';
  end if;

  if exists (select 1 from jsonb_array_elements(s->'accounts') x where (x->>'variation')::numeric <> 0) then
    select posting_account_digits into v_digits from erp.companies where id = p_company;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
    values (p_company, v_fy.id, v_date, 'Cierre de almacén · existencias finales del kárdex · ' || lpad(p_month::text, 2, '0') || '/' || p_year)
    returning id into v_entry;
    for a in select * from jsonb_array_elements(s->'accounts') loop
      v_amt := (a->>'variation')::numeric;
      continue when v_amt = 0;
      select id into v_stock from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like (a->>'stock_account') || '%' order by account_no limit 1;
      if v_stock is null then
        v_stock := erp.create_posting_account(p_company, rpad(a->>'stock_account', v_digits - 1, '0') || '1',
                     case substr(a->>'stock_account', 2, 1) when '1' then 'Materias primas' else 'Otros aprovisionamientos' end);
      end if;
      select id into v_var_acc from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like (a->>'variation_account') || '%' order by account_no limit 1;
      if v_var_acc is null then
        v_var_acc := erp.create_posting_account(p_company, rpad(a->>'variation_account', v_digits - 1, '0') || '1',
                       case substr(a->>'stock_account', 2, 1) when '1' then 'Variación de existencias de materias primas' else 'Variación de existencias de otros aprovisionamientos' end);
      end if;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, case when v_amt > 0 then v_stock else v_var_acc end, abs(v_amt), 0, 'Existencias finales del kárdex'),
        (v_entry, p_company, v_n + 2, case when v_amt > 0 then v_var_acc else v_stock end, 0, abs(v_amt), 'Existencias finales del kárdex');
      v_n := v_n + 2;
    end loop;
  end if;

  insert into erp.stock_months (company_id, year, month, status, entry_id, reverse_entry_id, summary, closed_at)
  values (p_company, p_year, p_month, 'closed', v_entry, null, s, now())
  on conflict (company_id, year, month) do update set status = 'closed', entry_id = excluded.entry_id, reverse_entry_id = null,
    summary = excluded.summary, closed_at = now()
  returning id into v_id;
  if v_entry is not null then v_no := erp.post_entry(v_entry); end if;

  -- Si la empresa es la de un caso, el asiento cuenta como el paso «cierre de almacén» de su lista
  select case_key into v_case from erp.companies where id = p_company;
  if v_entry is not null and v_case is not null then
    insert into erp.case_entries (company_id, n, entry_id)
    select p_company, st.n, v_entry from erp.case_steps st where st.case_key = v_case and st.screen = 'stock'
    order by st.n desc limit 1
    on conflict do nothing;
  end if;
  return jsonb_build_object('entry_no', v_no, 'variation', s->'variation', 'check', s->'check');
end $$;

create or replace function erp.stock_reopen_month(p_company uuid, p_year int, p_month int)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_sm erp.stock_months; v_no int; v_date date;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  select * into v_sm from erp.stock_months where company_id = p_company and year = p_year and month = p_month for update;
  if not found or v_sm.status <> 'closed' then raise exception 'The warehouse of this month is not closed'; end if;
  if exists (select 1 from erp.stock_months x where x.company_id = p_company and x.status = 'closed' and (x.year, x.month) > (p_year, p_month)) then
    raise exception 'A later warehouse month is closed: reopen it first';
  end if;
  if v_sm.entry_id is not null then
    select posting_date into v_date from erp.journal_entries where id = v_sm.entry_id;
    v_no := erp.adjust_reverse(v_sm.entry_id, v_date, 'Cierre de almacén reabierto');
    delete from erp.case_entries where entry_id = v_sm.entry_id;
  end if;
  update erp.stock_months set status = 'reopened',
    reverse_entry_id = (select reversed_by from erp.journal_entries where id = v_sm.entry_id), closed_at = null
  where id = v_sm.id;
  return jsonb_build_object('entry_no', v_no);
end $$;

-- El almacén de la empresa: ajustes, materiales con su saldo y los centros a los que puede ir un vale
create or replace function erp.stock_overview(p_company uuid)
returns jsonb
language sql stable security definer set search_path = erp, public set jit = off as $$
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
    'last_move', (select max(m.move_date) from erp.stock_moves m where m.company_id = p_company)) end;
$$;

revoke all on function erp.save_stock_settings(jsonb), erp.save_material(jsonb), erp.stock_post_move(jsonb), erp.stock_count(jsonb),
  erp.stock_kardex(uuid, text, int, int), erp.stock_compare_methods(uuid, text, int, int), erp.stock_month(uuid, int, int),
  erp.stock_close_month(uuid, int, int), erp.stock_reopen_month(uuid, int, int), erp.stock_overview(uuid) from public, anon;
grant execute on function erp.save_stock_settings(jsonb), erp.save_material(jsonb), erp.stock_post_move(jsonb), erp.stock_count(jsonb),
  erp.stock_kardex(uuid, text, int, int), erp.stock_compare_methods(uuid, text, int, int), erp.stock_month(uuid, int, int),
  erp.stock_close_month(uuid, int, int), erp.stock_reopen_month(uuid, int, int), erp.stock_overview(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 7) Cuentas controladas: la 31 y la 32 también las mueve el cierre de almacén
-- ---------------------------------------------------------------------
insert into erp.control_rules (account_prefix, modules, side, note, note_en) values
('31', '{inventory,stock}', 'both', 'Materias primas: las mueve el inventario del cierre o el cierre de almacén del mes (las compras van a la 601).',
       'Raw materials: posted by the year-end count or by the monthly warehouse close (purchases go to 601).'),
('32', '{inventory,stock}', 'both', 'Otros aprovisionamientos: los mueve el inventario del cierre o el cierre de almacén del mes (las compras van a la 602).',
       'Other supplies: posted by the year-end count or by the monthly warehouse close (purchases go to 602).')
on conflict (account_prefix) do update set modules = excluded.modules, side = excluded.side, note = excluded.note, note_en = excluded.note_en;

-- ---------------------------------------------------------------------
-- 8) La factura de compra con material crea su entrada en el kárdex
-- ---------------------------------------------------------------------
-- Las líneas de una factura recibida con "material" (código) y "quantity" entran en el kárdex a su importe sin
-- impuestos. La cuenta de la línea tiene que ser la de compras del material (601… o 602…). La llama erp.post_invoice.
create or replace function erp.stock_invoice_lines(p_invoice uuid, p jsonb)
returns int
language plpgsql security definer set search_path = erp, public set jit = off as $$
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
      'date', v_inv.posting_date, 'qty', l.quantity, 'amount', l.amount, 'invoice_id', p_invoice, 'invoice_line', l.line_no,
      'note', coalesce(l.description, v_inv.description)));
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function erp.stock_invoice_lines(uuid, jsonb) from public, anon;
grant execute on function erp.stock_invoice_lines(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 9) Funciones que ya existían y cambian
-- ---------------------------------------------------------------------
-- 0120 · post_invoice: la línea guarda el material y la cantidad, y la factura de compra con material crea su entrada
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
begin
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
    end if;
  end if;

  select * into v_fy from erp.fiscal_years
  where company_id = v_company and v_posting between starting_date and ending_date;
  if v_fy.id is null then
    raise exception 'No fiscal year for date %', v_posting;
  end if;

  -- Cálculo (valida líneas, cuentas, tipos y regla del lado)
  select jsonb_agg(to_jsonb(e)) into v_lines from erp.invoice_entry_lines(p) e;
  select e.tax_base, case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end
    into v_wh_base, v_wh_amt
  from jsonb_to_recordset(v_lines) as e(tax_base numeric, debit numeric, credit numeric, line_role text)
  where e.line_role = 'withholding';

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

  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, external_document_no,
                            partner_id, invoice_date, posting_date, description, corrected_invoice_id, corrected_reference,
                            total_base, total_tax, total_amount, entry_id,
                            withholding_code, withholding_base, withholding_amount, total_surcharge, is_advance)
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p))   -- 0103: factura de anticipo
  returning id into v_inv;

  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign,
                                 advance_invoice_id, material_id, quantity)
  select v_inv, v_company, e.src_line, e.gl_account_id, e.description, e.amount, e.tax_code, e.sign,
         case when erp.invoice_is_advance(p) then null   -- 0105 · SEG-34: la factura de anticipo no descuenta nada
              else nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid end,   -- 0103: la línea que descuenta un anticipo
         (select m.id from erp.materials m where m.company_id = v_company
           and m.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'material'))),   -- 0120: material del almacén
         nullif(p->'lines'->(e.src_line - 1)->>'quantity', '')::numeric
  from jsonb_to_recordset(v_lines) as e(src_line int, gl_account_id uuid, description text, amount numeric,
                                        tax_code text, sign int, line_role text)
  where e.line_role = 'base';

  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, surcharge_amount, deductible,
                                     deductible_amount)
  select v_inv, v_company, x.tax_code, x.tax_base, x.tax_amount, x.surcharge_amount, x.deductible,
         case when v_type = 'purchase' then x.deductible_amount else 0 end
  from jsonb_to_recordset(v_taxes) as x(tax_code text, tax_base numeric, tax_amount numeric, surcharge_amount numeric,
                                        deductible boolean, deductible_amount numeric);
  -- 0120 · la factura de compra con material crea su entrada en el kárdex
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'material'), '') is not null) then
    perform erp.stock_invoice_lines(v_inv, p);
  end if;
  perform set_config('erp.invoice_engine', 'off', true);

  return query select v_inv, v_no, v_entry_no;
exception
  when unique_violation then
    raise exception 'Invoice % of % is already registered', v_ext, v_partner.name;
end $function$
;
;

-- 0120 · el asiento del cierre de almacén no es manual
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
  from erp.journal_entries e where e.id = p_entry;
$function$
;
;

-- 0120 · con el almacén activo, el material de cada centro sale de los vales (vales − devoluciones, sin producto: se
-- reparte por la base del centro) y las diferencias de inventario son gasto del periodo (no incorporables)
CREATE OR REPLACE FUNCTION erp.cost_month_inputs(p_month uuid)
 RETURNS TABLE(id uuid, month_id uuid, company_id uuid, center_id uuid, product_id uuid, account text, concept text, description text, quantity numeric, unit text, amount numeric, sort integer, behavior text, source text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with m as (select cm.id, cm.company_id, erp.cost_has_payroll(cm.id) as pay, erp.stock_active(cm.company_id, cm.year, cm.month) as stock,
                    make_date(cm.year, cm.month, 1) as d0, (make_date(cm.year, cm.month, 1) + interval '1 month' - interval '1 day')::date as d1
             from erp.cost_months cm where cm.id = p_month),
  sv as (   -- 0120: los vales y los recuentos del mes
    select sm.center_id, ma.purchase_account as acc,
           sum(case sm.kind when 'issue' then sm.amount when 'return' then -sm.amount else 0 end) as consumption,
           sum(case when sm.kind = 'count' and sm.qty < 0 then sm.amount when sm.kind = 'count' then -sm.amount else 0 end) as diff
    from m join erp.stock_moves sm on sm.company_id = m.company_id and sm.move_date between m.d0 and m.d1
    join erp.materials ma on ma.id = sm.material_id
    where m.stock group by sm.center_id, ma.purchase_account),
  pl as (select * from erp.cost_payroll_labour(p_month)),
  outc as (select c.id from erp.cost_centers c join m on c.company_id = m.company_id where c.kind = 'outside' order by c.sort, c.code limit 1)
  select i.id, i.month_id, i.company_id, i.center_id, i.product_id, i.account, i.concept, i.description, i.quantity::numeric, i.unit,
         i.amount::numeric, i.sort, i.behavior, 'parte'
  from erp.cost_inputs i join m on m.id = i.month_id
  where not (m.pay and i.concept = 'labour') and not (m.stock and i.concept = 'material')
  union all
  select null, m.id, m.company_id, sv.center_id, null, sv.acc, 'material', 'Vales de almacén', null, null, sv.consumption,
         (800 + row_number() over (order by sv.acc))::int, null, 'stock'
  from m join sv on sv.center_id is not null where sv.consumption <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, sv.acc, 'other', 'Diferencias de inventario (gasto del periodo)', null, null,
         sum(sv.diff), (850 + row_number() over (order by sv.acc))::int, null, 'stock_difference'
  from m join sv on true join outc on true group by m.id, m.company_id, outc.id, sv.acc having sum(sv.diff) <> 0
  union all
  select null, m.id, m.company_id, pl.center_id, null, '64', 'labour', 'Mano de obra de la nómina', pl.hours, null, pl.amount,
         (900 + row_number() over (order by c.sort, c.code))::int, 'fixed', 'payroll'
  from m join pl on pl.center_id is not null join erp.cost_centers c on c.id = pl.center_id
  where m.pay and pl.amount <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, '64', 'labour', 'Nómina sin horas por centro', 0, null, pl.amount, 990, 'fixed', 'payroll_unassigned'
  from m join pl on pl.center_id is null join outc on true
  where m.pay and pl.amount <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, '641', 'labour', 'Indemnizaciones (fuera del coste del producto)', null, null,
         sum(pl.indemnity), 991, 'fixed', 'payroll_indemnity'
  from m join pl on true join outc on true where m.pay group by m.id, m.company_id, outc.id having sum(pl.indemnity) <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, '64', 'labour', 'Vacaciones del finiquito y su Seguridad Social (fuera del coste)', null, null,
         sum(pl.holidays), 992, 'fixed', 'payroll_holidays'
  from m join pl on true join outc on true where m.pay group by m.id, m.company_id, outc.id having sum(pl.holidays) <> 0;
$function$
;
;

-- 0120 · el cuadre con el grupo 6: con el almacén activo, la variación de existencias (611 / 612) va con sus compras
-- (601 / 602): compras − variación = consumo de los vales + diferencias de inventario
CREATE OR REPLACE FUNCTION erp.cost_month_calc(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
  from erp.cost_month_inputs(p_month) i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month;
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
    from erp.cost_month_inputs(p_month) i where i.month_id = p_month and i.concept = 'material' and i.product_id is not null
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
  from erp.cost_month_inputs(p_month) i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month and c.kind = 'outside';

  -- El cuadre: por cuenta del grupo 6, la analítica frente a la financiera del mes. Cada subcuenta de la financiera va
  -- a la cuenta de la analítica que más se le parece (el prefijo más largo); lo que no encaja sale en «6» (otras).
  with codes as (select distinct i.account as code from erp.cost_month_inputs(p_month) i where i.month_id = p_month),
  ana as (select i.account as code, sum(i.amount) as amount from erp.cost_month_inputs(p_month) i where i.month_id = p_month group by i.account),
  fin_lines as (
    select case when g.account_no ~ '^61[12]' and erp.stock_active(m.company_id, m.year, m.month)
                then '60' || substr(g.account_no, 3) else g.account_no end as account_no,   -- 0120
           sum(l.debit - l.credit) as amount
    from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = m.company_id and e.status = 'posted' and e.entry_type = 'normal'
      and e.posting_date between v_from and v_to and g.account_no like '6%'
    group by 1),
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
    -- v0.80.0 · de dónde sale la mano de obra del mes: de la nómina (si la hay) o del parte
    'payroll', erp.cost_payroll_summary(p_month),
    'balance', coalesce(v_balance, '[]'),
    'balanced', coalesce(v_balance, '[]') <> '[]'::jsonb
                and not exists (select 1 from jsonb_array_elements(v_balance) b where (b->>'difference')::numeric <> 0),
    'valuations', coalesce((select jsonb_agg(jsonb_build_object('product', p.code, 'opening_boxes', v.opening_boxes,
                      'opening_value', v.opening_value, 'produced', v.produced, 'production_cost', v.production_cost,
                      'sold', v.sold, 'closing_boxes', v.closing_boxes, 'unit_cost', v.unit_cost, 'closing_value', v.closing_value)
                      order by p.sort, p.code)
                    from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = m.id), '[]'));
end $function$
;
;

-- 0120 · la nómina del caso termina con el almacén de mayo
CREATE OR REPLACE FUNCTION erp.cost_case_salsas_payroll(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare x record; v_emp uuid; o jsonb;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.payroll_runs where company_id = e and period = '2026-04-30' and status = 'posted') then return; end if;
  update erp.companies set payroll_address = 'Polígono Industrial Ficticio, nave 7 · 38000 Santa Cruz de Tenerife (ficticio)',
    payroll_ccc = '38 1234567 89 (ficticio)' where id = e;
  perform erp.save_agreement(jsonb_build_object('company_id', e, 'year', 2026, 'name', 'Convenio de práctica 2026 (ficticio)',
    'seniority_amount', 30, 'seniority_years', 3, 'extra_payments', 2, 'extra_prorated', true, 'extra_with_seniority', true,
    'overtime_price', 15,
    'groups', '[{"code": "JEFE", "name": "Jefe de planta", "name_en": "Plant manager", "ss_group": 3, "base_salary": 1700},
                {"code": "OFADM", "name": "Oficial administrativo", "name_en": "Administrative officer", "ss_group": 5, "base_salary": 1450},
                {"code": "OF1", "name": "Oficial 1.ª de fábrica", "name_en": "First-class factory worker", "ss_group": 8, "base_salary": 1400},
                {"code": "PEON", "name": "Peón", "name_en": "Labourer", "ss_group": 10, "base_salary": 1300, "salary_unit": "day"}]'::jsonb,
    'bonuses', '[{"code": "TRANSP", "name": "Plus de transporte", "name_en": "Transport allowance", "amount": 60, "contributes": true,
                  "salary_kind": "non_salary", "tax": "taxable", "unit": "month", "variable": false}]'::jsonb));
  for x in select * from (values
      ('Pedro', 'JEFE', 'indefinite', '2019-03-01'::date, 1.95, '[{"c": "05", "h": 160, "x": 0}]', 2, 2, 1, true, false),
      ('Lucía', 'OFADM', 'indefinite', '2022-09-01'::date, 1.50, '[{"c": "90", "h": 160, "x": 0}]', 1, 1, 0, true, false),
      ('Marta', 'OF1', 'indefinite', '2024-02-01'::date, 1.95, '[{"c": "02", "h": 160, "x": 6}]', 3, 0, 0, false, false),
      ('Jorge', 'OF1', 'indefinite', '2022-11-02'::date, 1.95, '[{"c": "03", "h": 120, "x": 0}, {"c": "04", "h": 40, "x": 0}]', 3, 1, 0, false, false),
      ('Luis',  'PEON', 'indefinite', '2024-03-01'::date, 1.95, '[{"c": "01", "h": 160, "x": 0}]', 3, 0, 0, false, false),
      ('Sara',  'PEON', 'temporary', '2026-01-01'::date, 1.95, '[{"c": "01", "h": 80, "x": 0}, {"c": "02", "h": 80, "x": 0}]', 3, 0, 0, false, true))
      v(name, grp, contract, senior, atep, hours, sit, kids, under3, kids_full, short) loop
    v_emp := erp.save_employee(jsonb_build_object('company_id', e, 'name', x.name, 'contract_type', x.contract, 'hire_date', '2026-01-01',
      'seniority_date', x.senior, 'agreement_group', x.grp, 'extra_payments', 2, 'extra_prorated', true, 'irpf_pct', 0, 'at_ep_pct', x.atep,
      'irpf_auto', true, 'family_situation', x.sit, 'descendants', x.kids, 'descendants_under3', x.under3, 'descendants_full', x.kids_full,
      'short_contract', x.short));
    insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours)
    select e, v_emp, '2026-04-30', c.id, (h->>'h')::numeric, (h->>'x')::numeric
    from jsonb_array_elements(x.hours::jsonb) h join erp.cost_centers c on c.company_id = e and c.code = h->>'c';
    -- enero a marzo: tres meses de su nómina normal (sin horas extra), con la retención calculada igual
    o := erp.irpf_opening_calc(v_emp, 2026, 3);
    insert into erp.irpf_openings (employee_id, company_id, year, months, gross, ss, irpf, irpf_pct)
    values (v_emp, e, 2026, 3, (o->>'gross')::numeric, (o->>'ss')::numeric, (o->>'irpf')::numeric, (o->>'irpf_pct')::numeric)
    on conflict (employee_id, year) do nothing;
  end loop;
  perform erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-04-30'));
  perform erp.case_mark(e, 24);
  -- v0.79.0 · 25. Luis: despido objetivo por causas económicas el 31-05-2026, sin vacaciones disfrutadas (§3 del diseño)
  perform erp.post_termination(jsonb_build_object('employee_id', (select id from erp.employees where company_id = e and name = 'Luis'),
    'date', '2026-05-31', 'cause', 'objective', 'vacation_days_taken', 0));
  perform erp.case_mark(e, 25);
  -- v0.80.0 · 26 a 29. Abril en costes, con la mano de obra de la nómina (§3 del diseño v0.80.0), en borrador
  perform erp.cost_case_salsas_april(e);
  -- v0.81.0 · 30 a 33. El aceite de mayo en el almacén (§3 del diseño v0.81.0)
  perform erp.stock_case_salsas_may(e);
end $function$
;
;

-- ---------------------------------------------------------------------
-- 10) El caso «Salsas Laurisilva, S. L. (ficticia)»: el aceite de mayo a precio medio (§3 del diseño)
-- ---------------------------------------------------------------------
--   03-05 compra 600 kg a 5,00 · 10-05 vale de 400 kg al centro 02 · 15-05 compra 500 kg a 5,40 (precio medio 5,285714) ·
--   20-05 vale de 450 kg (2.378,57) · 25-05 devolución de 10 kg (52,86) · 31-05 recuento: 255 kg (diferencia −5 kg, 26,43).
--   Cierre de almacén: 310 D / 611 H 1.347,86. Cuadre: 5.700,00 − 1.347,86 = 4.352,14 = 4.325,71 + 26,43.
--   Mayo no se calcula en costes: los vales quedan listos para cuando se calcule.
create or replace function erp.stock_case_salsas_may(e uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare dist uuid; v1 jsonb; v2 jsonb;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.stock_settings where company_id = e) then return; end if;
  select id into dist from erp.business_partners where company_id = e and name = 'Distribuciones Ficticias Atlánticas SL';
  -- el almacén empieza en mayo, a precio medio ponderado (el método de la empresa)
  perform erp.save_stock_settings(jsonb_build_object('company_id', e, 'start_date', '2026-05-01', 'year', 2026, 'method', 'average'));
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'ACEITE', 'name', 'Aceite', 'name_en', 'Oil', 'unit', 'kg',
    'stock_account', '310', 'purchase_account', '601', 'sort', 10));
  -- 30 y 31. Las compras de aceite de mayo (la factura con material crea la entrada del kárdex; IGIC 0 % en el aceite,
  -- AF-67) y los vales al centro 02 (molienda), en el orden del kárdex
  perform erp.case_invoice(e, 'purchase', dist, '2026-05-03', 'DA-5', 'Aceite de mayo (1)',
    '[{"account_no": "60100001", "amount": 3000, "tax_code": "IGIC0", "description": "Aceite · 600 kg a 5,00", "material": "ACEITE", "quantity": 600}]');
  v1 := erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'kind', 'issue', 'date', '2026-05-10', 'qty', 400,
    'center', '02', 'note', 'Vale 1 · molienda'));
  perform erp.case_invoice(e, 'purchase', dist, '2026-05-15', 'DA-6', 'Aceite de mayo (2)',
    '[{"account_no": "60100001", "amount": 2700, "tax_code": "IGIC0", "description": "Aceite · 500 kg a 5,40", "material": "ACEITE", "quantity": 500}]');
  perform erp.case_mark(e, 30);
  v2 := erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'kind', 'issue', 'date', '2026-05-20', 'qty', 450,
    'center', '02', 'note', 'Vale 2 · molienda'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'kind', 'return', 'date', '2026-05-25', 'qty', 10,
    'return_of', v2->>'id', 'note', 'Sobra de la molienda'));
  perform erp.case_mark(e, 31);
  -- 32. Recuento del 31 de mayo: en la estantería hay 255 kg
  perform erp.stock_count(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'date', '2026-05-31', 'counted', 255,
    'note', 'Recuento de fin de mes'));
  perform erp.case_mark(e, 32);
  -- 33. Cierre de almacén de mayo (en «hasta el cierre», lo hace quien estudia)
  if (select case_mode from erp.companies where id = e) = 'full' then
    perform erp.stock_close_month(e, 2026, 5);
  end if;
end $$;
revoke all on function erp.stock_case_salsas_may(uuid) from public, anon;
grant execute on function erp.stock_case_salsas_may(uuid) to authenticated;

insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 30, 'year', '3 y 15 de mayo', '3 and 15 May', 'Compras de aceite de mayo', 'May oil purchases',
 '601 a 400 · 5.700',
 'Desde mayo la fábrica lleva almacén. Las dos facturas de aceite (600 kg a 5,00 y 500 kg a 5,40) van a la 601 como siempre y, además, cada una crea su entrada en el kárdex.',
 'From May the factory keeps a warehouse. The two oil invoices (600 kg at 5.00 and 500 kg at 5.40) go to 601 as always and, besides, each one creates its entry in the kardex.', 'invoices', null),
('salsas_laurisilva', 31, 'year', '10, 20 y 25 de mayo', '10, 20 and 25 May', 'Vales de aceite y una devolución', 'Oil vouchers and a return',
 'Sin asiento (kárdex)',
 'Dos vales al centro 02 (400 y 450 kg) y una devolución de 10 kg. A precio medio, el segundo vale sale a 5,285714 €/kg: la media de lo que había (200 kg a 5,00) y de la compra nueva (500 kg a 5,40). La devolución vuelve al coste con el que salió.',
 'Two vouchers to centre 02 (400 and 450 kg) and a return of 10 kg. At weighted average, the second voucher costs €5.285714/kg: the average of what there was (200 kg at 5.00) and of the new purchase (500 kg at 5.40). The return comes back at the cost it left with.', 'stock', null),
('salsas_laurisilva', 32, 'year', '31 de mayo', '31 May', 'Recuento del almacén', 'Stock count',
 'Sin asiento (kárdex)',
 'El kárdex dice 260 kg, pero en la estantería hay 255. Los 5 kg que faltan (26,43 €) son una diferencia de inventario: un gasto del periodo, no coste del producto.',
 'The kardex says 260 kg, but there are 255 on the shelf. The 5 missing kg (€26.43) are a stock difference: a period expense, not product cost.', 'stock', null),
('salsas_laurisilva', 33, 'year', '31 de mayo', '31 May', 'Cierre de almacén de mayo', 'May warehouse close',
 '310 a 611 · 1.347,86',
 'La contabilidad recoge el saldo del kárdex a fin de mes. Cuadre: compras 5.700,00 − variación 1.347,86 = 4.352,14, que es el consumo de los vales (4.325,71) más la diferencia de inventario (26,43).',
 'The accounts pick up the kardex balance at month end. Check: purchases 5,700.00 − change 1,347.86 = 4,352.14, which is the vouchers consumption (4,325.71) plus the stock difference (26.43).', 'stock', null)
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

update erp.cases set
  description = 'Fábrica de mojos de Tenerife (IGIC), enero a mayo de 2026: compras, nóminas, suministros, amortización y ventas en la financiera, y en la analítica cinco centros en cadena (recepción, molienda, envasado, etiquetado y terminado) por los que pasan tres mojos. En febrero se pudre un lote de pimiento verde (merma anormal, a la PyG) y quedan 100 kg de mojo verde en reposo (producción en curso). En marzo sube el aceite y se fabrica por debajo de la capacidad normal: la ficha de costo 2026 explica las desviaciones y la subactividad va a la PyG. En abril la mano de obra sale de la nómina real y se parte en tarifa y eficiencia. En mayo empieza el almacén: el aceite entra con sus facturas, sale con vales a precio medio y se cuenta a fin de mes. Al cerrar cada mes, el coste por caja a precio medio ponderado y los asientos de variación de existencias (35 / 712, 33 / 710 y 31 / 611). En «hasta el cierre», los meses quedan en borrador para cerrarlos tú; en «completo», enero y febrero cerrados, marzo y abril en borrador y el almacén de mayo cerrado.',
  description_en = 'A mojo sauce factory in Tenerife (IGIC), January to May 2026: purchases, payroll, utilities, depreciation and sales in financial accounting, and in cost accounting five chained centres (receiving, grinding, filling, labelling and finished goods) that three sauces go through. In February a batch of green peppers rots (abnormal scrap, to the P&L) and 100 kg of green mojo are left resting (work in progress). In March oil goes up and the factory works below its normal capacity: the 2026 standard cost card explains the variances and the idle capacity cost goes to the P&L. In April labour comes from the real payroll and is split into rate and efficiency. In May the warehouse starts: oil comes in with its invoices, goes out with vouchers at weighted average and is counted at month end. At each month end, the cost per box at weighted average and the change in inventories entries (35 / 712, 33 / 710 and 31 / 611). In «until closing», the months are left as drafts for you to close; in «complete», January and February are closed, March and April are drafts and the May warehouse is closed.'
where key = 'salsas_laurisilva';

-- Las empresas del caso que ya existen no reciben el almacén de mayo (necesita sus facturas): para verlo, se crea la
-- empresa del caso otra vez (como en la 0116 a la 0119).
