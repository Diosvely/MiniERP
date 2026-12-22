-- =====================================================================
-- 0136 · v0.97.0 · PRESUPUESTO GENERAL POR MOTORES (ADR 0108)
-- ---------------------------------------------------------------------
-- Diseño v0.97.0 (22-12-2026), criterios de Control AF-144. Es gestión: no hay norma contable y no genera asientos.
--   · UN MODELO, VARIOS MOTORES (erp.budget_models): empresa, año, motor e hipótesis (jsonb). Cambia cómo se calcula el
--     ingreso; la tesorería y el balance son iguales para todos.
--       retail        ventas por familia del año anterior × (1 + crecimiento)
--       online        pedidos × tique × (1 − devolución esperada) + envío cobrado
--       hotel         noches disponibles × ocupación × precio medio, más alimentos y bebidas por noche ocupada
--       services      igualas × cuota, más horas × tarifa × realización
--       construction  cartera de cada contrato repartida hasta su fecha de fin, más los contratos nuevos
--       factory       el presupuesto por cajas de la v0.85.0, sin cambios (erp.budgets, erp.budget_cash_build)
--   · LAS LÍNEAS (erp.budget_model_lines): cada importe del año con su mes, su impuesto, su contrapartida y su fecha.
--     De ellas salen las líneas de caja, en la misma tabla de la v0.85.0 (erp.budget_cash_lines, con model_id).
--   · EL BALANCE (erp.budget_balance): el real de cierre del año anterior, partida a partida, más lo previsto. Una
--     tesorería negativa es una NECESIDAD DE FINANCIACIÓN (deuda), nunca una 57 negativa (ADR 0096).
--     Cada partida se calcula por su lado: que activo = pasivo + patrimonio neto es una comprobación, no un ajuste.
--   · Los motores leen lo que ya existe: ventas por familia, pedidos, habitaciones, contracts y recurring_invoices.
--   · Una hipótesis puede ser un número (igual todo el año) o una lista de 12 (un valor por mes).
--   · No incluye los pagos fraccionados del Impuesto sobre Sociedades (AF-54). El IGIC del 4.º trimestre, el día 20 de
--     enero (AF-53, pendiente).
-- Pruebas: fase 120. Las fases 1 a 119 no cambian. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.budget_models (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  year         int  not null check (year between 2000 and 2100),
  engine       text not null check (engine in ('factory', 'retail', 'online', 'hotel', 'services', 'construction')),
  assumptions  jsonb not null default '{}' check (jsonb_typeof(assumptions) = 'object'),
  built_at     timestamptz,
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (company_id, year)
);
comment on table erp.budget_models is 'General budget of a company and year: revenue engine and its assumptions (management forecast, no entries)';

create table if not exists erp.budget_model_lines (
  id           uuid primary key default gen_random_uuid(),
  model_id     uuid not null references erp.budget_models (id) on delete cascade,
  company_id   uuid not null references erp.companies (id) on delete cascade,
  month        int  not null check (month between 1 and 12),
  section      text not null check (section in ('income', 'variable', 'fixed', 'tax', 'balance')),   -- balance: no es ingreso ni gasto
  concept      text not null,
  label        text,                                   -- la familia, el contrato o el nombre del gasto
  label_en     text,
  sort         int  not null default 0,
  amount       numeric(15, 2) not null,                -- sin impuesto; ingresos y gastos, en positivo
  tax          numeric(15, 2) not null default 0,      -- IGIC o IVA
  withholding  numeric(15, 2) not null default 0,      -- retención de IRPF que se practica (alquiler)
  flow         text not null default 'none' check (flow in ('none', 'collection', 'payment', 'payroll')),
  party        text,                                   -- quién lo debe o a quién se debe, si se cobra o se paga
  item         text,                                   -- la partida del balance que se mueve, si no pasa por un tercero
  cash_date    date,
  cash_concept text,                                   -- la fila de la tesorería
  below        boolean not null default false,         -- hotel: por debajo del GOP
  check ((flow in ('collection', 'payment')) = (cash_date is not null and party is not null)),
  check (flow in ('collection', 'payment', 'payroll') or item is not null),
  check (section <> 'balance' or item is not null)
);
comment on table erp.budget_model_lines is 'Lines of a general budget: monthly income, costs and balance movements, with their tax, counterpart and cash date';
create index if not exists budget_models_company_idx on erp.budget_models (company_id, year);
create index if not exists budget_models_user_idx on erp.budget_models (created_by);
create index if not exists budget_model_lines_model_idx on erp.budget_model_lines (model_id, month);
create index if not exists budget_model_lines_company_idx on erp.budget_model_lines (company_id);

-- Las líneas de caja de la v0.85.0 sirven también a los modelos: son de un presupuesto por cajas o de un modelo.
-- accrual_month = 0: viene del balance de cierre del año anterior.
alter table erp.budget_cash_lines add column if not exists model_id uuid references erp.budget_models (id) on delete cascade;
alter table erp.budget_cash_lines alter column budget_id drop not null;
alter table erp.budget_cash_lines drop constraint if exists budget_cash_lines_accrual_month_check;
alter table erp.budget_cash_lines add constraint budget_cash_lines_accrual_month_check check (accrual_month between 0 and 12);
alter table erp.budget_cash_lines drop constraint if exists budget_cash_lines_party_check;
alter table erp.budget_cash_lines add constraint budget_cash_lines_party_check check (party in ('customers', 'suppliers', 'creditors', 'staff',
  'social_security', 'tax_igic', 'tax_irpf', 'corporate_tax', 'retentions_in', 'retentions_out'));
alter table erp.budget_cash_lines drop constraint if exists budget_cash_lines_owner_check;
alter table erp.budget_cash_lines add constraint budget_cash_lines_owner_check check ((budget_id is null) <> (model_id is null));
create index if not exists budget_cash_lines_model on erp.budget_cash_lines (model_id, cash_date);

do $$ declare t text; begin
  foreach t in array array['budget_models', 'budget_model_lines'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) El cálculo (funciones puras; Vitest comprueba lo mismo en src/budgetEngines.js)
