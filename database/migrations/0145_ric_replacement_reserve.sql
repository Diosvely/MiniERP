-- =====================================================================
-- 0145 · v1.9.0 · HOTEL III-b: RESERVA PARA INVERSIONES EN CANARIAS (RIC) Y RESERVA DE REPOSICIÓN DE MOBILIARIO (ADR 0120)
-- ---------------------------------------------------------------------
-- Diseño «Hotel III-b» (26-12-2026, ficha AF-151). Lo marcado como «de memoria» en el ADR, pendiente de validar por Diosvely.
--   · EL TOPE (erp.ric_limit): el 90 % del beneficio que se queda en la empresa, sin la reserva legal, y sin dejar la base negativa.
--     El impuesto depende de la RIC y el beneficio que se queda depende del impuesto: se resuelve repitiendo el cálculo hasta que cuadra.
--   · LA DOTACIÓN (erp.ric_allocate): el impuesto con la base ya reducida (6300 / 4752). La reducción es un ajuste del modelo 200, no un gasto.
--   · EL REPARTO (erp.ric_distribute): con el año cerrado, 129 a dividendo, reserva legal, RIC (1149) y reservas voluntarias.
--   · EL PLAN Y EL SEGUIMIENTO (erp.ric_investments, erp.ric_status): 3 años para invertir, 5 de mantenimiento, el 50 % de los valores y
--     los bienes dados de baja antes de tiempo.
--   · LA REGULARIZACIÓN: erp.ric_status la calcula y propone su asiento. Solo erp.ric_regularize lo contabiliza, cuando la persona confirma.
--   · RESERVA DE REPOSICIÓN (erp.ffe_reserve_rules, erp.ffe_reserve): un % de los ingresos para renovar el mobiliario. Es gestión: sin asientos.
--     Lo único que se puede apuntar es un traspaso entre bancos (erp.ffe_transfer).
-- Pruebas: fase 129. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.ric_allocations (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid not null references erp.companies (id) on delete cascade,
  year            int not null,                                            -- el ejercicio del beneficio
  profit          numeric(15, 2) not null,                                 -- beneficio antes de impuestos
  dividend        numeric(15, 2) not null default 0 check (dividend >= 0),
  legal_reserve   numeric(15, 2) not null default 0 check (legal_reserve >= 0),
  legal_auto      boolean not null default true,                           -- la reserva legal es la obligatoria (no una escrita a mano)
  amount          numeric(15, 2) not null check (amount > 0),              -- la dotación
  limit_amount    numeric(15, 2) not null,                                 -- el tope el día de la dotación
  tax_saving      numeric(15, 2) not null default 0,
  deadline        date not null,                                           -- último día para invertir
  late_rate       numeric(7, 4) not null default 4.0625 check (late_rate >= 0 and late_rate <= 100),   -- interés de demora, % anual
  account_prefix  text not null default '1149' check (account_prefix ~ '^114[0-9]$'),
  created_by      uuid default auth.uid(),
  created_at      timestamptz not null default now(),
  unique (company_id, year)
);
comment on table erp.ric_allocations is 'Reserve for investments in the Canary Islands (RIC): one allocation per fiscal year';
create index if not exists ric_allocations_user_idx on erp.ric_allocations (created_by);

create table if not exists erp.ric_investments (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies (id) on delete cascade,
  allocation_id    uuid not null references erp.ric_allocations (id) on delete cascade,
  description      text not null check (length(btrim(description)) between 1 and 160),
  kind             text not null check (kind in ('A', 'B', 'C', 'D')),
  amount           numeric(15, 2) not null check (amount > 0),
  planned_date     date not null,                                          -- cuándo se piensa hacer
  in_service_date  date,                                                   -- cuándo empezó a funcionar (vacía: aún es un plan)
  asset_id         uuid references erp.fixed_assets (id) on delete set null,
  replaces_id      uuid references erp.ric_investments (id) on delete set null,   -- sustituye a un bien dado de baja antes de tiempo
  created_by       uuid default auth.uid(),
  created_at       timestamptz not null default now(),
  check (replaces_id is distinct from id)
);
comment on table erp.ric_investments is 'Investments that materialise a RIC allocation: planned (no in_service_date) or done';
create index if not exists ric_investments_company_idx on erp.ric_investments (company_id);
create index if not exists ric_investments_allocation_idx on erp.ric_investments (allocation_id);
create index if not exists ric_investments_asset_idx on erp.ric_investments (asset_id);
create index if not exists ric_investments_replaces_idx on erp.ric_investments (replaces_id);
create index if not exists ric_investments_user_idx on erp.ric_investments (created_by);

create table if not exists erp.ric_regularizations (
  id             uuid primary key default gen_random_uuid(),
  company_id     uuid not null references erp.companies (id) on delete cascade,
  allocation_id  uuid not null references erp.ric_allocations (id) on delete cascade,
  reg_date       date not null,
  amount         numeric(15, 2) not null check (amount > 0),               -- la parte de la RIC que pierde la reducción
  quota          numeric(15, 2) not null,
  interest       numeric(15, 2) not null,
  entry_id       uuid references erp.journal_entries (id) on delete set null,   -- si su asiento se anula, la regularización deja de contar
  created_by     uuid default auth.uid(),
  created_at     timestamptz not null default now()
);
comment on table erp.ric_regularizations is 'RIC amounts that lost the tax reduction, posted after the user confirmed the proposal';
create index if not exists ric_regularizations_company_idx on erp.ric_regularizations (company_id);
create index if not exists ric_regularizations_allocation_idx on erp.ric_regularizations (allocation_id);
create index if not exists ric_regularizations_entry_idx on erp.ric_regularizations (entry_id);
create index if not exists ric_regularizations_user_idx on erp.ric_regularizations (created_by);

create table if not exists erp.ffe_reserve_rules (
  company_id       uuid primary key references erp.companies (id) on delete cascade,
  pct              numeric(5, 2) not null check (pct > 0 and pct <= 100),    -- % de los ingresos del mes
  start_month      date not null check (extract(day from start_month) = 1),
  asset_prefixes   text[] not null default array['215', '216'] check (cardinality(asset_prefixes) between 1 and 6),   -- las cuentas del mobiliario
  bank_account_id  uuid references erp.gl_accounts (id) on delete set null,  -- la cuenta bancaria propia, si se aparta el dinero
  created_by       uuid default auth.uid(),
  updated_at       timestamptz not null default now()
);
comment on table erp.ffe_reserve_rules is 'Furniture replacement reserve: % of monthly revenue set aside (management only, no entries)';
create index if not exists ffe_reserve_rules_bank_idx on erp.ffe_reserve_rules (bank_account_id);
create index if not exists ffe_reserve_rules_user_idx on erp.ffe_reserve_rules (created_by);

do $$ declare t text; begin
  foreach t in array array['ric_allocations', 'ric_investments', 'ric_regularizations', 'ffe_reserve_rules'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- La reducción es un ajuste más de la declaración
alter table erp.corporate_tax_adjustments drop constraint if exists corporate_tax_adjustments_origin_check;
alter table erp.corporate_tax_adjustments add constraint corporate_tax_adjustments_origin_check
  check (origin in ('depreciation', 'asset_impairment', 'receivable_impairment', 'provision', 'equity_costs', 'ric', 'manual'));

-- ---------------------------------------------------------------------
-- 2) El tope
-- ---------------------------------------------------------------------
-- Las cuentas del año con una RIC de p_amount (interna). c: { year, days, regime, rate, base, profit, other_tax, dividend, legal, form,
-- capital, reserve, prior_losses, tax_losses }. Con rate, un tipo único; sin él, los tramos de su régimen
create or replace function erp.ric_figures(c jsonb, p_amount numeric)
returns jsonb language plpgsql stable set search_path = erp, public set jit = off as $$
declare v_prev numeric := (c->>'base')::numeric - p_amount; v_comp numeric; v_tax numeric; v_net numeric; v_legal numeric; v_offset numeric; v_left numeric;
begin
  -- las bases negativas de otros años se restan después de la RIC (art. 26.1 LIS: el 70 %, y en todo caso un millón)
  v_comp := case when v_prev > 0 then least((c->>'tax_losses')::numeric, greatest(round(v_prev * 0.70, 2), least(v_prev, 1000000))) else 0 end;
  v_tax := case when c->>'rate' is not null then round(greatest(v_prev - v_comp, 0) * (c->>'rate')::numeric / 100, 2)
                else (erp.corporate_tax_quota((c->>'year')::int, c->>'regime', greatest(v_prev - v_comp, 0), (c->>'days')::int)->>'quota')::numeric end;
  v_net := (c->>'profit')::numeric - v_tax - (c->>'other_tax')::numeric;
  v_legal := coalesce((c->>'legal')::numeric, erp.equity_legal_reserve(c->>'form', (c->>'capital')::numeric, (c->>'reserve')::numeric, v_net));
  v_offset := least((c->>'prior_losses')::numeric, greatest(v_net - v_legal, 0));   -- lo que compensa pérdidas no va a reservas
  v_left := v_net - v_legal - v_offset - (c->>'dividend')::numeric;
  return jsonb_build_object('amount', p_amount, 'tax', v_tax, 'net', v_net, 'legal_reserve', v_legal, 'offset_losses', v_offset, 'dividend', (c->>'dividend')::numeric,
    'undistributed', v_left, 'cap', trunc(greatest(v_left, 0) * 0.90, 2), 'voluntary', v_left - p_amount);
end $$;