-- ---------------------------------------------------------------------
-- Una hipótesis en un mes: un número vale para todo el año; una lista, un valor por mes
create or replace function erp.budget_at(p_value jsonb, p_month int, p_default numeric default 0)
returns numeric language sql immutable set search_path = erp, public as $$
  select coalesce(case jsonb_typeof(p_value) when 'array' then (p_value->>(p_month - 1))::numeric
                                             when 'number' then (p_value #>> '{}')::numeric
                                             when 'string' then nullif(btrim(p_value #>> '{}'), '')::numeric end, p_default);
$$;
revoke all on function erp.budget_at(jsonb, int, numeric) from public, anon;
grant execute on function erp.budget_at(jsonb, int, numeric) to authenticated;

-- La parte k de n de un total, sin perder céntimos: se redondea lo acumulado
create or replace function erp.budget_part(p_total numeric, p_k int, p_n int)
returns numeric language sql immutable set search_path = erp, public as $$
  select case when p_n < 1 or p_k < 1 or p_k > p_n then 0 else round(p_total * p_k / p_n, 2) - round(p_total * (p_k - 1) / p_n, 2) end;
$$;
revoke all on function erp.budget_part(numeric, int, int) from public, anon;
grant execute on function erp.budget_part(numeric, int, int) to authenticated;

-- La fecha de cobro o pago: la factura de un día del mes (31: el último) más un plazo en días
create or replace function erp.budget_due(p_year int, p_month int, p_day int, p_days int)
returns date language sql immutable set search_path = erp, public as $$
  select least(make_date(p_year, p_month, 1) + greatest(p_day, 1) - 1, (make_date(p_year, p_month, 1) + interval '1 month')::date - 1) + coalesce(p_days, 0);
$$;
revoke all on function erp.budget_due(int, int, int, int) from public, anon;
grant execute on function erp.budget_due(int, int, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 3) Las hipótesis de cada motor: qué se admite y entre qué valores
-- ---------------------------------------------------------------------
create or replace function erp.budget_check_range(p_name text, p_value jsonb, p_min numeric, p_max numeric)
returns void language plpgsql immutable set search_path = erp, public as $$
declare x text; v numeric; r record;
begin
  if p_value is null or p_value = 'null'::jsonb then return; end if;
  if jsonb_typeof(p_value) = 'array' and jsonb_array_length(p_value) <> 12 then
    raise exception 'Budget assumption %: write one value or twelve, one per month', p_name;
  end if;
  for r in select q.v from jsonb_array_elements_text(case when jsonb_typeof(p_value) = 'array' then p_value else jsonb_build_array(p_value) end) q(v) loop
    begin
      v := nullif(btrim(r.v), '')::numeric;
    exception when others then v := null; end;
    if v is null then raise exception 'Budget assumption %: it must be a number', p_name; end if;
    if v < p_min or v > p_max then raise exception 'Budget assumption %: it goes from % to % (not %)', p_name, p_min, p_max, v; end if;
  end loop;
end $$;
revoke all on function erp.budget_check_range(text, jsonb, numeric, numeric) from public, anon, authenticated;

create or replace function erp.budget_check_assumptions(p_engine text, h jsonb)
returns void language plpgsql immutable set search_path = erp, public as $$
declare k text; x jsonb; v_keys text[]; v_big constant numeric := 1000000000;
begin
  if h is null or jsonb_typeof(h) <> 'object' then raise exception 'Write the budget assumptions'; end if;
  v_keys := array['fixed', 'payroll', 'tax_rate'] || case p_engine
    when 'retail' then array['growth', 'families', 'card_share', 'card_fee', 'invoice_days']
    when 'online' then array['price', 'cost', 'channels', 'resale', 'tax', 'ship_cost', 'ship_taxed', 'purchase_day', 'purchase_days']
    when 'hotel' then array['occupancy', 'adr', 'rooms', 'fb', 'fb_cost', 'commission', 'amenities', 'credit_share', 'credit_days', 'deposits', 'tax', 'food_tax', 'food_day', 'food_days']
    when 'services' then array['fees', 'fee_days', 'hours', 'rate', 'realization', 'hour_days', 'tax', 'outlays', 'outlay_days']
    when 'construction' then array['new_contracts', 'collect_days', 'retention', 'sub_retention', 'materials_day', 'materials_days', 'sub_day', 'sub_days', 'tax']
    else array[]::text[] end;
  if p_engine = 'factory' then v_keys := array[]::text[]; end if;
  select y into k from jsonb_object_keys(h) y where y <> all (v_keys) limit 1;
  if found then raise exception 'The assumption % does not belong to the % engine', k, p_engine; end if;

  perform erp.budget_check_range('tax_rate', h->'tax_rate', 0, 100);
  perform erp.budget_check_range(q.n, h->'payroll'->q.n, 0, 100) from unnest(array['ss_share', 'worker', 'irpf']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 0, 100) from unnest(array['tax', 'food_tax', 'card_share', 'card_fee', 'resale', 'occupancy', 'fb_cost', 'commission', 'credit_share', 'retention', 'sub_retention']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 0, 200) from unnest(array['realization']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, -100, 1000) from unnest(array['growth']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 0, 365) from unnest(array['purchase_days', 'food_days', 'credit_days', 'fee_days', 'hour_days', 'outlay_days', 'collect_days', 'materials_days', 'sub_days']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 1, 31) from unnest(array['purchase_day', 'food_day', 'materials_day', 'sub_day']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 0, v_big) from unnest(array['price', 'cost', 'ship_cost', 'ship_taxed', 'adr', 'rooms', 'fb', 'amenities', 'deposits', 'hours', 'rate', 'outlays']) q(n);
  for k in select unnest(array['fixed', 'families', 'channels', 'fees', 'new_contracts', 'invoice_days']) loop
    if h ? k and jsonb_typeof(h->k) <> 'array' then raise exception 'Budget assumption %: it must be a list', k; end if;
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'fixed', '[]')) loop
    if coalesce(btrim(x->>'name'), '') = '' then raise exception 'Every fixed cost needs a name'; end if;
    if coalesce(x->>'kind', 'cost') not in ('cost', 'payroll', 'depreciation') then raise exception 'Unknown kind of fixed cost: %', x->>'kind'; end if;
    if coalesce(x->>'per', 'month') not in ('month', 'day', 'year') then raise exception 'A fixed cost is per month, day or year (not %)', x->>'per'; end if;
    perform erp.budget_check_range(x->>'name', x->'amount', 0, v_big);
    perform erp.budget_check_range(x->>'name', x->'growth', -100, 1000);
    perform erp.budget_check_range(x->>'name', x->'tax', 0, 100);
    perform erp.budget_check_range(x->>'name', x->'withholding', 0, 100);
    perform erp.budget_check_range(x->>'name', x->'days', 0, 365);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'families', '[]')) loop
    if coalesce(x->>'code', '') = '' then raise exception 'Every family needs its code'; end if;
    perform erp.budget_check_range(x->>'code', x->'growth', -100, 1000);
    perform erp.budget_check_range(x->>'code', x->'shrinkage', 0, 100);
    perform erp.budget_check_range(x->>'code', x->'margin', 0, 99.99);
    perform erp.budget_check_range(x->>'code', x->'sales', 0, v_big);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'invoice_days', '[]')) loop
    perform erp.budget_check_range('invoice_days', x, 1, 31);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'channels', '[]')) loop
    if coalesce(x->>'code', '') = '' then raise exception 'Every channel needs its code'; end if;
    perform erp.budget_check_range(x->>'code', x->'growth', -100, 1000);
    perform erp.budget_check_range(x->>'code', x->q.n, 0, 100) from unnest(array['returns', 'taxed', 'returns_taxed', 'fee_pct']) q(n);
    perform erp.budget_check_range(x->>'code', x->q.n, 0, v_big) from unnest(array['orders', 'shipping', 'fee_fixed']) q(n);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'fees', '[]')) loop
    if coalesce(x->>'code', '') = '' then raise exception 'Every monthly fee needs its code'; end if;
    perform erp.budget_check_range(x->>'code', x->'growth', -100, 1000);
    perform erp.budget_check_range(x->>'code', x->q.n, 0, v_big) from unnest(array['count', 'fee']) q(n);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'new_contracts', '[]')) loop
    if coalesce(x->>'code', '') = '' then raise exception 'Every new contract needs its code'; end if;
    perform erp.budget_check_range(x->>'code', x->q.n, 0.01, v_big) from unnest(array['price', 'cost']) q(n);
    perform erp.budget_check_range(x->>'code', x->q.n, 1, 12) from unnest(array['from', 'to']) q(n);
    perform erp.budget_check_range(x->>'code', x->q.n, 0, 100) from unnest(array['tax', 'materials', 'subcontract']) q(n);
    if x->'price' is null or x->'cost' is null or x->'from' is null or x->'to' is null then
      raise exception 'New contract %: write its price, expected cost and first and last month', x->>'code'; end if;
    if (x->>'to')::numeric < (x->>'from')::numeric then raise exception 'New contract %: the last month is before the first one', x->>'code'; end if;
    if coalesce((x->>'materials')::numeric, 0) + coalesce((x->>'subcontract')::numeric, 0) > 100 then
      raise exception 'New contract %: materials and subcontractors are more than 100 %% of the cost', x->>'code'; end if;
    if (x->>'cost')::numeric > (x->>'price')::numeric then
      raise exception 'New contract %: it costs more than its price. A contract with an expected loss needs its provision', x->>'code'; end if;
  end loop;
end $$;
revoke all on function erp.budget_check_assumptions(text, jsonb) from public, anon, authenticated;

-- ¿El motor es el de esta empresa? Manda la ficha del sector (business_facts); además, cada motor necesita sus datos
create or replace function erp.budget_check_engine(p_company uuid, p_year int, p_engine text, h jsonb)
returns void language plpgsql stable security definer set search_path = erp, public as $$
declare v_template text; v_expected text;
begin
  if p_engine is null or p_engine not in ('factory', 'retail', 'online', 'hotel', 'services', 'construction') then
    raise exception 'Unknown budget engine: %', coalesce(p_engine, '—'); end if;
  if p_engine = 'factory' then
    if not exists (select 1 from erp.budgets where company_id = p_company and year = p_year) then
      raise exception 'The factory engine needs the % budget by boxes: create it first', p_year; end if;
    return;
  end if;
  select template into v_template from erp.business_facts where company_id = p_company order by year desc, month desc limit 1;
  v_expected := case v_template when 'advisory' then 'services' else v_template end;
  if v_expected is not null and v_expected <> p_engine then
    raise exception 'The % engine does not match this company: its sector is %', p_engine, v_expected; end if;
  if p_engine = 'retail' and jsonb_array_length(coalesce(h->'families', '[]')) = 0 then raise exception 'The retail engine needs at least one family'; end if;
  if p_engine = 'online' and jsonb_array_length(coalesce(h->'channels', '[]')) = 0 then raise exception 'The online engine needs at least one channel'; end if;
  if p_engine = 'hotel' and h->>'rooms' is null and not exists (select 1 from erp.business_facts where company_id = p_company and rooms > 0) then
    raise exception 'The hotel engine needs the number of rooms'; end if;
end $$;
revoke all on function erp.budget_check_engine(uuid, int, text, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) El punto de partida: el balance real de cierre del año anterior, por partidas (interna)
-- ---------------------------------------------------------------------
-- Saldo deudor en positivo. Los asientos de regularización y cierre no cuentan: el resultado del año anterior, cerrado o
-- no, está siempre en el patrimonio neto.
create or replace function erp.budget_opening(p_company uuid, p_year int)
returns table (item text, amount numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with b as (
    select g.id, g.account_no as a, sum(l.debit - l.credit) as v
    from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where j.company_id = p_company and j.status = 'posted' and j.posting_date <= make_date(p_year - 1, 12, 31)
      and not exists (select 1 from erp.year_closings c where c.closing_entry_id = coalesce(j.reversal_of, j.id) or c.opening_entry_id = coalesce(j.reversal_of, j.id))
      and j.posting_date >= coalesce((select max(o.posting_date) from erp.journal_entries o where o.company_id = p_company and o.status = 'posted' and o.entry_type = 'opening'
          and o.posting_date <= make_date(p_year - 1, 12, 31)
          and not exists (select 1 from erp.year_closings c where c.opening_entry_id = o.id)), '0001-01-01')
    group by g.id, g.account_no having sum(l.debit - l.credit) <> 0),
  m as (
    select case
      when b.a ~ '^57' then 'cash'
      when b.a ~ '^(1[0-3]|[67])' then 'equity'
      when exists (select 1 from erp.retention_accounts r where r.account_id = b.id) then case when b.a like '43%' then 'retentions_in' else 'retentions_out' end
      when exists (select 1 from erp.contracts c where b.id in (c.asset_account_id, c.liability_account_id)) then 'contracts'
      when exists (select 1 from erp.contracts c where b.id = c.provision_account_id) or b.a ~ '^14' then 'provision'
      when b.a ~ '^4999' then 'refund_liability'
      when b.a ~ '^438' then 'deposits'
      when b.a ~ '^2' then 'fixed_assets'
      when b.a ~ '^3' then 'stock'
      when b.a ~ '^(43|44|490)' then 'customers'
      when b.a ~ '^40' then 'suppliers'
      when b.a ~ '^41' then 'creditors'
      when b.a ~ '^(460|465)' then 'staff'
      when b.a ~ '^47[16]' then 'social_security'
      when b.a ~ '^4751' then 'tax_irpf'
      when b.a ~ '^(4700|4750|472|477)' then 'tax_igic'
      when b.a ~ '^(4752|4709|473)' then 'corporate_tax'
      when b.a ~ '^(1[5-8]|5[0-2])' then 'loans'
      else 'other' end as item, b.v from b)
  select m.item, sum(m.v) from m group by m.item;
$$;
revoke all on function erp.budget_opening(uuid, int) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 5) Los motores: cada uno escribe sus líneas de ingresos y costes variables (internas)
-- ---------------------------------------------------------------------
-- COMERCIO. Ventas de cada familia = las del mismo mes del año anterior × (1 + crecimiento). Las existencias no varían:
-- se compra el coste teórico de lo vendido más las mermas. La tarjeta se queda su comisión.
create or replace function erp.budget_engine_retail(p_model uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; h jsonb; f jsonb; g erp.goods_families; m int; n int; i int; v_sort int := 0; v_base numeric; v_sales numeric; v_cost numeric; v_shrink numeric;
  v_tax numeric; v_rate numeric; v_margin numeric; v_days int; v_name text; v_dates jsonb; v_card numeric[] := array_fill(0::numeric, array[12]);
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  v_dates := case when jsonb_array_length(coalesce(h->'invoice_days', '[]')) = 0 then '[15]'::jsonb else h->'invoice_days' end; n := jsonb_array_length(v_dates);
  for f in select * from jsonb_array_elements(h->'families') loop
    v_sort := v_sort + 1; g := null;
    select * into g from erp.goods_families where company_id = b.company_id and code = f->>'code';
    if g.id is null and (f->'sales' is null or f->'margin' is null) then raise exception 'Family % does not exist: write its sales and its margin', f->>'code'; end if;
    v_margin := coalesce((f->>'margin')::numeric, g.target_margin);
    v_rate := coalesce((f->>'tax')::numeric, (select rate_pct from erp.tax_codes where code = g.tax_code), 0);
    v_days := coalesce((f->>'days')::int, g.payment_days, 30); v_name := coalesce(f->>'name', g.name, f->>'code');
    for m in 1..12 loop
      if f->'sales' is not null then v_base := erp.budget_at(f->'sales', m);
      else select coalesce(sum(l.base), 0) into v_base from erp.daily_sales_lines l join erp.daily_sales s on s.id = l.daily_sales_id
           where l.family_id = g.id and s.sale_date between make_date(b.year - 1, m, 1) and (make_date(b.year - 1, m, 1) + interval '1 month')::date - 1; end if;
      v_sales := round(v_base * (1 + erp.budget_at(coalesce(f->'growth', h->'growth'), m) / 100), 2);
      continue when v_sales = 0;
      v_tax := round(v_sales * v_rate / 100, 2); v_card[m] := v_card[m] + v_sales + v_tax;
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, cash_date, cash_concept)
      values (b.id, b.company_id, m, 'income', 'sales', v_name, coalesce(f->>'name_en', g.name_en), v_sort, v_sales, v_tax, 'collection', 'customers', erp.budget_due(b.year, m, 15, 0), 'sales');
      v_cost := erp.goods_theoretical_cost(v_sales, v_margin); v_shrink := round(v_sales * erp.budget_at(f->'shrinkage', m) / 100, 2);
      for i in 1..n loop
        insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, cash_date, cash_concept)
        select b.id, b.company_id, m, 'variable', q.c, v_name, coalesce(f->>'name_en', g.name_en), v_sort, erp.budget_part(q.v, i, n),
               erp.budget_part(round(q.v * v_rate / 100, 2), i, n), 'payment', 'suppliers', erp.budget_due(b.year, m, (v_dates->>(i - 1))::int, v_days), 'purchases_other'
        from (values ('cost_of_sales', v_cost), ('shrinkage', v_shrink)) q(c, v) where q.v <> 0;
      end loop;
    end loop;
  end loop;
  insert into erp.budget_model_lines (model_id, company_id, month, section, concept, sort, amount, flow, party, cash_date, cash_concept)
  select b.id, b.company_id, q.m, 'variable', 'card_fee', 90, q.v, 'payment', 'creditors', erp.budget_due(b.year, q.m, 15, 0), 'services'
  from (select x.m, round(v_card[x.m] * erp.budget_at(h->'card_share', x.m) / 100 * erp.budget_at(h->'card_fee', x.m) / 100, 2) as v from generate_series(1, 12) x(m)) q where q.v <> 0;
end $$;
revoke all on function erp.budget_engine_retail(uuid) from public, anon, authenticated;

-- TIENDA ONLINE. Pedidos de cada canal = los del mismo mes del año anterior × (1 + crecimiento). Lo que se espera que
-- vuelva se resta en el mes de la venta y se devuelve al mes siguiente; la mercancía que volverá y se puede vender baja
-- el coste y, cuando llega, la compra. La comisión del canal es un % de lo que cobra (own) o del producto (marketplace).
create or replace function erp.budget_engine_online(p_model uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; h jsonb; c jsonb; g erp.goods_families; m int; v_sort int := 0; v_orders numeric; v_taxed numeric; v_price numeric; v_cost numeric; v_rate numeric;
  v_prod numeric; v_ship numeric; v_tax numeric; v_ret numeric; v_right numeric; v_ret0 numeric; v_right0 numeric; v_buy numeric; v_fee numeric; v_name text; v_en text; v_rt numeric;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  for c in select * from jsonb_array_elements(h->'channels') loop
    v_sort := v_sort + 1; g := null;
    select * into g from erp.goods_families where company_id = b.company_id and code = c->>'code';
    v_name := coalesce(c->>'name', g.name, c->>'code'); v_en := coalesce(c->>'name_en', g.name_en); v_rt := coalesce((c->>'returns_taxed')::numeric, 0);
    -- lo que vuelve en enero es lo que se esperaba al cierre del año anterior
    select r.expected, r.right_target into v_ret0, v_right0 from erp.return_months r where r.family_id = g.id and r.year = b.year - 1 and r.month = 12;
    v_ret0 := coalesce(v_ret0, 0); v_right0 := coalesce(v_right0, 0);
    for m in 1..12 loop
      v_price := erp.budget_at(h->'price', m); v_cost := erp.budget_at(h->'cost', m); v_rate := erp.budget_at(h->'tax', m, 0);
      if c->'orders' is not null then v_orders := erp.budget_at(c->'orders', m);
      else select coalesce(sum(l.orders), 0) into v_orders from erp.daily_sales_lines l join erp.daily_sales s on s.id = l.daily_sales_id
           where l.family_id = g.id and s.sale_date between make_date(b.year - 1, m, 1) and (make_date(b.year - 1, m, 1) + interval '1 month')::date - 1; end if;
      v_orders := round(v_orders * (1 + erp.budget_at(c->'growth', m) / 100), 0);
      v_taxed := round(v_orders * erp.budget_at(c->'taxed', m) / 100, 0);
      v_prod := round(v_orders * v_price, 2); v_ship := round((v_orders - v_taxed) * erp.budget_at(c->'shipping', m), 2);
      v_tax := round(v_taxed * v_price * v_rate / 100, 2); v_ret := round(v_prod * erp.budget_at(c->'returns', m) / 100, 2);
      v_right := case when v_price = 0 then 0 else round(v_ret * v_cost / v_price * erp.budget_at(h->'resale', m) / 100, 2) end;
      v_fee := case when c->>'kind' = 'marketplace' then round(v_prod * erp.budget_at(c->'fee_pct', m) / 100, 2)
                    else round((v_prod + v_ship + v_tax) * erp.budget_at(c->'fee_pct', m) / 100, 2) end + round(v_orders * erp.budget_at(c->'fee_fixed', m), 2);
      v_buy := round(v_orders * v_cost, 2) - v_right0;
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, item, cash_date, cash_concept)
      select b.id, b.company_id, m, q.sec, q.con, v_name, v_en, v_sort, q.v, q.t, q.fl, q.pa, q.it, case when q.fl <> 'none' then erp.budget_due(b.year, m, q.d, q.n) end, q.cc
      from (values
        ('income',   'orders',        v_prod,  v_tax, 'collection', 'customers', null,               15, 0, 'sales'),
        ('income',   'returns',       -v_ret,  0,     'none',       null,        'refund_liability', 1,  0, null),
        ('income',   'shipping',      v_ship,  0,     'collection', 'customers', null,               15, 0, 'sales'),
        ('variable', 'cost_of_sales', v_buy,   round(v_buy * v_rate / 100, 2), 'payment', 'suppliers', null, coalesce((h->>'purchase_day')::int, 15), coalesce((h->>'purchase_days')::int, 30), 'purchases_other'),
        ('variable', 'cost_of_sales', v_right0 - v_right, 0, 'none',  null,      'stock',            1,  0, null),
        ('variable', case when c->>'kind' = 'marketplace' then 'marketplace_fee' else 'gateway_fee' end, v_fee, 0, 'payment', 'creditors', null, 15, 0, 'services'),
        ('variable', 'shipping_cost', round(v_orders * erp.budget_at(h->'ship_cost', m), 2), round(v_taxed * erp.budget_at(h->'ship_taxed', m) * v_rate / 100, 2), 'payment', 'creditors', null, 31, 0, 'services'),
        -- la devolución del dinero de lo que vuelve, con su IGIC
        ('balance',  'refunds',       v_ret0,  round(v_ret0 * v_rt / 100 * v_rate / 100, 2), 'payment', 'customers', 'refund_liability', 15, 0, 'refunds')
      ) q(sec, con, v, t, fl, pa, it, d, n, cc) where q.v <> 0;
      v_ret0 := v_ret; v_right0 := v_right;
    end loop;
  end loop;