-- p_legal vacío: la reserva legal obligatoria (art. 274 LSC). p_rate vacío: el tipo del régimen de la empresa. p_amount: la dotación que se piensa
create or replace function erp.ric_limit(p_company uuid, p_year int, p_dividend numeric default 0, p_legal numeric default null, p_rate numeric default null, p_amount numeric default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_co erp.companies; v_fy erp.fiscal_years; g jsonb; c jsonb; v_ric numeric; v_base numeric; r0 jsonb; r jsonb; x numeric; y numeric; i int := 0; v_limit numeric; v_by text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select * into v_co from erp.companies where id = p_company;
  if v_co.tax_territory <> 'canary_islands' then raise exception 'The RIC is only for profit earned in the Canary Islands'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'No fiscal year % in this company', p_year; end if;
  if coalesce(p_dividend, 0) < 0 or p_legal < 0 or p_amount < 0 then raise exception 'The dividend, the legal reserve and the allocation cannot be negative'; end if;
  if p_rate not between 0 and 100 then raise exception 'The tax rate goes from 0 to 100'; end if;
  g := erp.corporate_tax_calc(p_company, p_year);
  select coalesce(sum((a->>'amount')::numeric), 0) into v_ric from jsonb_array_elements(g->'adjustments') a where a->>'origin' = 'ric' and (a->>'included')::boolean;
  v_base := (g->>'base_before_losses')::numeric + v_ric;   -- la base antes de la RIC
  c := jsonb_build_object('year', p_year, 'days', g->'period_days', 'regime', g->'regime', 'rate', p_rate, 'base', v_base, 'profit', g->'pre_tax_result',
    'other_tax', (g->>'deferred_tax')::numeric + (g->>'equity_tax_effect')::numeric, 'dividend', round(coalesce(p_dividend, 0), 2), 'legal', round(p_legal, 2), 'form', v_co.legal_form,
    'capital', erp.equity_bal(p_company, '100', v_fy.ending_date), 'reserve', erp.equity_bal(p_company, '112', v_fy.ending_date),
    'prior_losses', greatest(-erp.equity_bal(p_company, '121', v_fy.ending_date), 0), 'tax_losses', g->'losses_available');
  r0 := erp.ric_figures(c, 0);
  -- el círculo: más RIC, menos impuesto; menos impuesto, más beneficio que se queda; y más tope. Cada vuelta añade menos que la anterior
  x := least(greatest((r0->>'undistributed')::numeric, 0) * 0.90, greatest(v_base, 0));
  loop
    y := least(greatest((erp.ric_figures(c, x)->>'undistributed')::numeric, 0) * 0.90, greatest(v_base, 0)); i := i + 1;
    exit when abs(y - x) < 0.0005 or i >= 60;
    x := y;
  end loop;
  v_limit := trunc(y, 2);
  -- los redondeos al céntimo: el mayor importe que cumple la condición con sus propias cifras
  while v_limit > 0 and v_limit > least((erp.ric_figures(c, v_limit)->>'cap')::numeric, v_base) loop v_limit := v_limit - 0.01; end loop;
  while v_limit + 0.01 <= least((erp.ric_figures(c, v_limit + 0.01)->>'cap')::numeric, v_base) loop v_limit := v_limit + 0.01; end loop;
  v_by := case when v_limit <= 0 then 'none' when v_limit = v_base then 'base' else 'profit' end;
  r := erp.ric_figures(c, v_limit);
  return jsonb_build_object('year', p_year, 'year_status', v_fy.status, 'tax_status', g->'status', 'regime', g->'regime', 'rate', coalesce(p_rate, (g->>'deferred_rate')::numeric), 'profit', g->'pre_tax_result',
    'base', v_base, 'capital', c->'capital', 'legal_before', c->'reserve', 'prior_losses', c->'prior_losses', 'other_tax', c->'other_tax', 'legal_auto', p_legal is null,
    'without', r0, 'limit', v_limit, 'limited_by', v_by, 'rounds', i, 'at_limit', r,
    'chosen', case when p_amount is not null then erp.ric_figures(c, round(p_amount, 2)) || jsonb_build_object('saving', (r0->>'tax')::numeric - (erp.ric_figures(c, round(p_amount, 2))->>'tax')::numeric, 'ok', round(p_amount, 2) <= v_limit) end);
end $$;

-- ---------------------------------------------------------------------
-- 3) La dotación, el reparto y deshacer
--   p: { company_id, year, amount, dividend, legal_reserve (vacía: la obligatoria), late_rate }
-- ---------------------------------------------------------------------
create or replace function erp.ric_allocate(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_div numeric := round(coalesce(nullif(btrim(p->>'dividend'), '')::numeric, 0), 2); v_legal numeric := round(nullif(btrim(p->>'legal_reserve'), '')::numeric, 2);
  l jsonb; v_id uuid; t jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the RIC of this company'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'Write how much goes to the RIC'; end if;
  perform pg_advisory_xact_lock(hashtext('ric/' || v_company));
  if exists (select 1 from erp.ric_allocations a where a.company_id = v_company and a.year = v_year) then raise exception 'The year % already has its RIC allocation', v_year; end if;
  l := erp.ric_limit(v_company, v_year, v_div, v_legal, null, v_amount);
  if l->>'year_status' = 'closed' then raise exception 'Fiscal year % is closed', v_year; end if;
  if l->>'tax_status' = 'posted' then raise exception 'The corporate tax of % is already posted: undo it first, so it can be calculated again with the RIC', v_year; end if;
  if v_amount > (l->>'limit')::numeric then raise exception 'The RIC goes above its limit (%)', l->>'limit'; end if;
  insert into erp.ric_allocations (company_id, year, profit, dividend, legal_reserve, legal_auto, amount, limit_amount, tax_saving, deadline, late_rate)
  values (v_company, v_year, (l->>'profit')::numeric, v_div, (l#>>'{chosen,legal_reserve}')::numeric, v_legal is null, v_amount, (l->>'limit')::numeric, (l#>>'{chosen,saving}')::numeric,
          make_date(v_year + 3, 12, 31), coalesce(nullif(btrim(p->>'late_rate'), '')::numeric, 4.0625)) returning id into v_id;
  t := erp.corporate_tax_post(v_company, v_year);   -- la reducción entra sola, como ajuste de la declaración
  return jsonb_build_object('id', v_id, 'amount', v_amount, 'limit', l->'limit', 'tax', t->'current_tax', 'saving', l#>'{chosen,saving}', 'net_result', t->'net_result', 'entry_no', t->'current_entry_no', 'deadline', make_date(v_year + 3, 12, 31));
end $$;

-- La operación societaria que repartió el resultado con esta RIC (interna; nula si aún no se ha repartido)
create or replace function erp.ric_distribution_of(p_allocation uuid)
returns uuid language sql stable security definer set search_path = erp, public as $$
  select o.id from erp.ric_allocations a join erp.equity_operations o on o.company_id = a.company_id and o.kind = 'distribution' and o.status = 'posted' and o.result->>'ric_allocation_id' = a.id::text
  where a.id = p_allocation limit 1;
$$;

create or replace function erp.ric_distribute(p_allocation uuid, p_date date)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a erp.ric_allocations;
begin
  select * into a from erp.ric_allocations where id = p_allocation;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'No permission to change the RIC of this company'; end if;
  if erp.ric_distribution_of(a.id) is not null then raise exception 'The result of % is already distributed', a.year; end if;
  if p_date is null or extract(year from p_date) <> a.year + 1 then raise exception 'The result of % is distributed during %', a.year, a.year + 1; end if;
  if not exists (select 1 from erp.fiscal_years f where f.company_id = a.company_id and f.year = a.year and f.status = 'closed') then raise exception 'Close the year % before distributing its result', a.year; end if;
  return erp.equity_distribution(jsonb_build_object('company_id', a.company_id, 'date', p_date, 'dividend', a.dividend, 'legal_reserve', a.legal_reserve));
end $$;

create or replace function erp.ric_cancel(p_allocation uuid)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a erp.ric_allocations;
begin
  select * into a from erp.ric_allocations where id = p_allocation;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'No permission to change the RIC of this company'; end if;
  if erp.ric_distribution_of(a.id) is not null then raise exception 'The result of % is already distributed: undo it first in Equity operations', a.year; end if;
  if exists (select 1 from erp.ric_investments i where i.allocation_id = a.id and i.in_service_date is not null) then raise exception 'This RIC already has investments in use: delete them first'; end if;
  if exists (select 1 from erp.corporate_tax_returns r join erp.fiscal_years f on f.id = r.fiscal_year_id where f.company_id = a.company_id and f.year = a.year and r.status = 'posted') then
    perform erp.corporate_tax_cancel(a.company_id, a.year);
  end if;
  delete from erp.corporate_tax_adjustments x where x.company_id = a.company_id and x.origin = 'ric' and x.source_id = a.id;
  delete from erp.ric_allocations where id = a.id;   -- su plan, en cascada
  return jsonb_build_object('year', a.year, 'amount', a.amount);
end $$;

-- ---------------------------------------------------------------------
-- 4) El plan de inversión
--   p: { allocation_id, id (para cambiarla), description, kind, amount, planned_date, in_service_date, asset_id, replaces_id }
-- ---------------------------------------------------------------------
create or replace function erp.save_ric_investment(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a erp.ric_allocations; v_id uuid := nullif(p->>'id', '')::uuid; v_kind text := upper(btrim(p->>'kind')); v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_plan date := nullif(btrim(p->>'planned_date'), '')::date; v_use date := nullif(btrim(p->>'in_service_date'), '')::date; v_asset erp.fixed_assets; v_old erp.ric_investments; v_d numeric; v_used numeric;
begin
  select * into a from erp.ric_allocations where id = nullif(p->>'allocation_id', '')::uuid;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'No permission to change the RIC of this company'; end if;
  perform pg_advisory_xact_lock(hashtext('ric/' || a.company_id));
  if v_id is not null and not exists (select 1 from erp.ric_investments i where i.id = v_id and i.allocation_id = a.id) then raise exception 'Unknown RIC investment'; end if;
  if coalesce(btrim(p->>'description'), '') = '' then raise exception 'Write what the investment is'; end if;
  if v_kind is null or v_kind not in ('A', 'B', 'C', 'D') then raise exception 'Choose the type of investment: A, B, C or D'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'Write the amount of the investment'; end if;
  if nullif(p->>'asset_id', '') is not null then
    select * into v_asset from erp.fixed_assets f where f.id = (p->>'asset_id')::uuid and f.company_id = a.company_id;
    if v_asset.id is null then raise exception 'Choose an asset of this company'; end if;
    v_use := coalesce(v_use, v_asset.start_date);
    if v_use < v_asset.start_date then raise exception 'The asset % is not in use until %', v_asset.code, to_char(v_asset.start_date, 'DD/MM/YYYY'); end if;
    select coalesce(sum(i.amount), 0) into v_used from erp.ric_investments i where i.asset_id = v_asset.id and i.id is distinct from v_id;
    if v_amount + v_used > v_asset.cost then raise exception 'The asset % cost % and that is the most it can cover', v_asset.code, v_asset.cost; end if;
  end if;
  v_plan := coalesce(v_plan, v_use);
  if v_plan is null then raise exception 'Write when the investment will be in use'; end if;
  if v_use is not null and v_kind in ('A', 'C') and v_asset.id is null then raise exception 'To count this investment, choose its asset in Fixed assets'; end if;
  if least(v_plan, coalesce(v_use, v_plan)) <= make_date(a.year, 12, 31) then raise exception 'The RIC of % is invested from 1 January %', a.year, a.year + 1; end if;
  if nullif(p->>'replaces_id', '') is not null then
    select * into v_old from erp.ric_investments i where i.id = (p->>'replaces_id')::uuid and i.allocation_id = a.id and i.id is distinct from v_id;
    if v_old.id is null or v_old.asset_id is null then raise exception 'Choose the investment that is being replaced'; end if;
  end if;
  if v_kind = 'D' and v_old.id is null then   -- lo que sustituye a otra inversión no es dinero nuevo
    select coalesce(sum(i.amount), 0) into v_d from erp.ric_investments i where i.allocation_id = a.id and i.kind = 'D' and i.replaces_id is null and i.id is distinct from v_id;
    if v_d + v_amount > round(a.amount * 0.50, 2) then raise exception 'Securities (type D) can cover half of the allocation at most (%)', round(a.amount * 0.50, 2); end if;
  end if;
  if v_id is null then
    insert into erp.ric_investments (company_id, allocation_id, description, kind, amount, planned_date, in_service_date, asset_id, replaces_id)
    values (a.company_id, a.id, btrim(p->>'description'), v_kind, v_amount, v_plan, v_use, v_asset.id, v_old.id) returning id into v_id;
  else
    update erp.ric_investments set description = btrim(p->>'description'), kind = v_kind, amount = v_amount, planned_date = v_plan, in_service_date = v_use, asset_id = v_asset.id, replaces_id = v_old.id where id = v_id;
  end if;
  return jsonb_build_object('id', v_id, 'amount', v_amount, 'done', v_use is not null, 'keep_until', (coalesce(v_use, v_plan) + interval '5 years')::date);
end $$;

create or replace function erp.delete_ric_investment(p_investment uuid)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare i erp.ric_investments;
begin
  select * into i from erp.ric_investments where id = p_investment;
  if i.id is null or not erp.can_write(i.company_id) then raise exception 'No permission to change the RIC of this company'; end if;
  delete from erp.ric_investments where id = i.id;
  return jsonb_build_object('description', i.description);
end $$;

-- ---------------------------------------------------------------------
-- 5) El seguimiento a una fecha
--   p_plan: cuenta también lo planificado, como si se cumpliera. p_skip: las inversiones del plan que NO se harían (para ver qué pasa)
-- ---------------------------------------------------------------------
create or replace function erp.ric_status(p_company uuid, p_date date, p_plan boolean default false, p_skip uuid[] default '{}', p_late_rate numeric default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare a erp.ric_allocations; i record; v_out jsonb := '[]'; v_inv jsonb; v_alerts jsonb; v_done numeric; v_planned numeric; v_pending numeric; v_d numeric; v_use date; v_keep date; v_last date;
  v_nbv numeric; v_by date; v_new erp.ric_investments; v_state text; v_lost numeric; v_breach numeric; v_not_inv numeric; v_when date; v_op uuid; v_reg numeric; v_bal numeric; v_held numeric := 0; v_short numeric; v_used numeric;
  v_ret erp.corporate_tax_returns; v_quota numeric; v_rate numeric; v_from date; v_to date; v_int numeric; v_prop jsonb; v_light text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the date'; end if;
  if p_late_rate not between 0 and 100 then raise exception 'The late payment interest goes from 0 to 100'; end if;
  -- el saldo de la reserva: si falta, se ha repartido o usado antes de tiempo
  -- (suma los movimientos de todos los años, estén cerrados o no; la apertura solo cuenta si es la del primer año)
  select coalesce(sum(l.credit - l.debit), 0) into v_bal
  from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id join erp.fiscal_years f on f.id = e.fiscal_year_id
  where e.company_id = p_company and e.status = 'posted' and e.posting_date <= p_date and e.entry_type not in ('closing', 'closing_pl')
    and (e.entry_type <> 'opening' or not exists (select 1 from erp.fiscal_years b where b.company_id = p_company and b.year < f.year))
    and exists (select 1 from erp.ric_allocations x where x.company_id = p_company and g.account_no like x.account_prefix || '%');
  for a in select * from erp.ric_allocations x where x.company_id = p_company and make_date(x.year, 12, 31) <= p_date order by x.year loop
    v_inv := '[]'; v_alerts := '[]'; v_done := 0; v_planned := 0; v_d := 0; v_lost := 0; v_last := null; v_when := null; v_used := 0;
    for i in select x.*, f.code as asset_code, f.name as asset_name, f.cost as asset_cost, f.status as asset_status, f.disposal_date from erp.ric_investments x left join erp.fixed_assets f on f.id = x.asset_id
             where x.allocation_id = a.id order by coalesce(x.in_service_date, x.planned_date), x.created_at, x.id loop
      v_use := coalesce(i.in_service_date, i.planned_date); v_keep := (v_use + interval '5 years')::date; v_nbv := null; v_by := null; v_new := null;
      v_state := case when i.in_service_date is null and i.id = any (coalesce(p_skip, '{}')) then 'skipped'
                      when i.replaces_id is not null then 'replacement'
                      when v_use > a.deadline then 'late'
                      when i.in_service_date is not null and v_use <= p_date then 'done'
                      when i.in_service_date is null and p_plan and v_use <= p_date then 'as_planned' else 'planned' end;
      if i.asset_status = 'disposed' and i.disposal_date <= p_date and i.disposal_date < v_keep and v_state in ('done', 'replacement') then
        -- la baja antes de los 5 años: otro bien, en 6 meses, por el valor neto contable que tenía
        v_nbv := round(erp.asset_net_value_at(i.asset_id, i.disposal_date) * i.amount / i.asset_cost, 2); v_by := (i.disposal_date + interval '6 months')::date;
        select n.* into v_new from erp.ric_investments n where n.replaces_id = i.id and n.in_service_date <= least(v_by, p_date) and n.amount >= v_nbv order by n.in_service_date limit 1;
        if v_new.id is null and p_date <= v_by then v_alerts := v_alerts || jsonb_build_object('code', 'replace', 'what', i.description, 'date', v_by, 'amount', v_nbv);
        elsif v_new.id is null then
          v_alerts := v_alerts || jsonb_build_object('code', 'not_replaced', 'what', i.description, 'date', v_by, 'amount', v_nbv);
          v_when := least(v_when, v_by); v_lost := v_lost + case when v_state = 'replacement' then coalesce((select o.amount from erp.ric_investments o where o.id = i.replaces_id), 0) else i.amount end;
        end if;
      end if;
      if v_state = 'done' then v_done := v_done + i.amount; end if;
      if v_state = 'as_planned' then v_planned := v_planned + i.amount; end if;
      if v_state in ('done', 'as_planned') and i.kind = 'D' then v_d := v_d + i.amount; end if;
      if v_state in ('done', 'as_planned', 'replacement') then v_last := greatest(v_last, v_keep); end if;
      if v_state = 'late' then v_alerts := v_alerts || jsonb_build_object('code', 'late', 'what', i.description, 'date', v_use, 'amount', i.amount); end if;
      v_inv := v_inv || jsonb_build_object('id', i.id, 'description', i.description, 'kind', i.kind, 'amount', i.amount, 'planned_date', i.planned_date, 'in_service_date', i.in_service_date, 'state', v_state,
        'keep_until', v_keep, 'kept', v_state in ('done', 'as_planned', 'replacement') and p_date >= v_keep, 'asset_id', i.asset_id, 'asset_code', i.asset_code, 'asset_name', i.asset_name, 'replaces_id', i.replaces_id,
        'disposed_on', case when v_by is not null then i.disposal_date end, 'net_value', v_nbv, 'replace_by', v_by, 'replaced_by', v_new.description);
    end loop;
    v_pending := greatest(a.amount - v_done - v_planned, 0);
    v_not_inv := case when p_date >= a.deadline then v_pending else 0 end;
    if v_not_inv > 0 then v_when := least(v_when, a.deadline); v_alerts := v_alerts || jsonb_build_object('code', 'not_invested', 'date', a.deadline, 'amount', v_pending);
    elsif v_pending > 0 and p_date > (a.deadline - interval '1 year')::date then v_alerts := v_alerts || jsonb_build_object('code', 'hurry', 'date', a.deadline, 'amount', v_pending); end if;
    select coalesce(sum(z.amount), 0) into v_reg from erp.ric_regularizations z join erp.journal_entries e on e.id = z.entry_id where z.allocation_id = a.id and e.reversed_by is null and z.reg_date <= p_date;
    -- la reserva tiene que seguir en el balance mientras dure el mantenimiento
    v_op := erp.ric_distribution_of(a.id);
    if v_op is not null and (select o.op_date from erp.equity_operations o where o.id = v_op) <= p_date and (v_pending > 0 or v_last is null or p_date < v_last) then
      v_held := v_held + a.amount - v_reg; v_short := greatest(v_held - v_bal, 0);
      if v_short > 0 then
        v_used := least(v_short, a.amount - v_reg); v_held := v_held - v_used; v_when := least(v_when, p_date);
        v_alerts := v_alerts || jsonb_build_object('code', 'reserve_used', 'date', p_date, 'amount', v_used);
      end if;
    end if;
    v_breach := least(a.amount, v_not_inv + v_lost + v_used) - v_reg; v_prop := null;
    if v_breach > 0 then
      select r.* into v_ret from erp.corporate_tax_returns r join erp.fiscal_years f on f.id = r.fiscal_year_id where f.company_id = p_company and f.year = a.year and r.status = 'posted';
      if v_ret.id is not null then
        -- la cuota que se ahorró por esa parte: la del año de la dotación, con ella y sin ella
        v_quota := (erp.corporate_tax_quota(a.year, v_ret.regime, (v_ret.result->>'taxable_base')::numeric + v_reg + v_breach, (v_ret.result->>'period_days')::int)->>'quota')::numeric
                 - (erp.corporate_tax_quota(a.year, v_ret.regime, (v_ret.result->>'taxable_base')::numeric + v_reg, (v_ret.result->>'period_days')::int)->>'quota')::numeric;
        v_rate := coalesce(p_late_rate, a.late_rate); v_from := make_date(a.year + 1, 7, 25); v_to := make_date(extract(year from v_when)::int + 1, 7, 25);
        v_int := round(v_quota * v_rate / 100 * (v_to - v_from) / 365, 2);
        v_prop := jsonb_build_object('amount', v_breach, 'breach_date', v_when, 'quota', v_quota, 'late_rate', v_rate, 'from', v_from, 'to', v_to, 'days', v_to - v_from, 'interest', v_int, 'total', v_quota + v_int,
          'lines', jsonb_build_array(jsonb_build_object('account', '633', 'debit', v_quota, 'credit', 0), jsonb_build_object('account', '669', 'debit', v_int, 'credit', 0), jsonb_build_object('account', '4752', 'debit', 0, 'credit', v_quota + v_int))
            || case when v_op is not null and v_breach > v_used then jsonb_build_array(jsonb_build_object('account', a.account_prefix, 'debit', v_breach - v_used, 'credit', 0), jsonb_build_object('account', '113', 'debit', 0, 'credit', v_breach - v_used)) else '[]'::jsonb end);
      end if;
    end if;
    v_light := case when v_breach > 0 then 'red' when jsonb_array_length(v_alerts) > 0 and v_reg = 0 then 'amber' else 'green' end;
    v_out := v_out || jsonb_build_object('id', a.id, 'year', a.year, 'amount', a.amount, 'limit', a.limit_amount, 'dividend', a.dividend, 'legal_reserve', a.legal_reserve, 'tax_saving', a.tax_saving, 'profit', a.profit,
      'deadline', a.deadline, 'days_left', greatest(a.deadline - p_date, 0), 'done', v_done, 'as_planned', v_planned, 'invested', least(v_done + v_planned, a.amount), 'pending', v_pending,
      'invested_pct', round(100 * least(v_done + v_planned, a.amount) / a.amount, 2), 'securities', v_d, 'securities_limit', round(a.amount * 0.50, 2), 'keep_until', case when v_pending = 0 then v_last end,
      'taxed', exists (select 1 from erp.corporate_tax_returns r join erp.fiscal_years f on f.id = r.fiscal_year_id where f.company_id = p_company and f.year = a.year and r.status = 'posted'),
      'closed', exists (select 1 from erp.fiscal_years f where f.company_id = p_company and f.year = a.year and f.status = 'closed'), 'distributed', v_op is not null,
      'regularized', v_reg, 'late_rate', a.late_rate, 'light', v_light, 'alerts', v_alerts, 'investments', v_inv, 'regularize', v_prop);
  end loop;
  return jsonb_build_object('date', p_date, 'plan', p_plan, 'reserve_balance', v_bal, 'allocations', v_out);
end $$;

-- Contabiliza la regularización que propone erp.ric_status (sin contar planes): solo cuando la persona la confirma
create or replace function erp.ric_regularize(p_allocation uuid, p_date date, p_late_rate numeric default null)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a erp.ric_allocations; s jsonb; x jsonb; v_entry uuid; v_lines jsonb;
begin
  select * into a from erp.ric_allocations where id = p_allocation;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'No permission to change the RIC of this company'; end if;
  perform pg_advisory_xact_lock(hashtext('ric/' || a.company_id));
  select q into s from jsonb_array_elements(erp.ric_status(a.company_id, p_date, false, '{}', p_late_rate)->'allocations') q where q->>'id' = a.id::text;
  x := s->'regularize';
  if x is null or x = 'null'::jsonb then raise exception 'There is nothing to regularise in the RIC of % on that date', a.year; end if;
  perform erp.open_year_of(a.company_id, p_date);
  select jsonb_agg(erp.equity_line(erp.adjust_account(a.company_id, l->>'account', case l->>'account' when '633' then 'Ajustes negativos en la imposición sobre beneficios' when '669' then 'Otros gastos financieros (intereses de demora)'
           when '4752' then 'Hacienda Pública, acreedora por impuesto sobre sociedades' when '113' then 'Reservas voluntarias' else 'Reserva para inversiones en Canarias' end), (l->>'debit')::numeric, (l->>'credit')::numeric) order by n) into v_lines
  from jsonb_array_elements(x->'lines') with ordinality q(l, n);
  v_entry := erp.equity_entry(a.company_id, p_date, 'Regularización de la RIC de ' || a.year || ' (cuota e intereses de demora)', 'RIC ' || a.year, v_lines);
  insert into erp.ric_regularizations (company_id, allocation_id, reg_date, amount, quota, interest, entry_id) values (a.company_id, a.id, p_date, (x->>'amount')::numeric, (x->>'quota')::numeric, (x->>'interest')::numeric, v_entry);
  return x || jsonb_build_object('entry_no', (select e.entry_no from erp.journal_entries e where e.id = v_entry));
end $$;

-- ---------------------------------------------------------------------
-- 6) La RIC dentro del Impuesto sobre Sociedades y del reparto del resultado
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.corporate_tax_proposals(p_company uuid, p_year integer)
 RETURNS TABLE(origin text, source_id uuid, kind text, direction text, concept text, amount numeric, article text, included boolean)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy erp.fiscal_years; v_erd boolean; v_debtors numeric;
  a record; v_acc numeric; v_fm numeric; v_m numeric; v_pend numeric; v_inc numeric; v_dec numeric; v_disposed boolean;
  i record; p record;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'No fiscal year % in this company', p_year; end if;
  v_erd := (erp.corporate_tax_regime_hint(p_company, p_year)->>'is_erd')::boolean;

  -- a) Amortización contable frente al máximo fiscal (art. 12.1.a). Meses de uso con la misma regla que la contable
  --    (el primer mes, por días); el máximo, sobre el coste.
  for a in select f.*, c.max_pct, c.code as class from erp.fixed_assets f join erp.depreciation_classes c on c.code = f.class_code
           where f.company_id = p_company and f.start_date <= v_fy.ending_date loop
    select coalesce(sum(d.amount), 0) into v_acc from erp.asset_depreciations d
    where d.asset_id = a.id and d.period_end between v_fy.starting_date and v_fy.ending_date;
    v_disposed := a.status = 'disposed' and a.disposal_date between v_fy.starting_date and v_fy.ending_date;
    v_m := erp.asset_months_at(1200, a.start_date, least(v_fy.ending_date, coalesce(a.disposal_date, v_fy.ending_date)))
         - case when a.start_date < v_fy.starting_date then erp.asset_months_at(1200, a.start_date, v_fy.starting_date - 1) else 0 end;
    v_fm := round(erp.asset_cost_at(a.id, v_fy.ending_date) * a.max_pct / 100 * greatest(v_m, 0) / 12, 2);
    v_pend := erp.corporate_tax_pending(p_company, 'depreciation', a.id, p_year);
    if v_acc - v_fm >= 0.01 then
      origin := 'depreciation'; source_id := a.id; kind := 'temporary'; direction := 'increase';
      concept := format('Amortización por encima del máximo fiscal · %s %s (máximo de la tabla: %s %%)', a.code, a.name, trim_scale(a.max_pct));
      amount := v_acc - v_fm; article := 'LIS art. 12.1.a'; included := true; return next;
    elsif v_pend > 0 and (v_disposed or v_fm - v_acc >= 0.01) then
      origin := 'depreciation'; source_id := a.id; kind := 'temporary'; direction := 'decrease';
      concept := case when v_disposed then format('Reversión al dar de baja · %s %s', a.code, a.name)
                      else format('Reversión: amortización contable por debajo del máximo fiscal · %s %s', a.code, a.name) end;
      amount := case when v_disposed then v_pend else least(v_pend, v_fm - v_acc) end;
      article := 'LIS art. 12.1.a'; included := true; return next;
    end if;
  end loop;

  -- b) Deterioro del inmovilizado: no deducible (art. 13.2.a); revierte con su reversión o con la baja
  for a in select f.* from erp.fixed_assets f where f.company_id = p_company
           and exists (select 1 from erp.asset_events e where e.asset_id = f.id and e.kind in ('impairment', 'reversal')) loop
    select coalesce(sum(e.amount) filter (where e.kind = 'impairment'), 0), coalesce(sum(e.amount) filter (where e.kind = 'reversal'), 0)
      into v_inc, v_dec
    from erp.asset_events e where e.asset_id = a.id and e.event_date between v_fy.starting_date and v_fy.ending_date;
    v_pend := erp.corporate_tax_pending(p_company, 'asset_impairment', a.id, p_year);
    v_disposed := a.status = 'disposed' and a.disposal_date between v_fy.starting_date and v_fy.ending_date;
    if v_inc > 0 then
      origin := 'asset_impairment'; source_id := a.id; kind := 'temporary'; direction := 'increase';
      concept := format('Deterioro del inmovilizado · %s %s', a.code, a.name); amount := v_inc;
      article := 'LIS art. 13.2.a'; included := true; return next;
    end if;
    v_dec := least(v_pend + v_inc, case when v_disposed then v_pend + v_inc else v_dec end);
    if v_dec > 0 then
      origin := 'asset_impairment'; source_id := a.id; kind := 'temporary'; direction := 'decrease';
      concept := format('Reversión del deterioro%s · %s %s', case when v_disposed then ' (baja)' else '' end, a.code, a.name);
      amount := v_dec; article := 'LIS art. 13.2.a'; included := true; return next;
    end if;
  end loop;

  -- c) Deterioro de clientes (art. 13.1 y 104)
  select coalesce(sum(o.pending), 0) into v_debtors from erp.open_items(p_company, v_fy.ending_date) o where o.invoice_type = 'sale';
  for i in select ri.*, inv.due_date, inv.invoice_no from erp.receivable_impairments ri left join erp.invoices inv on inv.id = ri.invoice_id
           where ri.company_id = p_company and ri.status <> 'cancelled' loop
    if i.impair_date between v_fy.starting_date and v_fy.ending_date then
      -- deterioro y fin en el mismo año: el gasto (694) y el ingreso (794) se compensan, no hay ajuste
      continue when i.end_date is not null and i.end_date <= v_fy.ending_date;
      if i.method = 'individual' and v_fy.ending_date < (i.due_date + interval '6 months')::date then
        origin := 'receivable_impairment'; source_id := i.id; kind := 'temporary'; direction := 'increase';
        concept := format('Deterioro %s · factura %s: no han pasado 6 meses desde el vencimiento (%s)', i.code, i.invoice_no,
                          to_char(i.due_date, 'DD/MM/YYYY'));
        amount := i.amount; article := 'LIS art. 13.1.a'; included := true; return next;
      elsif i.method = 'global' and greatest(0, i.amount - case when v_erd then round(v_debtors * 0.01, 2) else 0 end) > 0 then
        origin := 'receivable_impairment'; source_id := i.id; kind := 'temporary'; direction := 'increase';
        concept := case when v_erd then format('Deterioro global %s por encima del 1 %% de los deudores', i.code)
                        else format('Deterioro global %s: no deducible', i.code) end;
        amount := i.amount - case when v_erd then round(v_debtors * 0.01, 2) else 0 end;
        article := case when v_erd then 'LIS art. 13.1 y 104' else 'LIS art. 13.1' end; included := true; return next;
      end if;
    elsif i.impair_date < v_fy.starting_date then
      v_pend := erp.corporate_tax_pending(p_company, 'receivable_impairment', i.id, p_year);
      if v_pend > 0 and ((i.end_date is not null and i.end_date between v_fy.starting_date and v_fy.ending_date)
                         or (i.status = 'active' and i.method = 'individual' and v_fy.ending_date >= (i.due_date + interval '6 months')::date)) then
        origin := 'receivable_impairment'; source_id := i.id; kind := 'temporary'; direction := 'decrease';
        concept := case when i.end_date is not null then format('Reversión: el deterioro %s se ha revertido o aplicado', i.code)
                        else format('Reversión: el deterioro %s ya es deducible (6 meses desde el vencimiento)', i.code) end;
        amount := v_pend; article := 'LIS art. 13.1'; included := true; return next;
      end if;
    end if;
  end loop;

  -- d) Provisiones (art. 14): dotaciones del año y, si ya se ajustaron antes, su reversión
  for p in select pr.*, coalesce(sum(greatest(0, m.balance_after - m.balance_before)) filter (where m.kind in ('allocation', 'revision')), 0) as inc,
                  coalesce(sum(greatest(0, m.balance_before - m.balance_after)) filter (where m.kind in ('revision', 'application')), 0) as dec
           from erp.provisions pr
           left join erp.provision_movements m on m.provision_id = pr.id and m.movement_date between v_fy.starting_date and v_fy.ending_date
           where pr.company_id = p_company and pr.status <> 'cancelled'
           group by pr.id loop
    if p.inc > 0 then
      origin := 'provision'; source_id := p.id; kind := 'temporary'; direction := 'increase';
      concept := format('Provisión %s · %s', p.code, p.description); amount := p.inc;
      article := case p.kind when 'commercial' then 'LIS art. 14.9 (garantías: límite por experiencia)'
                             when 'taxes' then 'LIS art. 14 y 15 (deducible salvo el propio IS y las sanciones)'
                             else 'LIS art. 14.1 (deducible si nace de una obligación legal o contractual)' end;
      included := p.kind = 'commercial'; return next;
    end if;
    v_pend := erp.corporate_tax_pending(p_company, 'provision', p.id, p_year);
    if p.dec > 0 and v_pend > 0 then
      origin := 'provision'; source_id := p.id; kind := 'temporary'; direction := 'decrease';
      concept := format('Reversión de la provisión %s (aplicada o revisada a la baja)', p.code); amount := least(v_pend, p.dec);
      article := 'LIS art. 14'; included := true; return next;
    end if;
  end loop;
  -- f) v0.42.0 · Gastos de constitución y de ampliación de capital cargados a reservas (NRV 9.ª, apdo. 4): no pasan por
  --    la PyG pero son deducibles (LIS art. 11.3: solo no lo son si una norma lo dice). Uno por factura recibida a la 113.
  for i in select inv.id, coalesce(inv.external_document_no, inv.invoice_no) as doc, sum(l.debit - l.credit) as amount
           from erp.invoices inv join erp.journal_entries e on e.id = inv.entry_id
           join erp.journal_lines l on l.entry_id = e.id join erp.gl_accounts g on g.id = l.gl_account_id
           where inv.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted' and e.reversed_by is null
             and g.account_no like '113%'
             and not exists (select 1 from erp.related_party_operations ro where ro.invoice_id = inv.id)   -- 0137: un reparto al socio no es un gasto
           group by inv.id, inv.external_document_no, inv.invoice_no having sum(l.debit - l.credit) > 0 loop
    origin := 'equity_costs'; source_id := i.id; kind := 'permanent'; direction := 'decrease';
    concept := format('Gastos de constitución o ampliación cargados a reservas (113) · factura %s', i.doc);
    amount := i.amount; article := 'LIS art. 11.3'; included := true; return next;
  end loop;
  -- g) v1.9.0 · Reserva para Inversiones en Canarias: reduce la base; no es un gasto (ADR 0120)
  for i in select r.id, r.amount from erp.ric_allocations r where r.company_id = p_company and r.year = p_year loop
    origin := 'ric'; source_id := i.id; kind := 'permanent'; direction := 'decrease';
    concept := format('Reserva para Inversiones en Canarias (RIC) · dotación de %s', p_year);
    amount := i.amount; article := 'Ley 19/1994 art. 27'; included := true; return next;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION erp.corporate_tax_include(p_adjustment uuid, p_included boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.corporate_tax_adjustments;
begin
  select * into a from erp.corporate_tax_adjustments where id = p_adjustment;
  if not found then raise exception 'Adjustment not found'; end if;
  if a.origin = 'ric' then raise exception 'The RIC reduction is removed by undoing its allocation'; end if;   -- v1.9.0
  perform erp.corporate_tax_draft(a.return_id);
  update erp.corporate_tax_adjustments set included = p_included where id = p_adjustment;
end $function$;

CREATE OR REPLACE FUNCTION erp.corporate_tax_post(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_fy erp.fiscal_years; v_ret uuid; g jsonb; v_cur jsonb := '[]'; v_def jsonb := '[]'; a record;
  v_ric erp.ric_allocations; v_lim jsonb;   -- v1.9.0
  v_quota numeric; v_diff numeric; v_dtax numeric; v_e1 uuid; v_e2 uuid; v_d numeric;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to post the corporate tax of this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'No fiscal year % in this company', p_year; end if;
  if v_fy.status = 'closed' then raise exception 'Fiscal year % is closed', p_year; end if;
  if exists (select 1 from erp.year_closings c where c.company_id = p_company and c.fiscal_year_id = v_fy.id and c.status = 'posted') then
    raise exception 'The year % is already closed (regularization posted): the corporate tax goes before it', p_year;
  end if;
  v_ret := erp.corporate_tax_prepare(p_company, p_year);
  g := erp.corporate_tax_calc(p_company, p_year);
  -- v1.9.0 · la RIC no pasa de su tope ni deja la base negativa, aunque el resultado o los ajustes hayan cambiado después de dotarla
  select * into v_ric from erp.ric_allocations r where r.company_id = p_company and r.year = p_year;
  if v_ric.id is not null then
    v_lim := erp.ric_limit(p_company, p_year, v_ric.dividend, case when not v_ric.legal_auto then v_ric.legal_reserve end, null);
    if v_ric.amount > (v_lim->>'limit')::numeric then raise exception 'The RIC goes above its limit (%)', v_lim->>'limit'; end if;
  end if;
  v_quota := (g->>'current_tax')::numeric; v_diff := (g->>'differential')::numeric; v_dtax := (g->>'deferred_tax')::numeric;

  -- impuesto corriente
  v_cur := v_cur || jsonb_build_object('account_id', erp.adjust_account(p_company, '6300', 'Impuesto corriente'), 'debit', v_quota, 'credit', 0);
  -- v0.42.0 · el ahorro de impuesto de los gastos cargados a reservas, a reservas (113 H)
  if coalesce((g->>'equity_tax_effect')::numeric, 0) > 0 then
    v_cur := v_cur || jsonb_build_object('account_id', erp.adjust_account(p_company, '113', 'Reservas voluntarias'), 'debit', 0, 'credit', (g->>'equity_tax_effect')::numeric);
  end if;
  for a in select gl.id, sum(l.debit - l.credit) as bal
           from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts gl on gl.id = l.gl_account_id
           where e.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted'
             and e.entry_type not in ('closing_pl', 'closing') and gl.account_no like '473%'
           group by gl.id having sum(l.debit - l.credit) <> 0 loop
    v_cur := v_cur || jsonb_build_object('account_id', a.id, 'debit', greatest(-a.bal, 0), 'credit', greatest(a.bal, 0));
  end loop;
  if v_diff > 0 then
    v_cur := v_cur || jsonb_build_object('account_id', erp.adjust_account(p_company, '4752', 'Hacienda Pública, acreedora por impuesto sobre sociedades'), 'debit', 0, 'credit', v_diff);
  elsif v_diff < 0 then
    v_cur := v_cur || jsonb_build_object('account_id', erp.adjust_account(p_company, '4709', 'Hacienda Pública, deudora por devolución de impuestos'), 'debit', -v_diff, 'credit', 0);
  end if;
  v_e1 := erp.corporate_tax_entry(p_company, v_fy.ending_date, 'Impuesto sobre Sociedades ' || p_year || ' · impuesto corriente', v_cur);

  -- impuesto diferido
  v_d := round((g->>'temporary_increase')::numeric * (g->>'deferred_rate')::numeric / 100, 2) - round((g->>'temporary_decrease')::numeric * (g->>'deferred_rate')::numeric / 100, 2);
  if v_d <> 0 then
    v_def := v_def || jsonb_build_object('account_id', erp.adjust_account(p_company, '4740', 'Activos por diferencias temporarias deducibles'),
                                         'debit', greatest(v_d, 0), 'credit', greatest(-v_d, 0));
  end if;
  if (g->>'loss_credit')::numeric > 0 or (g->>'loss_credit_used')::numeric > 0 then
    v_def := v_def || jsonb_build_object('account_id', erp.adjust_account(p_company, '4745', 'Crédito por pérdidas a compensar del ejercicio'),
                                         'debit', (g->>'loss_credit')::numeric, 'credit', (g->>'loss_credit_used')::numeric);
  end if;
  if v_dtax <> 0 then
    v_def := v_def || jsonb_build_object('account_id', erp.adjust_account(p_company, '6301', 'Impuesto diferido'),
                                         'debit', greatest(v_dtax, 0), 'credit', greatest(-v_dtax, 0));
  end if;
  v_e2 := erp.corporate_tax_entry(p_company, v_fy.ending_date, 'Impuesto sobre Sociedades ' || p_year || ' · impuesto diferido', v_def);

  update erp.corporate_tax_returns set status = 'posted', result = g - 'status' - 'return_id', current_entry_id = v_e1,
    deferred_entry_id = v_e2, posted_at = now() where id = v_ret;
  return g || jsonb_build_object('status', 'posted', 'return_id', v_ret,
    'current_entry_no', (select entry_no from erp.journal_entries where id = v_e1),
    'deferred_entry_no', (select entry_no from erp.journal_entries where id = v_e2));
end $function$;

CREATE OR REPLACE FUNCTION erp.equity_distribution_preview(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_date date := (p->>'date')::date;
  v_form text; v_res numeric; v_cap numeric; v_res112 numeric; v_losses numeric; v_interim numeric; v_nw numeric;
  v_offset numeric; v_legal_full numeric; v_legal_min numeric; v_legal numeric; v_div numeric; v_avail numeric; v_vol numeric;
  v_ric erp.ric_allocations; v_ric_amt numeric := 0;   -- v1.9.0
  v_warn jsonb := '[]'; v_ok boolean := true; v_below boolean; v_min10 numeric;
begin
  if not erp.can_read(v_company) then raise exception 'No permission to read this company'; end if;
  select legal_form into v_form from erp.companies where id = v_company;
  v_res := erp.equity_bal(v_company, '129', v_date);
  v_cap := erp.equity_bal(v_company, '100', v_date);
  v_res112 := erp.equity_bal(v_company, '112', v_date);
  v_losses := -erp.equity_bal(v_company, '121', v_date);
  v_interim := -erp.equity_bal(v_company, '557', v_date);
  v_nw := erp.equity_net_worth(v_company, v_date, false) + v_interim;   -- antes del reparto (el dividendo a cuenta es parte del dividendo)
  -- v1.9.0 · la RIC del año anterior, con su impuesto ya contabilizado y sin repartir: va a su propia reserva (ADR 0120)
  select r.* into v_ric from erp.ric_allocations r where r.company_id = v_company and r.year = extract(year from v_date)::int - 1 and erp.ric_distribution_of(r.id) is null
    and exists (select 1 from erp.corporate_tax_returns t join erp.fiscal_years f on f.id = t.fiscal_year_id where f.company_id = v_company and f.year = r.year and t.status = 'posted');
  v_ric_amt := coalesce(v_ric.amount, 0);
  v_div := round(coalesce((p->>'dividend')::numeric, greatest(v_ric.dividend, v_interim)), 2);
  if v_res = 0 then
    return jsonb_build_object('result', 0, 'ok', false, 'warnings', jsonb_build_array(jsonb_build_object('code', 'no_result')));
  end if;
  if v_res < 0 then
    -- pérdida: a la 121 y nada más
    if v_div > 0 or v_interim > 0 then v_ok := false; v_warn := v_warn || jsonb_build_object('code', 'dividend_with_loss'); end if;
    return jsonb_build_object('result', v_res, 'loss', -v_res, 'legal_reserve', 0, 'legal_reserve_min', 0, 'offset_losses', 0,
      'dividend', 0, 'interim', v_interim, 'complementary', 0, 'voluntary', 0, 'net_worth_before', v_nw, 'net_worth_after', v_nw,
      'capital', v_cap, 'ok', v_ok, 'warnings', v_warn, 'legal_form', v_form);
  end if;
  -- beneficio: si las pérdidas dejan el patrimonio neto por debajo del capital, primero compensar (art. 273.2 LSC y
  -- art. 28.3 Resolución ICAC 5-3-2019); si no, primero la reserva legal (art. 274.1 LSC), y el resto puede compensar
  -- pérdidas (v0.60.6, AF-11 y AF-14)
  v_legal_full := erp.equity_legal_reserve(v_form, v_cap, v_res112, v_res);
  v_below := v_losses > 0 and v_nw < v_cap;
  if v_below then
    v_offset := least(v_losses, v_res, coalesce((p->>'offset_losses')::numeric, v_losses));
    if v_offset < least(v_losses, v_res) then
      v_ok := false; v_warn := v_warn || jsonb_build_object('code', 'losses_must_be_offset', 'min', least(v_losses, v_res));
    end if;
    v_legal_min := least(v_legal_full, greatest(0, v_res - v_offset));
    if v_legal_min < v_legal_full then
      v_warn := v_warn || jsonb_build_object('code', 'losses_before_legal_reserve', 'min', v_legal_min);
    end if;
  else
    v_legal_min := v_legal_full;
    v_offset := least(v_losses, greatest(0, v_res - v_legal_min), coalesce((p->>'offset_losses')::numeric, v_losses));
  end if;
  v_legal := round(coalesce((p->>'legal_reserve')::numeric, v_legal_min), 2);
  if v_legal < v_legal_min then v_ok := false; v_warn := v_warn || jsonb_build_object('code', 'legal_reserve_below_min', 'min', v_legal_min); end if;
  v_avail := v_res - v_offset - v_legal;
  v_vol := v_avail - v_div - v_ric_amt;
  if v_ric_amt > trunc(greatest(v_avail - v_div, 0) * 0.90, 2) then v_ok := false; v_warn := v_warn || jsonb_build_object('code', 'ric_above_limit', 'limit', trunc(greatest(v_avail - v_div, 0) * 0.90, 2)); end if;
  if v_div < v_interim then v_ok := false; v_warn := v_warn || jsonb_build_object('code', 'dividend_below_interim', 'interim', v_interim); end if;
  if v_vol < 0 then v_ok := false; v_warn := v_warn || jsonb_build_object('code', 'dividend_above_available', 'available', v_avail); end if;
  -- art. 273.2: después del reparto, el patrimonio neto no puede quedar por debajo del capital (AF-15, opción b: quedar
  -- pérdidas sin compensar ya no lo impide por sí solo)
  if v_div > 0 and v_nw - v_div < v_cap then
    v_ok := false; v_warn := v_warn || jsonb_build_object('code', 'net_worth_below_capital', 'net_worth_after', v_nw - v_div, 'capital', v_cap);
  end if;
  -- art. 326 (AF-13): después de una reducción de capital por pérdidas, siempre, la reserva legal al 10 % del capital
  if v_div > 0 and exists (select 1 from erp.equity_operations o where o.company_id = v_company and o.kind = 'capital_reduction'
                           and o.status = 'posted' and o.op_date <= v_date) then
    v_min10 := round(v_cap * 0.10, 2);
    if v_res112 + v_legal < v_min10 then
      v_ok := false; v_warn := v_warn || jsonb_build_object('code', 'legal_reserve_below_10_after_reduction', 'min', v_min10 - v_res112);
    end if;
  end if;
  if v_losses > 0 and v_offset < v_losses then v_warn := v_warn || jsonb_build_object('code', 'losses_left', 'left', v_losses - v_offset); end if;
  return jsonb_build_object('result', v_res, 'loss', 0, 'offset_losses', v_offset, 'legal_reserve', v_legal, 'legal_reserve_min', v_legal_min,
    'dividend', v_div, 'interim', v_interim, 'complementary', v_div - v_interim, 'voluntary', v_vol, 'available', v_avail, 'ric', v_ric_amt, 'ric_allocation_id', v_ric.id,
    'net_worth_before', v_nw, 'net_worth_after', v_nw - v_div, 'capital', v_cap, 'legal_reserve_before', v_res112,
    'low_capital_sl', v_form = 'sl' and v_cap < 3000, 'ok', v_ok, 'warnings', v_warn, 'legal_form', v_form);
end $function$;

CREATE OR REPLACE FUNCTION erp.equity_distribution(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_date date := (p->>'date')::date; v_code text; g jsonb; v_res numeric; e1 uuid;
  v_lines jsonb; a_129 uuid; a_121 uuid;
begin
  v_code := erp.equity_start(v_company, v_date);
  g := erp.equity_distribution_preview(p);
  if (g->>'result')::numeric = 0 then raise exception 'There is no result to distribute on %: close the previous year first', v_date; end if;
  if not (g->>'ok')::boolean then
    raise exception 'The distribution is not valid: %', (select string_agg(w->>'code', ', ') from jsonb_array_elements(g->'warnings') w where w->>'code' <> 'losses_left');
  end if;
  v_res := (g->>'result')::numeric;
  select g2.id into a_129 from erp.gl_accounts g2 where g2.company_id = v_company and g2.account_type = 'posting' and g2.account_no like '129%'
  order by (select abs(coalesce(sum(l.credit - l.debit), 0)) from erp.journal_lines l where l.gl_account_id = g2.id) desc limit 1;
  if v_res < 0 then
    a_121 := erp.adjust_account(v_company, '121', 'Resultados negativos de ejercicios anteriores');
    v_lines := jsonb_build_array(erp.equity_line(a_121, -v_res, 0), erp.equity_line(a_129, 0, -v_res));
  else
    v_lines := jsonb_build_array(erp.equity_line(a_129, v_res, 0));
    if (g->>'offset_losses')::numeric > 0 then
      v_lines := v_lines || erp.equity_line((select id from erp.gl_accounts where company_id = v_company and account_type = 'posting' and account_no like '121%' order by account_no limit 1), 0, (g->>'offset_losses')::numeric);
    end if;
    if (g->>'legal_reserve')::numeric > 0 then v_lines := v_lines || erp.equity_line(erp.adjust_account(v_company, '112', 'Reserva legal'), 0, (g->>'legal_reserve')::numeric); end if;
    if (g->>'interim')::numeric > 0 then
      v_lines := v_lines || erp.equity_line((select id from erp.gl_accounts where company_id = v_company and account_type = 'posting' and account_no like '557%' order by account_no limit 1), 0, (g->>'interim')::numeric);
    end if;
    if (g->>'complementary')::numeric > 0 then v_lines := v_lines || erp.equity_line(erp.adjust_account(v_company, '526', 'Dividendo activo a pagar'), 0, (g->>'complementary')::numeric); end if;
    if (g->>'ric')::numeric > 0 then v_lines := v_lines || erp.equity_line(erp.adjust_account(v_company, (select r.account_prefix from erp.ric_allocations r where r.id = (g->>'ric_allocation_id')::uuid), 'Reserva para inversiones en Canarias'), 0, (g->>'ric')::numeric); end if;   -- v1.9.0
    if (g->>'voluntary')::numeric > 0 then v_lines := v_lines || erp.equity_line(erp.adjust_account(v_company, '113', 'Reservas voluntarias'), 0, (g->>'voluntary')::numeric); end if;
  end if;
  e1 := erp.equity_entry(v_company, v_date, 'Distribución del resultado (acuerdo de la junta)', v_code, v_lines);
  return erp.equity_save(v_company, v_code, 'distribution', v_date, 'Distribución del resultado', p, g, array[e1]);
end $function$;

-- ---------------------------------------------------------------------
-- 7) Reserva de reposición de mobiliario: gestión, sin asientos
-- ---------------------------------------------------------------------
create or replace function erp.save_ffe_rule(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_pct numeric := nullif(btrim(p->>'pct'), '')::numeric; v_start date := date_trunc('month', nullif(btrim(p->>'start_month'), '')::date)::date; v_pre text[];
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the replacement reserve of this company'; end if;
  if v_pct is null or v_pct <= 0 or v_pct > 100 then raise exception 'The replacement reserve is a percentage of revenue, over 0 and up to 100'; end if;
  if v_start is null then raise exception 'Choose the first month of the replacement reserve'; end if;
  if jsonb_typeof(p->'asset_prefixes') = 'array' then select array_agg(distinct btrim(q)) into v_pre from jsonb_array_elements_text(p->'asset_prefixes') q where btrim(q) <> ''; end if;
  if exists (select 1 from unnest(v_pre) q where q !~ '^21[1-9][0-9]*$') then raise exception 'The furniture accounts start with 21, for example 215 or 216'; end if;
  insert into erp.ffe_reserve_rules (company_id, pct, start_month, asset_prefixes) values (v_company, v_pct, v_start, coalesce(v_pre, array['215', '216']))
  on conflict (company_id) do update set pct = excluded.pct, start_month = excluded.start_month, asset_prefixes = coalesce(v_pre, ffe_reserve_rules.asset_prefixes), updated_at = now();
  return jsonb_build_object('pct', v_pct, 'start_month', v_start);
end $$;

-- Del primer mes de la regla al elegido. Ingresos: 70 y 75. Gasto real: lo comprado en las cuentas del mobiliario. Amortización: la de esas cuentas
create or replace function erp.ffe_reserve(p_company uuid, p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare u erp.ffe_reserve_rules; m date; v_months jsonb; t record; v_bank numeric := 0; v_acc text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select * into u from erp.ffe_reserve_rules where company_id = p_company;
  m := date_trunc('month', coalesce(p_month, (select max(e.posting_date) from erp.journal_entries e where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal')))::date;
  if u.company_id is null or m is null then return jsonb_build_object('rule', null, 'month', m); end if;
  if m > u.start_month + interval '10 years' then raise exception 'The replacement reserve covers ten years at most'; end if;
  with k as (select date_trunc('month', e.posting_date)::date as mo,
      sum(l.credit - l.debit) filter (where g.account_no ~ '^7[05]') as rev,
      sum(l.debit) filter (where g.account_no ~ ('^(' || array_to_string(u.asset_prefixes, '|') || ')') and e.reversal_of is null and e.reversed_by is null) as spent,
      sum(l.credit - l.debit) filter (where g.account_no ~ ('^28(' || (select string_agg(substr(q, 2), '|') from unnest(u.asset_prefixes) q) || ')') and exists (select 1 from erp.journal_lines d join erp.gl_accounts h on h.id = d.gl_account_id where d.entry_id = e.id and h.account_no like '681%')) as dep
    from erp.journal_entries e join erp.journal_lines l on l.entry_id = e.id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal' and e.posting_date >= u.start_month and e.posting_date < m + interval '1 month' and g.account_no ~ '^(7[05]|2)'
    group by 1),
  z as (select s::date as mo, coalesce(k.rev, 0) as rev, round(greatest(coalesce(k.rev, 0), 0) * u.pct / 100, 2) as res, coalesce(k.spent, 0) as spent, coalesce(k.dep, 0) as dep from generate_series(u.start_month, m, interval '1 month') s left join k on k.mo = s::date)
  select jsonb_agg(jsonb_build_object('month', z.mo, 'revenue', z.rev, 'reserve', z.res, 'spent', z.spent, 'depreciation', z.dep) order by z.mo), coalesce(sum(z.rev), 0) as rev, coalesce(sum(z.res), 0) as res, coalesce(sum(z.spent), 0) as spent, coalesce(sum(z.dep), 0) as dep into t from z;
  if u.bank_account_id is not null then
    select g.account_no into v_acc from erp.gl_accounts g where g.id = u.bank_account_id;
    select coalesce(sum(case when x.to_account_id = u.bank_account_id then x.amount else -x.amount end), 0) into v_bank from erp.cash_transfers x
    where x.company_id = p_company and u.bank_account_id in (x.to_account_id, x.from_account_id) and x.transfer_date < m + interval '1 month' and x.cancel_entry_id is null;
  end if;
  return jsonb_build_object('rule', jsonb_build_object('pct', u.pct, 'start_month', u.start_month, 'asset_prefixes', to_jsonb(u.asset_prefixes)), 'month', m, 'months', coalesce(t.jsonb_agg, '[]'::jsonb),
    'this_month', t.jsonb_agg->-1, 'revenue', t.rev, 'reserve', t.res, 'spent', t.spent, 'balance', t.res - t.spent, 'depreciation', t.dep,
    'bank_account_no', v_acc, 'bank', v_bank, 'to_transfer', greatest(t.res - t.spent - v_bank, 0));
end $$;

-- Apartar el dinero en una cuenta bancaria propia: un traspaso entre bancos (572 a 572), sin cuenta de resultados
create or replace function erp.ffe_transfer(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(btrim(p->>'date'), '')::date; v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2); u erp.ffe_reserve_rules; r jsonb; v_no text; v_len int; n int; t record;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the replacement reserve of this company'; end if;
  perform pg_advisory_xact_lock(hashtext('ffe/' || v_company));
  select * into u from erp.ffe_reserve_rules where company_id = v_company;
  if u.company_id is null then raise exception 'Set the percentage of the replacement reserve first'; end if;
  if v_date is null then raise exception 'Choose the date'; end if;
  r := erp.ffe_reserve(v_company, v_date);
  if v_amount is null or v_amount <= 0 then raise exception 'Write how much money is set aside'; end if;
  if v_amount > (r->>'to_transfer')::numeric then raise exception 'The reserve still to be set aside is % on that date', r->>'to_transfer'; end if;
  if u.bank_account_id is null then
    select posting_account_digits into v_len from erp.companies where id = v_company;
    for n in 2..99 loop
      v_no := '572' || lpad(n::text, v_len - 3, '0');
      exit when not exists (select 1 from erp.gl_accounts g where g.company_id = v_company and g.account_no = v_no);
    end loop;
    perform erp.create_posting_account(v_company, v_no, 'Banco · reserva de reposición de mobiliario', 'Bank · furniture replacement reserve');
    perform erp.save_cash_account(jsonb_build_object('company_id', v_company, 'account_no', v_no, 'kind', 'bank'));
    update erp.ffe_reserve_rules set bank_account_id = (select g.id from erp.gl_accounts g where g.company_id = v_company and g.account_no = v_no) where company_id = v_company;
  else select g.account_no into v_no from erp.gl_accounts g where g.id = u.bank_account_id; end if;
  select * into t from erp.post_cash_transfer(jsonb_build_object('company_id', v_company, 'transfer_date', v_date, 'amount', v_amount, 'from_account_no', p->>'from_account_no', 'to_account_no', v_no, 'description', 'Dinero apartado para renovar el mobiliario'));
  return jsonb_build_object('entry_no', t.entry_no, 'account_no', v_no, 'amount', v_amount);
end $$;

-- ---------------------------------------------------------------------
-- 8) El caso del hotel: la regla del 4 % con la carga; la RIC, en un paso aparte (cierra 2026)
-- ---------------------------------------------------------------------
create or replace function erp.hotel_ric_state(p_company uuid)
returns text language sql stable security definer set search_path = erp, public as $$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.ric_allocations a where a.company_id = c.id and a.year = 2026) then 'done'
              when exists (select 1 from erp.corporate_tax_returns r join erp.fiscal_years f on f.id = r.fiscal_year_id where f.company_id = c.id and f.year = 2026 and r.status = 'posted')
                or exists (select 1 from erp.fiscal_years f where f.company_id = c.id and f.year = 2026 and f.status = 'closed') then 'closed'
              when (select count(*) from erp.tax_settlements s where s.company_id = c.id and s.tax_type = 'IGIC' and s.year = 2026 and s.status = 'posted') < 4 then 'settle'
              else 'pending' end
  from erp.companies c where c.id = p_company and erp.can_read(c.id);
$$;

-- La Junta dota la mitad de la RIC máxima, se cierra 2026, se reparte el resultado el 30-06-2027 y queda el plan de inversión, a escala
create or replace function erp.hotel_ric_case(p_company uuid)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_state text; l jsonb; x jsonb; v_amount numeric; v_id uuid; v_a numeric; v_b numeric; v_dept uuid;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  v_state := erp.hotel_ric_state(p_company);
  if v_state is null then raise exception 'This step is only for the hotel case, once it is fully loaded'; end if;
  if v_state = 'done' then raise exception 'The RIC of 2026 is already in this company'; end if;
  if v_state = 'closed' then raise exception 'The corporate tax of 2026 is already posted in this company: undo it to add the RIC'; end if;
  if v_state = 'settle' then raise exception 'Settle the four quarters of 2026 before adding the RIC'; end if;
  l := erp.ric_limit(p_company, 2026, 100000);
  v_amount := round((l->>'limit')::numeric * 0.50, 2);
  x := erp.ric_allocate(jsonb_build_object('company_id', p_company, 'year', 2026, 'amount', v_amount, 'dividend', 100000)); v_id := (x->>'id')::uuid;
  -- el impuesto, en la cuenta por departamentos: por debajo del GOP
  select d.id into v_dept from erp.departments d where d.company_id = p_company and d.code = 'BAJ';
  insert into erp.account_departments (company_id, gl_account_id, department_id) select p_company, g.id, v_dept from erp.gl_accounts g where g.company_id = p_company and g.account_no like '6300%' and g.account_type = 'posting' and v_dept is not null on conflict do nothing;
  perform erp.close_fiscal_year(p_company, 2026, true);
  perform erp.ric_distribute(v_id, date '2027-06-30');
  -- el plan, a escala: 180, 70 y 50 de cada 300
  v_a := round(v_amount * 180 / 300, 2); v_b := round(v_amount * 70 / 300, 2);
  insert into erp.ric_investments (company_id, allocation_id, description, kind, amount, planned_date) values
    (p_company, v_id, 'Renovar 40 habitaciones (elementos nuevos)', 'A', v_a, date '2027-11-30'),
    (p_company, v_id, 'Equipo nuevo de cocina', 'A', v_b, date '2028-05-31'),
    (p_company, v_id, 'Placas solares', 'C', v_amount - v_a - v_b, date '2028-10-31');
  return x;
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
  if v_case = 'cardon_azul' then perform erp.recipe_case_cardon(p_company); perform erp.hotel_case_bookings(p_company);   -- v1.6.0 y v1.7.0
    insert into erp.ffe_reserve_rules (company_id, pct, start_month) values (p_company, 4, date '2026-01-01') on conflict (company_id) do nothing; end if;   -- v1.9.0
  if v_case = 'mareta_alta' then perform erp.capacity_case_mareta(p_company); end if;   -- v1.0.0
  if exists (select 1 from erp.budget_models where company_id = p_company and year = 2026) then return true; end if;
  select * into x from erp.flash_case_plan(v_case);
  if x.engine is null then return false; end if;
  insert into erp.budget_models (company_id, year, engine, assumptions, purpose, daily) values (p_company, 2026, x.engine, x.assumptions, 'daily', x.daily) returning id into v_id;
  perform erp.budget_model_fill(v_id);
  delete from erp.budget_cash_lines where model_id = v_id;   -- es la base del plan diario: no tiene tesorería ni balance
  return true;
end $function$;

CREATE OR REPLACE FUNCTION erp.hotel_front_state(p_company uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.stays s where s.company_id = c.id and s.code = 'AN-2607-1') then 'done'
              when exists (select 1 from erp.fiscal_years f where f.company_id = c.id and f.year = 2026 and f.status = 'closed') then 'closed' else 'pending' end   -- v1.9.0: con 2026 cerrado ya no se puede añadir
 
  from erp.companies c where c.id = p_company;
$function$;

CREATE OR REPLACE FUNCTION erp.hotel_prepaid_state(p_company uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.stays s where s.company_id = c.id and s.code = 'VIR-2607-1') then 'done'
              when exists (select 1 from erp.fiscal_years f where f.company_id = c.id and f.year = 2026 and f.status = 'closed') then 'closed' else 'pending' end   -- v1.9.0: con 2026 cerrado ya no se puede añadir
 
  from erp.companies c where c.id = p_company and erp.can_read(c.id);
$function$;

-- ---------------------------------------------------------------------
-- 9) Permisos y casos ya cargados
-- ---------------------------------------------------------------------
revoke all on function erp.ric_figures(jsonb, numeric), erp.ric_distribution_of(uuid) from public, anon, authenticated;
revoke all on function erp.ric_limit(uuid, int, numeric, numeric, numeric, numeric), erp.ric_allocate(jsonb), erp.ric_distribute(uuid, date), erp.ric_cancel(uuid), erp.save_ric_investment(jsonb), erp.delete_ric_investment(uuid),
  erp.ric_status(uuid, date, boolean, uuid[], numeric), erp.ric_regularize(uuid, date, numeric), erp.save_ffe_rule(jsonb), erp.ffe_reserve(uuid, date), erp.ffe_transfer(jsonb), erp.hotel_ric_state(uuid), erp.hotel_ric_case(uuid) from public, anon;
grant execute on function erp.ric_limit(uuid, int, numeric, numeric, numeric, numeric), erp.ric_allocate(jsonb), erp.ric_distribute(uuid, date), erp.ric_cancel(uuid), erp.save_ric_investment(jsonb), erp.delete_ric_investment(uuid),
  erp.ric_status(uuid, date, boolean, uuid[], numeric), erp.ric_regularize(uuid, date, numeric), erp.save_ffe_rule(jsonb), erp.ffe_reserve(uuid, date), erp.ffe_transfer(jsonb), erp.hotel_ric_state(uuid), erp.hotel_ric_case(uuid) to authenticated;

-- Los hoteles del caso que ya están cargados reciben la regla del 4 %. Ningún asiento cambia: la RIC se añade con su botón
insert into erp.ffe_reserve_rules (company_id, pct, start_month)
select c.id, 4, date '2026-01-01' from erp.companies c where c.case_key = 'cardon_azul' and not exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) on conflict (company_id) do nothing;