end $$;
revoke all on function erp.budget_engine_online(uuid) from public, anon, authenticated;

-- HOTEL. Noches ocupadas = habitaciones × días × ocupación. Una parte la cobra a plazo el turoperador (factura de fin de
-- mes); el resto, en el mes, descontado el depósito que ya se cobró el mes anterior. La cocina compra lo que gasta.
create or replace function erp.budget_engine_hotel(p_model uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; h jsonb; m int; v_rooms numeric; v_days int; v_nights numeric; v_room numeric; v_fb numeric; v_rate numeric; v_credit numeric; v_dep numeric; v_dep0 numeric; v_food numeric;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  select -coalesce(sum(amount), 0) into v_dep0 from erp.budget_opening(b.company_id, b.year) where item = 'deposits';
  for m in 1..12 loop
    v_rooms := coalesce((h->>'rooms')::numeric, (select f.rooms from erp.business_facts f where f.company_id = b.company_id and f.rooms > 0
                 and (f.year, f.month) <= (b.year, m) order by f.year desc, f.month desc limit 1),
                 (select f.rooms from erp.business_facts f where f.company_id = b.company_id and f.rooms > 0 order by f.year, f.month limit 1));
    v_days := extract(day from make_date(b.year, m, 1) + interval '1 month' - interval '1 day')::int;
    v_nights := round(v_rooms * v_days * erp.budget_at(h->'occupancy', m) / 100, 0);
    v_room := round(v_nights * erp.budget_at(h->'adr', m), 2); v_fb := round(v_nights * erp.budget_at(h->'fb', m), 2);
    v_rate := erp.budget_at(h->'tax', m); v_credit := erp.budget_at(h->'credit_share', m); v_dep := erp.budget_at(h->'deposits', m);
    v_food := round(v_fb * erp.budget_at(h->'fb_cost', m) / 100, 2);
    insert into erp.budget_model_lines (model_id, company_id, month, section, concept, sort, amount, tax, flow, party, item, cash_date, cash_concept)
    select b.id, b.company_id, m, q.sec, q.con, q.s, q.v, round(q.v * q.r / 100, 2), q.fl, q.pa, q.it, erp.budget_due(b.year, m, q.d, q.n), q.cc
    from (select x.con, x.s, x.v, round(x.v * v_credit / 100, 2) as cr from (values ('rooms', 1, v_room), ('food_beverage', 2, v_fb)) x(con, s, v)) z
    cross join lateral (values
      ('income', z.con, z.s, z.cr,       v_rate, 'collection', 'customers', null::text, 31, coalesce((h->>'credit_days')::int, 60), 'sales'),
      ('income', z.con, z.s, z.v - z.cr, v_rate, 'collection', 'customers', null,       15, 0, 'sales')) q(sec, con, s, v, r, fl, pa, it, d, n, cc)
    where q.v <> 0
    union all
    select b.id, b.company_id, m, q.sec, q.con, q.s, q.v, round(q.v * q.r / 100, 2), q.fl, q.pa, q.it, erp.budget_due(b.year, m, q.d, q.n), q.cc
    from (values
      ('variable', 'food_cost',  1, v_food, erp.budget_at(h->'food_tax', m), 'payment', 'suppliers', null, coalesce((h->>'food_day')::int, 15), coalesce((h->>'food_days')::int, 30), 'purchases_other'),
      ('variable', 'commission', 2, round(v_room * erp.budget_at(h->'commission', m) / 100, 2), v_rate, 'payment', 'creditors', null, 31, 0, 'services'),
      ('variable', 'amenities',  3, round(v_nights * erp.budget_at(h->'amenities', m), 2), v_rate, 'payment', 'creditors', null, 31, 0, 'services'),
      -- los depósitos: se descuentan los del mes anterior y entran los del siguiente
      ('balance',  'deposits',   1, -v_dep0, v_rate, 'collection', 'customers', 'deposits', 15, 0, 'sales'),
      ('balance',  'deposits',   2, v_dep,   v_rate, 'collection', 'customers', 'deposits', 15, 0, 'sales')) q(sec, con, s, v, r, fl, pa, it, d, n, cc)
    where q.v <> 0;
    v_dep0 := v_dep;
  end loop;
end $$;
revoke all on function erp.budget_engine_hotel(uuid) from public, anon, authenticated;

-- SERVICIOS. Las igualas salen de las facturas periódicas de cada trabajo que están vivas en el mes, con su subida; o de
-- un número de clientes y una cuota. Más las horas facturables × tarifa × realización. Los suplidos entran y salen.
create or replace function erp.budget_engine_services(p_model uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; h jsonb; m int; v_out numeric; v_inc numeric;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, cash_date, cash_concept)
  select b.id, b.company_id, q.m, 'income', 'fees', q.name, q.name_en, q.sort, q.v, q.t, 'collection', 'customers', erp.budget_due(b.year, q.m, 1, coalesce((h->>'fee_days')::int, 30)), 'sales'
  from (
    select g.m, coalesce(f.v->>'name', j.name, 'Cuotas') as name, f.v->>'name_en' as name_en, coalesce(min(f.n), 50)::int as sort,
           sum(round(r.amount * (1 + erp.budget_at(f.v->'growth', g.m) / 100), 2)) as v,
           sum(round(round(r.amount * (1 + erp.budget_at(f.v->'growth', g.m) / 100), 2) * coalesce(tc.rate_pct, 0) / 100, 2)) as t
    from generate_series(1, 12) g(m)
    join erp.recurring_invoices r on r.company_id = b.company_id and r.start_date < (make_date(b.year, g.m, 1) + interval '1 month')::date and (r.end_date is null or r.end_date >= make_date(b.year, g.m, 1))
    left join erp.service_jobs j on j.id = r.job_id
    left join erp.tax_codes tc on tc.code = r.tax_code
    left join lateral (select x.v, x.n from jsonb_array_elements(coalesce(h->'fees', '[]')) with ordinality x(v, n) where x.v->>'code' = j.code and x.v->'count' is null limit 1) f on true
    group by g.m, 2, 3
    union all
    select g.m, coalesce(x.v->>'name', x.v->>'code'), x.v->>'name_en', x.n::int, round(erp.budget_at(x.v->'count', g.m) * erp.budget_at(x.v->'fee', g.m), 2),
           round(erp.budget_at(x.v->'count', g.m) * erp.budget_at(x.v->'fee', g.m) * erp.budget_at(h->'tax', g.m) / 100, 2)
    from generate_series(1, 12) g(m), jsonb_array_elements(coalesce(h->'fees', '[]')) with ordinality x(v, n) where x.v->'count' is not null) q where q.v <> 0;
  for m in 1..12 loop
    v_inc := round(erp.budget_at(h->'hours', m) * erp.budget_at(h->'rate', m) * erp.budget_at(h->'realization', m, 100) / 100, 2);
    if v_inc <> 0 then
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, sort, amount, tax, flow, party, cash_date, cash_concept)
      values (b.id, b.company_id, m, 'income', 'hours', 90, v_inc, round(v_inc * erp.budget_at(h->'tax', m) / 100, 2), 'collection', 'customers', erp.budget_due(b.year, m, 31, coalesce((h->>'hour_days')::int, 30)), 'sales');
    end if;
    v_out := erp.budget_at(h->'outlays', m);
    if v_out <> 0 then
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, amount, flow, party, item, cash_date, cash_concept)
      values (b.id, b.company_id, m, 'balance', 'outlays', v_out, 'payment', 'creditors', 'outlays', erp.budget_due(b.year, m, 15, 0), 'outlays'),
             (b.id, b.company_id, m, 'balance', 'outlays', v_out, 'collection', 'customers', 'outlays', erp.budget_due(b.year, m, 15, coalesce((h->>'outlay_days')::int, 30)), 'outlays');
    end if;
  end loop;
end $$;
revoke all on function erp.budget_engine_services(uuid) from public, anon, authenticated;

-- OBRA. De cada contrato abierto, lo que falta (precio, coste, certificación y provisión según su último fin de mes) se
-- reparte por igual hasta su fecha de fin. Los contratos nuevos, entre sus dos meses. El ingreso va por el avance; se
-- cobra lo certificado, menos la retención de garantía, que vence más tarde.
create or replace function erp.budget_engine_construction(p_model uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; h jsonb; r record; m int; k int; v_inc numeric; v_cost numeric; v_cert numeric; v_prov numeric; v_mat numeric; v_sub numeric; v_sort int := 0;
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
end $$;
revoke all on function erp.budget_engine_construction(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 6) Lo común: costes fijos, impuesto sobre sociedades y líneas de caja
-- ---------------------------------------------------------------------
create or replace function erp.budget_model_fill(p_model uuid)
returns int language plpgsql security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; h jsonb; o jsonb; v_result numeric; v_credit numeric; q int; v_due numeric; n int; v_id uuid; v_ss numeric; v_wk numeric; v_ir numeric;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  perform erp.budget_check_assumptions(b.engine, h);
  perform erp.budget_check_engine(b.company_id, b.year, b.engine, h);
  delete from erp.budget_model_lines where model_id = b.id;
  delete from erp.budget_cash_lines where model_id = b.id;
  -- La fábrica: el presupuesto por cajas de la v0.85.0, tal cual
  if b.engine = 'factory' then
    select id into v_id from erp.budgets where company_id = b.company_id and year = b.year;
    update erp.budget_models set built_at = now() where id = b.id;
    return erp.budget_cash_build(v_id);
  end if;

  if b.engine = 'retail' then perform erp.budget_engine_retail(b.id);
  elsif b.engine = 'online' then perform erp.budget_engine_online(b.id);
  elsif b.engine = 'hotel' then perform erp.budget_engine_hotel(b.id);
  elsif b.engine = 'services' then perform erp.budget_engine_services(b.id);
  else perform erp.budget_engine_construction(b.id); end if;
  if not exists (select 1 from erp.budget_model_lines where model_id = b.id and section = 'income' and amount > 0) then
    raise exception 'The budget has no income: there is no data from % and the assumptions do not give any', b.year - 1; end if;

  -- Los costes fijos: al mes, al día o al año, con su subida. La amortización no sale de caja.
  insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, withholding, flow, party, item, cash_date, cash_concept, below)
  select b.id, b.company_id, x.m, 'fixed', x.kind, x.name, x.name_en, 100 + x.n, x.v, case when x.kind = 'cost' then round(x.v * x.tax / 100, 2) else 0 end,
         case when x.kind = 'cost' then round(x.v * x.wh / 100, 2) else 0 end,
         case x.kind when 'cost' then 'payment' when 'payroll' then 'payroll' else 'none' end,
         case when x.kind = 'cost' then case when x.days > 0 then 'suppliers' else 'creditors' end end, case when x.kind = 'depreciation' then 'fixed_assets' end,
         case when x.kind = 'cost' then erp.budget_due(b.year, x.m, 31, x.days) end, case when x.kind = 'cost' then case when x.days > 0 then 'purchases_other' else 'services' end end, x.below
  from (
    select g.m, f.n::int as n, coalesce(f.v->>'kind', 'cost') as kind, btrim(f.v->>'name') as name, f.v->>'name_en' as name_en, erp.budget_at(f.v->'tax', g.m) as tax, erp.budget_at(f.v->'withholding', g.m) as wh,
           coalesce((f.v->>'days')::int, 0) as days, coalesce((f.v->>'below')::boolean, false) as below,
           case coalesce(f.v->>'per', 'month')
             when 'year' then erp.budget_part(round(erp.budget_at(f.v->'amount', 1) * (1 + erp.budget_at(f.v->'growth', 1) / 100), 2), g.m, 12)
             when 'day' then round(erp.budget_at(f.v->'amount', g.m) * extract(day from make_date(b.year, g.m, 1) + interval '1 month' - interval '1 day') * (1 + erp.budget_at(f.v->'growth', g.m) / 100), 2)
             else round(erp.budget_at(f.v->'amount', g.m) * (1 + erp.budget_at(f.v->'growth', g.m) / 100), 2) end as v
    from generate_series(1, 12) g(m), jsonb_array_elements(coalesce(h->'fixed', '[]')) with ordinality f(v, n)) x where x.v <> 0;

  -- El impuesto sobre sociedades del año, si hay beneficio: queda como deuda (se paga en julio del año siguiente)
  select sum(case when section = 'income' then amount else -amount end) into v_result from erp.budget_model_lines where model_id = b.id and section in ('income', 'variable', 'fixed');
  insert into erp.budget_model_lines (model_id, company_id, month, section, concept, sort, amount, flow, item)
  select b.id, b.company_id, 12, 'tax', 'corporate_tax', 999, round(v_result * erp.budget_at(h->'tax_rate', 12, 25) / 100, 2), 'none', 'corporate_tax'
  where round(v_result * erp.budget_at(h->'tax_rate', 12, 25) / 100, 2) > 0;

  -- Las líneas de caja de lo que se cobra y se paga: el importe y su impuesto (477 o 472), en la misma fecha. Lo que se
  -- compensa en la misma fecha y fila (un depósito, una retención de garantía) va neto.
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, z.month, z.concept, z.account, abs(z.v), z.cash_date, case when z.v >= 0 then 'collection' else 'payment' end, z.party
  from (
    select l.month, l.cash_concept as concept, x.account, l.cash_date, l.party, sum(case when l.flow = 'collection' then x.v else -x.v end) as v
    from erp.budget_model_lines l
    cross join lateral (values (case l.party when 'customers' then '430' when 'suppliers' then '400' else '410' end, l.amount - l.withholding),
                               (case when l.party = 'customers' then '477' else '472' end, l.tax)) x(account, v)
    where l.model_id = b.id and l.flow in ('collection', 'payment') and x.v <> 0
    group by 1, 2, 3, 4, 5) z where z.v <> 0;

  -- La nómina: del coste sale la Seguridad Social de la empresa; del bruto, la del trabajador y el IRPF; el resto, el neto
  v_ss := coalesce((h#>>'{payroll,ss_share}')::numeric, 24); v_wk := coalesce((h#>>'{payroll,worker}')::numeric, 6.35); v_ir := coalesce((h#>>'{payroll,irpf}')::numeric, 15);
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, g.month, y.concept, y.account, y.v, erp.budget_cash_date(b.year, g.month, y.rule, null, 20), 'payment', y.party
  from (select l.month, sum(l.amount) as total, round(sum(l.amount) * v_ss / 100, 2) as ss from erp.budget_model_lines l where l.model_id = b.id and l.flow = 'payroll' group by l.month) g
  cross join lateral (select g.total - g.ss as gross, round((g.total - g.ss) * v_wk / 100, 2) as worker, round((g.total - g.ss) * v_ir / 100, 2) as irpf) p
  cross join lateral (values ('payroll_net', '465', p.gross - p.worker - p.irpf, 'month_end', 'staff'), ('ss_employer', '476', g.ss, 'next_month', 'social_security'),
                             ('ss_worker', '476', p.worker, 'next_month', 'social_security'), ('irpf', '4751', p.irpf, 'quarter', 'tax_irpf')) y(concept, account, v, rule, party)
  where y.v <> 0;
  -- La retención del alquiler, con el IRPF del trimestre
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, l.month, 'irpf', '4751', sum(l.withholding), erp.budget_cash_date(b.year, l.month, 'quarter', null, 20), 'payment', 'tax_irpf'
  from erp.budget_model_lines l where l.model_id = b.id and l.withholding <> 0 group by l.month;

  -- Lo que venía del año anterior: facturas abiertas en su vencimiento, impuestos y Seguridad Social en su plazo. Lo que
  -- no tiene fecha (o ya está deteriorado) se queda en el balance.
  select coalesce(jsonb_object_agg(item, amount), '{}') into o from erp.budget_opening(b.company_id, b.year);
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, 0, case when i.invoice_type = 'sale' then 'sales' when i.partner_account_no like '40%' then 'purchases_other' else 'services' end,
         case when i.invoice_type = 'sale' then '430' when i.partner_account_no like '40%' then '400' else '410' end, sum(i.pending), greatest(i.due_date, make_date(b.year, 1, 1)),
         case when i.invoice_type = 'sale' then 'collection' else 'payment' end,
         case when i.invoice_type = 'sale' then 'customers' when i.partner_account_no like '40%' then 'suppliers' else 'creditors' end
  from erp.open_items(b.company_id, make_date(b.year - 1, 12, 31)) i
  where i.pending > 0 and not exists (select 1 from erp.receivable_impairments d where d.invoice_id = i.invoice_id)
  group by i.invoice_type, 4, 5, 9, 7;
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, 0, x.concept, x.account, -(o->>x.party)::numeric, x.d, 'payment', x.party
  from (values ('payroll_net', '465', 'staff', make_date(b.year, 1, 31)), ('ss_employer', '476', 'social_security', make_date(b.year, 1, 31)),
               ('irpf', '4751', 'tax_irpf', make_date(b.year, 1, 20)), ('igic', '4750', 'tax_igic', make_date(b.year, 1, 20)), ('corporate_tax', '4752', 'corporate_tax', make_date(b.year, 7, 25))) x(concept, account, party, d)
  where (o->>x.party)::numeric < 0;
  -- Las retenciones de garantía que vencen este año
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, 0, 'retentions', case r.side when 'sale' then '430' else '400' end, sum(r.amount - r.released), greatest(r.due_date, make_date(b.year, 1, 1)),
         case r.side when 'sale' then 'collection' else 'payment' end, case r.side when 'sale' then 'retentions_in' else 'retentions_out' end
  from erp.retentions r where r.company_id = b.company_id and r.posting_date < make_date(b.year, 1, 1) and r.due_date <= make_date(b.year, 12, 31)
  group by r.side, r.due_date having sum(r.amount - r.released) > 0;

  -- El IGIC de cada trimestre: repercutido − soportado, menos lo que quedó a compensar
  v_credit := greatest(coalesce((o->>'tax_igic')::numeric, 0), 0);
  for q in 1..4 loop
    select coalesce(sum(case l.flow when 'collection' then l.tax else -l.tax end), 0) into v_due
    from erp.budget_model_lines l where l.model_id = b.id and l.month between q * 3 - 2 and q * 3;
    v_due := v_due - v_credit; v_credit := greatest(-v_due, 0);
    if v_due > 0 then
      insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
      values (b.id, b.company_id, q * 3, 'igic', '4750', v_due, erp.budget_cash_date(b.year, q * 3, 'quarter', null, 20), 'payment', 'tax_igic');
    end if;
  end loop;

  update erp.budget_models set built_at = now() where id = b.id;
  select count(*) into n from erp.budget_cash_lines where model_id = b.id;
  return n;
end $$;
revoke all on function erp.budget_model_fill(uuid) from public, anon, authenticated;

-- Volver a calcular un modelo con los datos reales de hoy
create or replace function erp.budget_build(p_model uuid)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare b erp.budget_models; n int;
begin
  select * into b from erp.budget_models where id = p_model;
  if not found or not erp.can_write(b.company_id) then raise exception 'No permission to write in this company'; end if;
  n := erp.budget_model_fill(b.id);
  return jsonb_build_object('model_id', b.id, 'year', b.year, 'engine', b.engine, 'cash_lines', n,
    'lines', (select count(*) from erp.budget_model_lines where model_id = b.id));
end $$;
revoke all on function erp.budget_build(uuid) from public, anon;
grant execute on function erp.budget_build(uuid) to authenticated;

-- Guardar el presupuesto de un año y calcularlo: {company_id, year, engine, assumptions}. Uno por empresa y año.
create or replace function erp.save_budget_model(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_engine text := p->>'engine'; h jsonb := coalesce(p->'assumptions', '{}'); v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_year not between 2000 and 2100 then raise exception 'Choose the year'; end if;
  if v_engine is null or v_engine not in ('factory', 'retail', 'online', 'hotel', 'services', 'construction') then raise exception 'Unknown budget engine: %', coalesce(v_engine, '—'); end if;
  perform erp.budget_check_assumptions(v_engine, h);
  insert into erp.budget_models (company_id, year, engine, assumptions) values (v_company, v_year, v_engine, h)
  on conflict (company_id, year) do update set engine = excluded.engine, assumptions = excluded.assumptions, updated_at = now() returning id into v_id;
  return erp.budget_build(v_id);
end $$;
revoke all on function erp.save_budget_model(jsonb) from public, anon;
grant execute on function erp.save_budget_model(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 7) El balance previsto
-- ---------------------------------------------------------------------
-- Las partidas a una fecha (interna): saldo de partida + lo devengado − lo cobrado + lo pagado. Deudor en positivo.
create or replace function erp.budget_items_at(p_model uuid, p_date date)
returns table (item text, amount numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with b as (select * from erp.budget_models where id = p_model),
  h as (select coalesce((b.assumptions#>>'{payroll,ss_share}')::numeric, 24) as p_ss, coalesce((b.assumptions#>>'{payroll,worker}')::numeric, 6.35) as p_wk, coalesce((b.assumptions#>>'{payroll,irpf}')::numeric, 15) as p_ir from b),
  l as (select l.* from erp.budget_model_lines l, b where l.model_id = b.id and (make_date(b.year, l.month, 1) + interval '1 month')::date - 1 <= p_date),
  pay as (select l.month, sum(l.amount) as total, round(sum(l.amount) * (select p_ss from h) / 100, 2) as ss from l where l.flow = 'payroll' group by l.month),
  split as (select total, ss, round((total - ss) * h.p_wk / 100, 2) as wk, round((total - ss) * h.p_ir / 100, 2) as ir from pay, h),
  c as (select c.* from erp.budget_cash_lines c where c.model_id = p_model and c.cash_date <= p_date),
  m as (
    select o.item, o.amount as v from b, erp.budget_opening(b.company_id, b.year) o
    -- lo que se cobra o se paga pasa por el tercero, con su impuesto
    union all select l.party, case l.flow when 'collection' then l.amount + l.tax else -(l.amount + l.tax - l.withholding) end from l where l.flow in ('collection', 'payment')
    union all select 'tax_igic', case l.flow when 'collection' then -l.tax else l.tax end from l where l.flow in ('collection', 'payment')
    union all select 'tax_irpf', -l.withholding from l
    -- la partida que se mueve: contrapartida de un movimiento de balance, o de un ingreso o gasto que no se cobra ni se paga
    union all select l.item, case l.flow when 'collection' then -l.amount when 'payment' then l.amount else case when l.section = 'income' then l.amount else -l.amount end end from l where l.item is not null
    union all select x.item, -x.v from split cross join lateral (values ('staff', total - ss - wk - ir), ('social_security', ss + wk), ('tax_irpf', ir)) x(item, v)
    union all select c.party, case c.kind when 'collection' then -c.amount else c.amount end from c
    union all select 'cash', case c.kind when 'collection' then c.amount else -c.amount end from c)
  select m.item, sum(m.v) from m group by m.item;
$$;
revoke all on function erp.budget_items_at(uuid, date) from public, anon, authenticated;

create or replace function erp.budget_balance(p_model uuid, p_date date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; v_date date; it jsonb; op jsonb; v_cash numeric; v_equity0 numeric; v_result numeric; v_tax numeric; v_assets numeric; v_liab numeric; v_a jsonb; v_l jsonb; v_net numeric;
begin
  select * into b from erp.budget_models where id = p_model;
  if not found or not erp.can_read(b.company_id) then raise exception 'Budget not found (or no permission)'; end if;
  if b.engine = 'factory' then
    return erp.budget_working_capital((select id from erp.budgets where company_id = b.company_id and year = b.year), p_date) || jsonb_build_object('engine', 'factory'); end if;
  v_date := (date_trunc('month', coalesce(p_date, make_date(b.year, 12, 31))) + interval '1 month')::date - 1;
  if extract(year from v_date) <> b.year then raise exception 'Choose a month of % (the budget year)', b.year; end if;
  select coalesce(jsonb_object_agg(item, amount), '{}') into op from erp.budget_opening(b.company_id, b.year);
  select coalesce(jsonb_object_agg(item, amount), '{}') into it from erp.budget_items_at(b.id, v_date);
  select coalesce(sum(case when section = 'income' then amount when section in ('variable', 'fixed') then -amount end), 0), coalesce(sum(amount) filter (where section = 'tax'), 0) into v_result, v_tax
  from erp.budget_model_lines where model_id = b.id and month <= extract(month from v_date);
  v_cash := coalesce((it->>'cash')::numeric, 0); v_equity0 := -coalesce((op->>'equity')::numeric, 0);
  -- cada partida, a su lado: saldo deudor en el activo, acreedor en el pasivo; la tesorería negativa es una deuda. Una partida
  -- que cambia de signo en el año (Hacienda, por ejemplo) sale en los dos lados: en uno con lo de partida, en el otro con lo previsto
  select coalesce(jsonb_agg(jsonb_build_object('item', x.item, 'amount', greatest(x.v, 0), 'opening', greatest(x.v0, 0)) order by x.o) filter (where x.v > 0 or x.v0 > 0), '[]'),
         coalesce(jsonb_agg(jsonb_build_object('item', case when x.item = 'cash' then 'financing_need' else x.item end, 'amount', greatest(-x.v, 0), 'opening', greatest(-x.v0, 0)) order by x.o) filter (where x.v < 0 or x.v0 < 0), '[]'),
         coalesce(sum(x.v) filter (where x.v > 0), 0), coalesce(-sum(x.v) filter (where x.v < 0), 0)
  into v_a, v_l, v_assets, v_liab
  from (select k.item, k.o, coalesce((it->>k.item)::numeric, 0) as v, coalesce((op->>k.item)::numeric, 0) as v0
        from unnest(array['fixed_assets', 'retentions_in', 'stock', 'contracts', 'customers', 'outlays', 'corporate_tax', 'tax_igic', 'cash', 'loans', 'retentions_out', 'provision', 'suppliers', 'creditors', 'staff',
                          'social_security', 'tax_irpf', 'refund_liability', 'deposits', 'other']) with ordinality k(item, o)) x;
  v_net := v_assets - v_liab;
  return jsonb_build_object('model_id', b.id, 'year', b.year, 'engine', b.engine, 'date', v_date, 'assets', v_a, 'liabilities', v_l,
    'equity', jsonb_build_object('opening', v_equity0, 'result', v_result - v_tax, 'total', v_equity0 + v_result - v_tax),
    'result', jsonb_build_object('before_tax', v_result, 'tax', v_tax, 'after_tax', v_result - v_tax),
    'total_assets', v_assets, 'total_liabilities', v_liab, 'financing_need', greatest(-v_cash, 0), 'cash', greatest(v_cash, 0),
    'checks', jsonb_build_object(
      'opening', (select coalesce(sum(value::numeric), 0) from jsonb_each_text(op)),        -- el balance de partida cuadra
      'balance', v_assets - v_liab - (v_equity0 + v_result - v_tax),                          -- activo − pasivo − patrimonio neto
      'result', (v_net - v_equity0) - (v_result - v_tax)));                                   -- lo que crece el patrimonio − el resultado del presupuesto
end $$;
revoke all on function erp.budget_balance(uuid, date) from public, anon;
grant execute on function erp.budget_balance(uuid, date) to authenticated;

-- ---------------------------------------------------------------------
-- 8) Lo que lee la web
-- ---------------------------------------------------------------------
-- La tesorería mes a mes (interna), con la misma forma que erp.budget_cash para reutilizar su gráfico
create or replace function erp.budget_model_cash(p_model uuid)
returns jsonb language sql stable security definer set search_path = erp, public set jit = off as $$
  with b as (select * from erp.budget_models where id = p_model),
  o as (select coalesce(sum(x.amount), 0) as cash from b, erp.budget_opening(b.company_id, b.year) x where x.item = 'cash'),
  f as (select extract(month from c.cash_date)::int as m, case when erp.budget_cash_row(c.concept) in ('corporate_tax', 'retentions', 'refunds', 'outlays') then c.concept
                 else erp.budget_cash_row(c.concept) end as row, c.kind, c.concept, c.accrual_month, c.amount
        from erp.budget_cash_lines c, b where c.model_id = b.id and c.cash_date between make_date(b.year, 1, 1) and make_date(b.year, 12, 31)),
  t as (select g.m, coalesce(sum(f.amount) filter (where f.kind = 'collection'), 0) as cin, coalesce(sum(f.amount) filter (where f.kind = 'payment'), 0) as cout
        from generate_series(1, 12) g(m) left join f on f.m = g.m group by g.m),
  r as (select t.*, (select cash from o) + sum(t.cin - t.cout) over (order by t.m) as final from t),
  low as (select m, final from r order by final, m limit 1)
  select jsonb_build_object('opening', (select cash from o),
    'months', jsonb_agg(jsonb_build_object('year', (select year from b), 'month', r.m, 'opening', r.final - r.cin + r.cout, 'collections', r.cin, 'payments', r.cout,
      'balance', r.cin - r.cout, 'final', r.final, 'cash', greatest(r.final, 0), 'financing_need', greatest(-r.final, 0), 'lowest', r.m = (select m from low),
      'in', coalesce((select jsonb_object_agg(x.row, x.v) from (select f.row, sum(f.amount) as v from f where f.m = r.m and f.kind = 'collection' group by f.row) x), '{}'),
      'out', coalesce((select jsonb_object_agg(x.row, x.v) from (select f.row, sum(f.amount) as v from f where f.m = r.m and f.kind = 'payment' group by f.row) x), '{}'),
      'taxes', coalesce((select jsonb_agg(jsonb_build_object('kind', x.concept, 'quarter', x.q, 'amount', x.v) order by x.concept)
                         from (select f.concept, case when min(f.accrual_month) = 0 then 4 else (min(f.accrual_month) - 1) / 3 + 1 end as q, sum(f.amount) as v from f
                               where f.m = r.m and f.concept in ('igic', 'irpf') group by f.concept) x), '[]')) order by r.m),
    'lowest', (select jsonb_build_object('month', m, 'amount', final) from low),
    'first_need', (select min(m) from r where final < 0), 'max_need', greatest(-(select final from low), 0),
    'final', (select final from r where m = 12)) from r;
$$;
revoke all on function erp.budget_model_cash(uuid) from public, anon, authenticated;

-- Las cifras propias de cada motor, mes a mes (interna)
create or replace function erp.budget_model_kpis(p_model uuid)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; h jsonb; v_rooms numeric; v jsonb;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  if b.engine = 'hotel' then
    select coalesce((h->>'rooms')::numeric, (select f.rooms from erp.business_facts f where f.company_id = b.company_id and f.rooms > 0 order by f.year desc, f.month desc limit 1)) into v_rooms;
    select jsonb_agg(jsonb_build_object('month', q.m, 'available', q.av, 'nights', q.ni, 'gop', q.gop, 'gop_pct', case when q.inc > 0 then round(100 * q.gop / q.inc, 2) end,
             'revpar', case when q.av > 0 then round(q.rooms / q.av, 2) end) order by q.m) into v
    from (select g.m, v_rooms * d.days as av, round(v_rooms * d.days * erp.budget_at(h->'occupancy', g.m) / 100, 0) as ni,
                 sum(case when l.section = 'income' then l.amount else -l.amount end) filter (where not l.below) as gop,
                 sum(l.amount) filter (where l.section = 'income') as inc, sum(l.amount) filter (where l.concept = 'rooms') as rooms
          from generate_series(1, 12) g(m) cross join lateral (select extract(day from make_date(b.year, g.m, 1) + interval '1 month' - interval '1 day') as days) d
          join erp.budget_model_lines l on l.model_id = b.id and l.month = g.m and l.section in ('income', 'variable', 'fixed') group by g.m, d.days) q;
  end if;
  return coalesce(v, '[]');
end $$;
revoke all on function erp.budget_model_kpis(uuid) from public, anon, authenticated;

-- El presupuesto de un año (por defecto, el más reciente): hipótesis, PyG por meses, tesorería y balance a fin de año
create or replace function erp.budget_model_get(p_company uuid, p_year int default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare b erp.budget_models; v_years jsonb; v_rows jsonb; v_months jsonb; v_expected text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'year', year, 'engine', engine) order by year desc), '[]') into v_years from erp.budget_models where company_id = p_company;
  select case when template = 'advisory' then 'services' else template end into v_expected from erp.business_facts where company_id = p_company order by year desc, month desc limit 1;
  select * into b from erp.budget_models where company_id = p_company and (p_year is null or year = p_year) order by year desc limit 1;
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
end $$;
revoke all on function erp.budget_model_get(uuid, int) from public, anon;
grant execute on function erp.budget_model_get(uuid, int) to authenticated;

-- Unas hipótesis para empezar, con lo que la empresa ya tiene del año anterior: familias, canales, habitaciones, igualas y
-- los gastos fijos cuenta a cuenta (los que no son variables del motor). Crecimiento 0: lo escribe quien presupuesta.
create or replace function erp.budget_model_defaults(p_company uuid, p_year int, p_engine text)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare h jsonb; v_not text; v_tax numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_engine is null or p_engine not in ('factory', 'retail', 'online', 'hotel', 'services', 'construction') then raise exception 'Unknown budget engine: %', coalesce(p_engine, '—'); end if;
  if p_engine = 'factory' then return '{}'; end if;
  v_not := case p_engine when 'retail' then '^626' when 'online' then '^(623|624|626)' when 'hotel' then '^623' else '^$' end;
  v_tax := case when exists (select 1 from erp.gl_accounts where company_id = p_company and account_no ~ '^47[27]' and name ilike '%IGIC%') then 7 else 21 end;
  select jsonb_build_object('tax_rate', 25, 'payroll', jsonb_build_object('ss_share', 24, 'worker', 6.35, 'irpf', 15),
    'fixed', coalesce(jsonb_agg(jsonb_build_object('name', q.name, 'kind', q.kind, 'amount', q.v, 'per', 'year', 'growth', 0, 'tax', case when q.kind = 'cost' and q.a !~ '^(625|626|63|66)' then v_tax else 0 end) order by q.a), '[]')) into h
  from (select min(g.account_no) as a, case when g.account_no ~ '^64' then 'payroll' when g.account_no ~ '^68' then 'depreciation' else 'cost' end as kind,
               case when g.account_no ~ '^64' then 'Personal' when g.account_no ~ '^68' then 'Amortización' else g.name end as name, sum(l.debit - l.credit) as v
        from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
        where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between make_date(p_year - 1, 1, 1) and make_date(p_year - 1, 12, 31)
          and not erp.is_year_closing_entry(j.id) and g.account_no ~ '^(62|631|64|66|68)' and g.account_no !~ v_not
          and not exists (select 1 from erp.account_departments ad join erp.contracts c on c.department_id = ad.department_id where ad.gl_account_id = g.id and p_engine = 'construction')
        group by 2, 3 having sum(l.debit - l.credit) > 0) q;
  return h || case p_engine
    when 'retail' then jsonb_build_object('growth', 0, 'card_share', 65, 'card_fee', 0.4, 'invoice_days', '[15]'::jsonb, 'families',
      (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'shrinkage', 0) order by sort), '[]') from erp.goods_families where company_id = p_company))
    when 'online' then jsonb_build_object('price', 0, 'cost', 0, 'resale', 75, 'tax', v_tax, 'ship_cost', 0, 'ship_taxed', 0, 'purchase_day', 15, 'purchase_days', 30, 'channels',
      (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'kind', 'own', 'growth', 0, 'returns', 0, 'taxed', 100, 'returns_taxed', 100, 'shipping', 0, 'fee_pct', 0, 'fee_fixed', 0) order by sort), '[]') from erp.goods_families where company_id = p_company))
    when 'hotel' then jsonb_build_object('occupancy', 0, 'adr', 0, 'fb', 0, 'fb_cost', 30, 'commission', 0, 'amenities', 0, 'credit_share', 0, 'credit_days', 60, 'deposits', 0, 'tax', v_tax, 'food_tax', 3, 'food_day', 31, 'food_days', 30)
    when 'services' then jsonb_build_object('hours', 0, 'rate', 0, 'realization', 100, 'tax', v_tax, 'fee_days', 30, 'hour_days', 30, 'outlays', 0, 'outlay_days', 30, 'fees',
      (select coalesce(jsonb_agg(jsonb_build_object('code', j.code, 'name', j.name, 'growth', 0) order by j.code), '[]') from erp.service_jobs j where j.company_id = p_company and exists (select 1 from erp.recurring_invoices r where r.job_id = j.id)))
    else jsonb_build_object('collect_days', 60, 'retention', 5, 'sub_retention', 5, 'materials_day', 15, 'materials_days', 30, 'sub_day', 31, 'sub_days', 30, 'tax', v_tax, 'new_contracts', '[]'::jsonb) end;
end $$;
revoke all on function erp.budget_model_defaults(uuid, int, text) from public, anon;
grant execute on function erp.budget_model_defaults(uuid, int, text) to authenticated;

-- ---------------------------------------------------------------------
-- 9) Los cinco casos: el presupuesto de 2027 con las hipótesis del diseño (§3.1)
-- ---------------------------------------------------------------------
create or replace function erp.budget_case_assumptions(p_case text)
returns jsonb language sql immutable set search_path = erp, public as $$
  select case p_case
    when 'tajinaste_rojo' then '{
      "growth": 3, "card_share": 65, "card_fee": 0.4, "invoice_days": [1, 16], "tax_rate": 25,
      "payroll": {"ss_share": 24.242424, "worker": 6.5, "irpf": 12},
      "families": [{"code": "FRE", "shrinkage": 2.285714}, {"code": "PAN", "shrinkage": 4.285714}, {"code": "ALI", "shrinkage": 0.729167}, {"code": "BEB", "shrinkage": 0.370370}, {"code": "DRO", "shrinkage": 0.833333}],
      "fixed": [{"name": "Personal", "name_en": "Staff", "kind": "payroll", "amount": 33000, "growth": 2},
                {"name": "Alquiler del local", "name_en": "Shop rent", "amount": 7500, "growth": 2, "tax": 7, "withholding": 19},
                {"name": "Limpieza y seguridad", "name_en": "Cleaning and security", "amount": 13000, "growth": 2, "tax": 7},
                {"name": "Luz", "name_en": "Electricity", "amount": 4500, "growth": 2, "tax": 3},
                {"name": "Mantenimiento", "name_en": "Maintenance", "amount": 4000, "growth": 2, "tax": 7},
                {"name": "Publicidad", "name_en": "Advertising", "amount": 3000, "growth": 2, "tax": 7},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 3000, "growth": 0}]}'::jsonb
    when 'malpais_cosmetica' then '{
      "price": 40, "cost": 16, "resale": 75, "tax": 7, "ship_cost": 9.52, "ship_taxed": 4, "purchase_day": 2, "purchase_days": 30, "tax_rate": 25,
      "payroll": {"ss_share": 24, "worker": 6.35, "irpf": 15},
      "channels": [{"code": "WEB", "kind": "own", "growth": 5, "returns": 8, "taxed": 30, "returns_taxed": 25, "shipping": 6, "fee_pct": 1.4, "fee_fixed": 0.25},
                   {"code": "MKT", "kind": "marketplace", "growth": 5, "returns": 12, "taxed": 20, "returns_taxed": 0, "shipping": 0, "fee_pct": 15, "fee_fixed": 0}],
      "fixed": [{"name": "Publicidad de la web", "name_en": "Web advertising", "amount": 9000, "growth": 0, "tax": 7},
                {"name": "Personal", "name_en": "Staff", "kind": "payroll", "amount": 12000, "growth": 2},
                {"name": "Alquiler del almacén", "name_en": "Warehouse rent", "amount": 2000, "growth": 2, "tax": 7, "withholding": 19},
                {"name": "Programa de la tienda", "name_en": "Store software", "amount": 500, "growth": 2, "tax": 7},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 800, "growth": 2}]}'::jsonb
    when 'cardon_azul' then '{
      "occupancy": 86, "adr": 115, "fb": 55, "fb_cost": 30, "commission": 3.72, "amenities": 1, "credit_share": 51.63, "credit_days": 60, "deposits": 25000,
      "tax": 7, "food_tax": 3, "food_day": 31, "food_days": 30, "tax_rate": 25, "payroll": {"ss_share": 24, "worker": 6.35, "irpf": 15},
      "fixed": [{"name": "Personal", "name_en": "Staff", "kind": "payroll", "amount": 157000, "growth": 3},
                {"name": "Energía", "name_en": "Energy", "amount": 22000, "growth": 2, "tax": 3},
                {"name": "Comidas de personal", "name_en": "Staff meals", "amount": 240, "per": "day", "growth": 0, "tax": 3, "days": 30},
                {"name": "Lavandería", "name_en": "Laundry", "amount": 6000, "growth": 2, "tax": 7},
                {"name": "Publicidad", "name_en": "Advertising", "amount": 6000, "growth": 2, "tax": 7},
                {"name": "Materiales de mantenimiento", "name_en": "Maintenance materials", "amount": 5000, "growth": 2, "tax": 7},
                {"name": "Asesoría y oficina", "name_en": "Advisers and office", "amount": 4000, "growth": 2, "tax": 7},
                {"name": "Menaje y lencería", "name_en": "Tableware and linen", "amount": 2000, "growth": 2, "tax": 7},
                {"name": "Invitaciones a clientes", "name_en": "Guest invitations", "amount": 500, "growth": 2, "tax": 3, "days": 30},
                {"name": "Seguros", "name_en": "Insurance", "amount": 2000, "growth": 0, "below": true},
                {"name": "Tributos locales", "name_en": "Local taxes", "amount": 1000, "growth": 0, "below": true},
                {"name": "Intereses del préstamo", "name_en": "Loan interest", "amount": 8000, "growth": 0, "below": true},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 40000, "growth": 0, "below": true}]}'::jsonb
    when 'mareta_alta' then '{
      "fees": [{"code": "IGPYME", "growth": 3}, {"code": "IGAUTO", "growth": 0}], "fee_days": 14, "hours": 200, "rate": 55, "realization": 95, "hour_days": 14, "tax": 7,
      "outlays": 0, "outlay_days": 30, "tax_rate": 25, "payroll": {"ss_share": 24, "worker": 6.35, "irpf": 15},
      "fixed": [{"name": "Personal", "name_en": "Staff", "kind": "payroll", "amount": 22400, "growth": 3},
                {"name": "Alquiler del despacho", "name_en": "Office rent", "amount": 1800, "growth": 2, "tax": 7, "withholding": 19},
                {"name": "Otros gastos del despacho", "name_en": "Other office costs", "amount": 700, "growth": 2, "tax": 7},
                {"name": "Programa de gestión", "name_en": "Office software", "amount": 400, "growth": 2, "tax": 7},
                {"name": "Seguro de responsabilidad civil", "name_en": "Liability insurance", "amount": 300, "growth": 2},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 400, "growth": 2}]}'::jsonb
    when 'jable_oscuro' then '{
      "collect_days": 60, "retention": 5, "sub_retention": 5, "materials_day": 5, "materials_days": 30, "sub_day": 31, "sub_days": 30, "tax": 7, "tax_rate": 25,
      "payroll": {"ss_share": 24, "worker": 6.35, "irpf": 15},
      "new_contracts": [{"code": "OBRAC", "name": "Obra C (nueva)", "name_en": "Contract C (new)", "price": 600000, "cost": 510000, "from": 4, "to": 12, "tax": 0, "materials": 30, "subcontract": 40}],
      "fixed": [{"name": "Personal de oficina", "name_en": "Office staff", "kind": "payroll", "amount": 60000, "per": "year", "growth": 0},
                {"name": "Alquiler de la oficina", "name_en": "Office rent", "amount": 12000, "per": "year", "growth": 0, "tax": 7, "withholding": 19},
                {"name": "Comisión del aval", "name_en": "Guarantee fee", "amount": 500, "per": "year", "growth": 0},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 24000, "per": "year", "growth": 0}]}'::jsonb
  end;
$$;
revoke all on function erp.budget_case_assumptions(text) from public, anon, authenticated;

create or replace function erp.budget_case_model(p_company uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_case text; h jsonb; v_id uuid;
begin
  select case_key into v_case from erp.companies where id = p_company;
  h := erp.budget_case_assumptions(v_case);
  if h is null or exists (select 1 from erp.budget_models where company_id = p_company and year = 2027) then return; end if;
  insert into erp.budget_models (company_id, year, engine, assumptions)
  values (p_company, 2027, case v_case when 'tajinaste_rojo' then 'retail' when 'malpais_cosmetica' then 'online' when 'cardon_azul' then 'hotel' when 'mareta_alta' then 'services' else 'construction' end, h) returning id into v_id;
  perform erp.budget_model_fill(v_id);
end $$;
revoke all on function erp.budget_case_model(uuid) from public, anon, authenticated;

-- Cargar los meses que faltan de un caso (0135). v0.97.0: al terminar el año se crea su presupuesto de 2027.
create or replace function erp.case_continue(p_company uuid, p_months integer default 1)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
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
  if l.next_month > l.last_month and i > 0 then perform erp.budget_case_model(p_company); end if;   -- v0.97.0 · con el año entero, su presupuesto del siguiente
  update erp.case_loads set next_month = l.next_month, updated_at = now() where company_id = p_company;
  return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
    'left', greatest(l.last_month - l.next_month + 1, 0), 'done', l.next_month > l.last_month,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
end $$;
revoke all on function erp.case_continue(uuid, integer) from public, anon;
grant execute on function erp.case_continue(uuid, integer) to authenticated;

-- Las empresas de los cinco casos que ya tienen el año entero reciben su presupuesto al ejecutar la migración
do $$ declare e uuid; begin
  for e in select l.company_id from erp.case_loads l join erp.companies c on c.id = l.company_id
           where l.next_month > l.last_month and erp.budget_case_assumptions(c.case_key) is not null order by c.created_at loop
    perform erp.budget_case_model(e);
  end loop;
end $$;
