-- =====================================================================
-- 0137 · v0.98.0 · FINANCIERA IV: errores, cambios de criterio y de estimación, hechos posteriores y operaciones
--        vinculadas (ADR 0109)
-- ---------------------------------------------------------------------
-- Diseño v0.98.0 (22-12-2026), criterios de Control AF-145 (de memoria: todos PENDIENTES DE VALIDAR por Diosvely).
--   · Error de un ejercicio cerrado y cambio de criterio (erp.prior_period_adjustment, erp.inventory_method_change): contra
--     reservas (113, o 121), netos de su impuesto (4752, 4709 o 4740). Nunca a la PyG. Se marca que hay que reexpresar los
--     comparativos y la memoria lo explica. Lo que se recupera (un gasto anticipado) se imputa después, mes a mes
--     (erp.prior_period_release).
--   · Cambio de estimación (erp.estimate_change): prospectivo. Nueva vida útil o nuevo valor residual de un inmovilizado
--     desde una fecha; la amortización pasada no se toca. Sin asiento: cambia la cuota futura.
--   · Hechos posteriores (erp.register_subsequent_event): «ajusta» (ya existía el 31-12: asiento con esa fecha) o «solo
--     memoria». Con el ejercicio abierto y hasta la formulación: tres meses como mucho (art. 253 LSC).
--   · Operaciones vinculadas: la factura se registra a valor razonable y la diferencia con el precio va a reservas (113):
--     reparto si la sociedad pierde, aportación si gana. El IGIC o el IVA, sobre el precio pactado (pendiente de validar).
-- El caso «Salsas Laurisilva»: pasos 56 a 64, que en el modo completo se cargan por tandas con erp.case_continue. Lo que
-- crea erp.create_case_company en su primera llamada no cambia.
-- Pruebas: fase 121. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.prior_period_adjustments (
  id                  uuid primary key default gen_random_uuid(),
  company_id          uuid not null references erp.companies(id) on delete cascade,
  code                text not null,
  kind                text not null check (kind in ('error', 'policy')),
  affected_year       int not null,
  adjustment_date     date not null,
  description         text not null check (btrim(description) <> ''),
  gross               numeric(15,2) not null,             -- + aumenta las reservas · − las reduce (antes de impuestos)
  tax_rate            numeric(5,2) not null default 0 check (tax_rate between 0 and 100),
  tax                 numeric(15,2) not null default 0,   -- con el signo de gross
  net                 numeric(15,2) not null,
  reserve_account_id  uuid references erp.gl_accounts(id),
  tax_account_id      uuid references erp.gl_accounts(id),
  account_id          uuid references erp.gl_accounts(id),   -- la cuenta de balance que se corrige (null: varias, en details)
  restate_comparatives boolean not null default true,
  release_account_id  uuid references erp.gl_accounts(id),   -- a qué gasto o ingreso se imputa después
  release_start       date,
  release_months      int check (release_months > 0),
  details             jsonb not null default '{}',
  warnings            jsonb not null default '[]',
  entry_id            uuid references erp.journal_entries(id),
  status              text not null default 'active' check (status in ('active', 'cancelled')),
  created_by          uuid default auth.uid(),
  created_at          timestamptz not null default now(),
  unique (company_id, code),
  check (net = gross - tax),
  check ((release_account_id is null) = (release_start is null) and (release_account_id is null) = (release_months is null))
);
create table if not exists erp.prior_period_releases (
  id            uuid primary key default gen_random_uuid(),
  adjustment_id uuid not null references erp.prior_period_adjustments(id) on delete cascade,
  company_id    uuid not null references erp.companies(id) on delete cascade,
  month         date not null,                             -- el primer día del mes imputado
  amount        numeric(15,2) not null,
  entry_id      uuid not null references erp.journal_entries(id),
  created_at    timestamptz not null default now(),
  unique (adjustment_id, month)
);
create table if not exists erp.stock_method_changes (
  company_id    uuid not null references erp.companies(id) on delete cascade,
  year          int not null,
  method        text not null check (method in ('average', 'fifo')),
  adjustment_id uuid not null references erp.prior_period_adjustments(id) on delete cascade,
  primary key (company_id, year)
);
create table if not exists erp.asset_estimate_changes (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid not null references erp.companies(id) on delete cascade,
  asset_id        uuid not null references erp.fixed_assets(id) on delete cascade,
  effective_date  date not null,
  old_life_months int not null, new_life_months int not null check (new_life_months > 0),
  old_residual    numeric(15,2) not null, new_residual numeric(15,2) not null check (new_residual >= 0),
  net_value       numeric(15,2) not null,                  -- valor en libros el día antes
  old_monthly     numeric(15,2) not null, new_monthly numeric(15,2) not null,
  reason          text not null check (btrim(reason) <> ''),
  created_by      uuid default auth.uid(),
  created_at      timestamptz not null default now(),
  unique (asset_id, effective_date)
);
create table if not exists erp.accounts_formulations (
  company_id    uuid not null references erp.companies(id) on delete cascade,
  year          int not null,
  formulated_on date not null,
  created_by    uuid default auth.uid(),
  created_at    timestamptz not null default now(),
  primary key (company_id, year)
);
create table if not exists erp.subsequent_events (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies(id) on delete cascade,
  year             int not null,                           -- el ejercicio cuyas cuentas se están cerrando
  event_date       date not null,
  description      text not null check (btrim(description) <> ''),
  kind             text not null check (kind in ('adjusts', 'disclosure')),
  estimated_effect numeric(15,2) not null check (estimated_effect >= 0),
  notes            text,
  partner_id       uuid references erp.business_partners(id),
  impairment_ids   uuid[] not null default '{}',
  entry_ids        uuid[] not null default '{}',
  status           text not null default 'active' check (status in ('active', 'cancelled')),
  created_by       uuid default auth.uid(),
  created_at       timestamptz not null default now(),
  check (kind = 'adjusts' or cardinality(entry_ids) = 0)
);
create table if not exists erp.related_parties (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies(id) on delete cascade,
  partner_id  uuid not null references erp.business_partners(id) on delete cascade,
  relation    text not null check (relation in ('shareholder', 'shareholder_company', 'director', 'family', 'group')),
  notes       text,
  created_at  timestamptz not null default now(),
  unique (company_id, partner_id)
);
create table if not exists erp.related_party_operations (
  invoice_id  uuid primary key references erp.invoices(id) on delete cascade,
  company_id  uuid not null references erp.companies(id) on delete cascade,
  partner_id  uuid not null references erp.business_partners(id),
  price       numeric(15,2) not null,                      -- base pactada (con signo: negativa en una rectificativa)
  fair_value  numeric(15,2) not null,
  difference  numeric(15,2) not null,                      -- precio − valor razonable
  effect      text not null check (effect in ('none', 'distribution', 'contribution')),
  created_at  timestamptz not null default now(),
  check (difference = price - fair_value)
);

create index if not exists prior_adjustments_entry_idx on erp.prior_period_adjustments (entry_id);
create index if not exists prior_adjustments_account_idx on erp.prior_period_adjustments (account_id);
create index if not exists prior_adjustments_reserve_idx on erp.prior_period_adjustments (reserve_account_id);
create index if not exists prior_adjustments_tax_idx on erp.prior_period_adjustments (tax_account_id);
create index if not exists prior_adjustments_release_idx on erp.prior_period_adjustments (release_account_id);
create index if not exists prior_releases_company_idx on erp.prior_period_releases (company_id);
create index if not exists prior_releases_entry_idx on erp.prior_period_releases (entry_id);
create index if not exists stock_method_changes_adj_idx on erp.stock_method_changes (adjustment_id);
create index if not exists estimate_changes_company_idx on erp.asset_estimate_changes (company_id, effective_date);
create index if not exists subsequent_events_company_idx on erp.subsequent_events (company_id, year);
create index if not exists subsequent_events_partner_idx on erp.subsequent_events (partner_id);
create index if not exists related_parties_partner_idx on erp.related_parties (partner_id);
create index if not exists related_operations_company_idx on erp.related_party_operations (company_id);
create index if not exists related_operations_partner_idx on erp.related_party_operations (partner_id);

do $$ declare t text; begin
  foreach t in array array['prior_period_adjustments', 'prior_period_releases', 'stock_method_changes', 'asset_estimate_changes',
                           'accounts_formulations', 'subsequent_events', 'related_parties', 'related_party_operations'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) Error de otro año y cambio de criterio: contra reservas
-- ---------------------------------------------------------------------
-- El efecto en el impuesto y lo que queda en reservas, como función pura (la misma cuenta está en Vitest)
create or replace function erp.prior_tax_effect(p_gross numeric, p_rate numeric)
returns table (tax numeric, net numeric) language sql immutable as $$
  select round(p_gross * p_rate / 100, 2), p_gross - round(p_gross * p_rate / 100, 2);
$$;

-- El núcleo: valida ejercicios, reservas e impuesto, y hace un solo asiento. p_lines: [{account_id, amount}], con el signo
-- del efecto en reservas (+ la cuenta va al Debe). Solo la llaman las funciones de este apartado.
create or replace function erp.prior_adjust_core(p jsonb, p_lines jsonb)
returns uuid language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_co uuid := (p->>'company_id')::uuid; v_kind text := p->>'kind'; v_year int := (p->>'affected_year')::int;
  v_date date := nullif(p->>'date', '')::date; v_desc text := btrim(coalesce(p->>'description', ''));
  v_res text := coalesce(nullif(p->>'reserve', ''), '113');
  v_rate numeric := coalesce(nullif(p->>'tax_rate', '')::numeric, 25);
  v_tacc text; v_fy erp.fiscal_years; v_old erp.fiscal_years; v_cit jsonb; v_warn jsonb := '[]';
  v_gross numeric; v_tax numeric; v_net numeric; v_code text; v_entry uuid; v_id uuid; v_n int := 0; l record;
  v_res_id uuid; v_tax_id uuid;
begin
  if v_co is null or not erp.can_write(v_co) then raise exception 'No permission to write in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('prior_adjust/' || v_co));
  if v_kind is null or v_kind not in ('error', 'policy') then raise exception 'Choose: an error or a change of accounting policy'; end if;
  if v_desc = '' then raise exception 'Explain what is being corrected'; end if;
  if v_date is null then raise exception 'The date is required'; end if;
  if v_res not in ('113', '121') then raise exception 'The adjustment goes to reserves: account 113 or 121'; end if;
  if v_rate < 0 or v_rate > 100 then raise exception 'The tax rate must be between 0 and 100'; end if;

  select * into v_old from erp.fiscal_years where company_id = v_co and year = v_year;
  if not found then raise exception 'Fiscal year % does not exist', v_year; end if;
  if v_old.status <> 'closed' then raise exception 'Fiscal year % is still open: correct the entry itself, not the reserves', v_year; end if;
  select * into v_fy from erp.fiscal_years where company_id = v_co and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if v_old.year >= v_fy.year then raise exception 'The corrected year must be earlier than the date of the correction'; end if;

  select coalesce(sum((x->>'amount')::numeric), 0) into v_gross from jsonb_array_elements(p_lines) x;
  select e.tax, e.net into v_tax, v_net from erp.prior_tax_effect(v_gross, v_rate) e;

  v_tacc := coalesce(nullif(p->>'tax_account', ''), case when v_gross >= 0 then '4752' else '4709' end);
  if v_tacc not in ('4752', '4709', '4740') or (v_gross > 0 and v_tacc = '4709') or (v_gross < 0 and v_tacc = '4752') then
    raise exception 'The tax effect goes to 4752 (more to pay), 4709 (to recover) or 4740 (deferred), according to its sign';
  end if;
  -- ¿Hubo impuesto ese año? Con pérdidas, declarar más o menos no cambia lo que se paga: se avisa, no se decide
  if v_tax <> 0 and v_tacc in ('4752', '4709') then
    select r.result into v_cit from erp.corporate_tax_returns r where r.fiscal_year_id = v_old.id and r.status = 'posted';
    if v_cit is not null and (v_cit->>'base_before_losses')::numeric <= 0 and (v_cit->>'base_before_losses')::numeric + v_gross <= 0 then
      v_warn := v_warn || jsonb_build_object('code', 'no_tax_that_year', 'year', v_year, 'base', (v_cit->>'base_before_losses')::numeric, 'tax', abs(v_tax));
    end if;
  end if;

  if v_gross <> 0 then
    v_res_id := erp.adjust_account(v_co, v_res, case v_res when '113' then 'Reservas voluntarias' else 'Resultados negativos de ejercicios anteriores' end);
    if v_tax <> 0 then
      v_tax_id := erp.adjust_account(v_co, v_tacc, case v_tacc when '4752' then 'Hacienda Pública, acreedora por impuesto sobre sociedades'
        when '4709' then 'Hacienda Pública, deudora por devolución de impuestos' else 'Activos por diferencias temporarias deducibles' end);
    end if;
  end if;
  select 'AJR-' || lpad((count(*) + 1)::text, 4, '0') into v_code from erp.prior_period_adjustments a where a.company_id = v_co;

  if exists (select 1 from jsonb_array_elements(p_lines) x where (x->>'amount')::numeric <> 0) then
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_co, v_fy.id, v_date, left(case v_kind when 'error' then 'Corrección de un error de ' else 'Cambio de criterio · efecto hasta ' end
            || v_year || ' · ' || v_desc, 250), v_code) returning id into v_entry;
    for l in select (x->>'account_id')::uuid as acc, (x->>'amount')::numeric as amt from jsonb_array_elements(p_lines) x
             union all select v_res_id, -v_net where v_net <> 0
             union all select v_tax_id, -v_tax where v_tax <> 0 loop
      continue when l.amt = 0;
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
      values (v_entry, v_co, v_n, l.acc, greatest(l.amt, 0), greatest(-l.amt, 0));
    end loop;
  end if;
  insert into erp.prior_period_adjustments (company_id, code, kind, affected_year, adjustment_date, description, gross, tax_rate, tax, net,
    reserve_account_id, tax_account_id, account_id, restate_comparatives, release_account_id, release_start, release_months, details, warnings, entry_id)
  values (v_co, v_code, v_kind, v_year, v_date, v_desc, v_gross, v_rate, v_tax, v_net, v_res_id, v_tax_id,
    case when jsonb_array_length(p_lines) = 1 then (p_lines->0->>'account_id')::uuid end, coalesce((p->>'restate')::boolean, true),
    (p->>'release_account_id')::uuid, (p->>'release_start')::date, (p->>'release_months')::int, coalesce(p->'details', '{}'), v_warn, v_entry)
  returning id into v_id;
  if v_entry is not null then perform erp.adjust_finish(v_entry); end if;
  return v_id;
end $$;

-- Lo que devuelven a la pantalla: el ajuste con su asiento, cuenta a cuenta
create or replace function erp.prior_adjust_json(p_id uuid)
returns jsonb language sql stable security definer set search_path = erp, public as $$
  select jsonb_build_object('id', a.id, 'code', a.code, 'kind', a.kind, 'affected_year', a.affected_year, 'date', a.adjustment_date,
    'description', a.description, 'gross', a.gross, 'tax_rate', a.tax_rate, 'tax', a.tax, 'net', a.net, 'restate', a.restate_comparatives,
    'status', a.status, 'warnings', a.warnings, 'details', a.details,
    'entry_no', (select e.entry_no from erp.journal_entries e where e.id = a.entry_id),
    'entry_year', extract(year from a.adjustment_date)::int,
    'lines', coalesce((select jsonb_agg(jsonb_build_object('account_no', g.account_no, 'name', g.name, 'debit', l.debit, 'credit', l.credit) order by l.line_no)
                       from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = a.entry_id), '[]'),
    'release', case when a.release_account_id is not null then jsonb_build_object(
      'account_no', (select g.account_no from erp.gl_accounts g where g.id = a.release_account_id), 'start', a.release_start, 'months', a.release_months,
      'done_months', (select count(*) from erp.prior_period_releases r where r.adjustment_id = a.id),
      'done', (select coalesce(sum(r.amount), 0) from erp.prior_period_releases r where r.adjustment_id = a.id),
      'pending', abs(a.gross) - (select coalesce(sum(r.amount), 0) from erp.prior_period_releases r where r.adjustment_id = a.id)) end)
  from erp.prior_period_adjustments a where a.id = p_id and erp.can_read(a.company_id);
$$;

-- p: company_id, kind (error | policy), affected_year, date, description, account_no, amount (+ sube las reservas, − las baja),
--    reserve (113 | 121), tax_rate (25), tax_account (4752 | 4709 | 4740), restate, y para lo que se imputa después:
--    release_account_no, release_start, release_months
create or replace function erp.prior_period_adjustment(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_co uuid := (p->>'company_id')::uuid; v_no text := btrim(coalesce(p->>'account_no', '')); v_amt numeric := round(nullif(p->>'amount', '')::numeric, 2);
  v_acc erp.gl_accounts; v_id uuid; v_rel erp.gl_accounts; v_start date := nullif(p->>'release_start', '')::date; v_months int := nullif(p->>'release_months', '')::int;
begin
  if v_co is null or not erp.can_write(v_co) then raise exception 'No permission to write in this company'; end if;
  if v_amt is null or v_amt = 0 then raise exception 'Write the amount of the correction'; end if;
  if v_no ~ '^[6789]' then raise exception 'A correction of a closed year never goes to the income statement: choose a balance sheet account'; end if;
  if v_no ~ '^(10|11|12|40|41|43|44|57)' then
    raise exception 'Account % cannot be corrected here: customers, suppliers, bank and equity have their own screens', v_no;
  end if;
  -- 480 y 485 se crean si hace falta; las demás tienen que existir
  if v_no ~ '^(480|485)0*1?$' then
    v_id := erp.adjust_account(v_co, left(v_no, 3), case left(v_no, 3) when '480' then 'Gastos anticipados' else 'Ingresos anticipados' end);
    select * into v_acc from erp.gl_accounts where id = v_id;
  else
    select * into v_acc from erp.gl_accounts where company_id = v_co and account_no = v_no and account_type = 'posting';
    if not found then raise exception 'Account % does not exist', v_no; end if;
  end if;
  if nullif(p->>'release_account_no', '') is not null then
    select * into v_rel from erp.gl_accounts where company_id = v_co and account_no = p->>'release_account_no' and account_type = 'posting';
    if not found or v_rel.account_no !~ (case when v_amt > 0 then '^6' else '^7' end) then
      raise exception 'What is released later goes to an expense account (group 6) or an income account (group 7), according to its sign';
    end if;
    if v_start is null or v_months is null or v_months <= 0 then raise exception 'Give the first month and the number of months to release'; end if;
    if v_start <= make_date((p->>'affected_year')::int, 12, 31) then raise exception 'What is released must belong to the years after %', p->>'affected_year'; end if;
    v_start := date_trunc('month', v_start)::date;
  end if;
  v_id := erp.prior_adjust_core((p - 'release_account_id' - 'release_start' - 'release_months' - 'details')
    || case when v_rel.id is not null then jsonb_build_object('release_account_id', v_rel.id, 'release_start', v_start, 'release_months', v_months) else '{}' end,
    jsonb_build_array(jsonb_build_object('account_id', v_acc.id, 'amount', v_amt)));
  return erp.prior_adjust_json(v_id);
end $$;

-- Imputar los meses terminados hasta una fecha: un asiento, con una línea por mes (625 a 480, 200 al mes)
create or replace function erp.prior_period_release(p_correction uuid, p_date date)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a erp.prior_period_adjustments; v_fy erp.fiscal_years; v_entry uuid; v_k int; v_m date; v_amt numeric; v_sum numeric := 0; v_n int := 0; v_no int;
  v_name text[] := array['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
begin
  select * into a from erp.prior_period_adjustments where id = p_correction for update;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'Adjustment not found (or no permission)'; end if;
  if a.status <> 'active' or a.release_account_id is null then raise exception 'Adjustment % has nothing to release', a.code; end if;
  if p_date is null or p_date < a.adjustment_date then raise exception 'The release cannot be earlier than the correction (%)', a.adjustment_date; end if;
  select * into v_fy from erp.fiscal_years where company_id = a.company_id and p_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', p_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  for v_k in 1 .. a.release_months loop
    v_m := (a.release_start + make_interval(months => v_k - 1))::date;
    exit when (v_m + interval '1 month' - interval '1 day')::date > p_date;
    continue when exists (select 1 from erp.prior_period_releases r where r.adjustment_id = a.id and r.month = v_m);
    v_amt := round(abs(a.gross) * v_k / a.release_months, 2) - round(abs(a.gross) * (v_k - 1) / a.release_months, 2);
    if v_entry is null then
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
      values (a.company_id, v_fy.id, p_date, left('Imputación de ' || a.code || ' · ' || a.description, 250), a.code) returning id into v_entry;
    end if;
    v_n := v_n + 1; v_sum := v_sum + v_amt;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_n, a.release_account_id, case when a.gross > 0 then v_amt else 0 end, case when a.gross > 0 then 0 else v_amt end,
            v_name[extract(month from v_m)::int] || ' de ' || extract(year from v_m)::int);
    insert into erp.prior_period_releases (adjustment_id, company_id, month, amount, entry_id) values (a.id, a.company_id, v_m, v_amt, v_entry);
  end loop;
  if v_entry is null then raise exception 'No finished month to release up to %', p_date; end if;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  values (v_entry, a.company_id, v_n + 1, a.account_id, case when a.gross > 0 then 0 else v_sum end, case when a.gross > 0 then v_sum else 0 end);
  v_no := erp.adjust_finish(v_entry);
  return erp.prior_adjust_json(a.id) || jsonb_build_object('months', v_n, 'amount', v_sum, 'release_entry_no', v_no);
end $$;

-- ---------------------------------------------------------------------
-- 3) Cambio de método del almacén (de FIFO a precio medio, o al revés)
-- ---------------------------------------------------------------------
-- Lo que habría en el almacén el día antes con cada método, material a material. No guarda nada.
create or replace function erp.inventory_method_preview(p_company uuid, p_date date, p_method text, p_tax_rate numeric default 25)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_from text; v_mats jsonb; v_g numeric; v_tax numeric; v_net numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  if p_method is null or p_method not in ('average', 'fifo') then raise exception 'Valuation method: weighted average or FIFO (LIFO is not allowed, NRV 10)'; end if;
  if p_date is null or p_date <> date_trunc('year', p_date)::date then raise exception 'A change of method starts on 1 January'; end if;
  if not exists (select 1 from erp.stock_settings where company_id = p_company and start_date < p_date) then
    raise exception 'There is no warehouse with moves before %', p_date;
  end if;
  v_from := erp.stock_method(p_company, extract(year from p_date)::int);
  if exists (select 1 from erp.stock_method_changes c where c.company_id = p_company and c.year >= extract(year from p_date)::int) then
    raise exception 'The method of the warehouse was already changed from %', p_date;
  end if;
  if v_from = p_method then raise exception 'The warehouse already uses that method'; end if;
  if exists (select 1 from erp.stock_moves where company_id = p_company and move_date >= p_date) then
    raise exception 'There are warehouse moves from %: change the method before the first one', p_date;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('code', m.code, 'name', m.name, 'name_en', m.name_en, 'unit', m.unit, 'stock_account', m.stock_account,
           'qty', o.balance_qty, 'old_value', o.balance_value, 'new_value', n.balance_value, 'difference', n.balance_value - o.balance_value) order by m.sort, m.code), '[]'),
         coalesce(sum(n.balance_value - o.balance_value), 0)
    into v_mats, v_g
  from erp.materials m
  cross join lateral (select x.balance_qty, x.balance_value from erp.stock_valuate(m.id) with ordinality x where x.move_date < p_date order by x.ordinality desc limit 1) o
  cross join lateral (select x.balance_value from erp.stock_valuate(m.id, p_method) with ordinality x where x.move_date < p_date order by x.ordinality desc limit 1) n
  where m.company_id = p_company;
  select e.tax, e.net into v_tax, v_net from erp.prior_tax_effect(v_g, p_tax_rate) e;
  return jsonb_build_object('from', v_from, 'to', p_method, 'date', p_date, 'materials', v_mats, 'gross', v_g, 'tax_rate', p_tax_rate, 'tax', v_tax, 'net', v_net);
end $$;

create or replace function erp.inventory_method_change(p_company uuid, p_date date, p_method text, p_reason text default null, p_tax_rate numeric default 25)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v jsonb; v_lines jsonb; v_id uuid; v_year int := extract(year from p_date)::int; m record;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  v := erp.inventory_method_preview(p_company, p_date, p_method, p_tax_rate);
  select coalesce(jsonb_agg(jsonb_build_object('account_id', (select g.id from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting'
                                                              and g.account_no like x.acc || '%' order by g.account_no limit 1), 'amount', x.amt)), '[]')
    into v_lines
  from (select e->>'stock_account' as acc, sum((e->>'difference')::numeric) as amt from jsonb_array_elements(v->'materials') e group by 1
        having sum((e->>'difference')::numeric) <> 0) x;
  if exists (select 1 from jsonb_array_elements(v_lines) x where x->>'account_id' is null) then
    raise exception 'Close the warehouse of the previous year first: its stock is not in the books yet';
  end if;
  v_id := erp.prior_adjust_core(jsonb_build_object('company_id', p_company, 'kind', 'policy', 'affected_year', v_year - 1, 'date', p_date,
    'description', coalesce(nullif(btrim(p_reason), ''), 'Existencias · de ' || case v->>'from' when 'fifo' then 'FIFO' else 'precio medio' end
                            || ' a ' || case p_method when 'fifo' then 'FIFO' else 'precio medio' end),
    'tax_rate', p_tax_rate, 'details', v), v_lines);
  insert into erp.stock_methods (company_id, year, method) values (p_company, v_year, p_method)
  on conflict (company_id, year) do update set method = excluded.method;
  insert into erp.stock_method_changes (company_id, year, method, adjustment_id) values (p_company, v_year, p_method, v_id);
  for m in select id from erp.materials where company_id = p_company loop perform erp.stock_revalue(m.id); end loop;
  return erp.prior_adjust_json(v_id);
end $$;

-- Deshacer un ajuste (y lo que se hubiera imputado), con contraasientos y el ejercicio abierto
create or replace function erp.undo_prior_period_adjustment(p_correction uuid)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a erp.prior_period_adjustments; r record; m record; c erp.stock_method_changes;
begin
  select * into a from erp.prior_period_adjustments where id = p_correction for update;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'Adjustment not found (or no permission)'; end if;
  if a.status <> 'active' then raise exception 'Adjustment % is already undone', a.code; end if;
  if exists (select 1 from erp.fiscal_years where company_id = a.company_id and a.adjustment_date between starting_date and ending_date and status <> 'open') then
    raise exception 'Fiscal year % is closed', extract(year from a.adjustment_date)::int;
  end if;
  select * into c from erp.stock_method_changes where adjustment_id = a.id;
  if c.adjustment_id is not null and exists (select 1 from erp.stock_moves where company_id = a.company_id and move_date >= make_date(c.year, 1, 1)) then
    raise exception 'There are warehouse moves with the new method: the change cannot be undone';
  end if;
  for r in select distinct x.entry_id, e.posting_date from erp.prior_period_releases x join erp.journal_entries e on e.id = x.entry_id
           where x.adjustment_id = a.id order by e.posting_date desc loop
    perform erp.adjust_reverse(r.entry_id, r.posting_date, 'Imputación deshecha');
  end loop;
  delete from erp.prior_period_releases where adjustment_id = a.id;
  if a.entry_id is not null then perform erp.adjust_reverse(a.entry_id, a.adjustment_date, 'Ajuste deshecho'); end if;
  if c.adjustment_id is not null then
    delete from erp.stock_method_changes where adjustment_id = a.id;
    delete from erp.stock_methods where company_id = a.company_id and year = c.year;
    if erp.stock_method(a.company_id, c.year) <> a.details->>'from' then
      insert into erp.stock_methods (company_id, year, method) values (a.company_id, c.year, a.details->>'from');
    end if;
    for m in select id from erp.materials where company_id = a.company_id loop perform erp.stock_revalue(m.id); end loop;
  end if;
  update erp.prior_period_adjustments set status = 'cancelled' where id = a.id;
  return erp.prior_adjust_json(a.id);
end $$;

-- ---------------------------------------------------------------------
-- 4) Cambio de estimación del inmovilizado: de ahora en adelante
-- ---------------------------------------------------------------------
-- La cuenta, sin guardar nada: valor en libros el día antes, meses que quedan y cuota de antes y de ahora
create or replace function erp.estimate_change_preview(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare a erp.fixed_assets; v_date date := nullif(p->>'date', '')::date; v_life int; v_res numeric; v_nbv numeric; v_gone numeric; v_closed date;
begin
  select * into a from erp.fixed_assets where id = nullif(p->>'asset_id', '')::uuid;
  if a.id is null or not erp.can_read(a.company_id) then raise exception 'Asset not found'; end if;
  if a.status <> 'active' then raise exception 'Asset % is already disposed', a.code; end if;
  if v_date is null then raise exception 'The date is required'; end if;
  select max(ending_date) into v_closed from erp.fiscal_years where company_id = a.company_id and status = 'closed';
  if v_closed is not null and v_date <= v_closed then
    raise exception 'A change of estimate is never retroactive: choose a date after the last closing (%)', v_closed;
  end if;
  if not exists (select 1 from erp.fiscal_years where company_id = a.company_id and v_date between starting_date and ending_date and status = 'open') then
    raise exception 'No fiscal year for date %', v_date;
  end if;
  if v_date <= a.start_date then raise exception 'The date must be later than the start of the depreciation (%)', a.start_date; end if;
  if exists (select 1 from erp.asset_estimate_changes c where c.asset_id = a.id and c.effective_date >= v_date) then
    raise exception 'Asset % already has a change of estimate from that date', a.code;
  end if;
  perform erp.asset_event_check(a, v_date - 1);   -- amortizado justo hasta el día antes, ni más ni menos
  v_life := coalesce(nullif(p->>'new_life_months', '')::int, a.useful_life_months);
  v_res := coalesce(round(nullif(p->>'new_residual', '')::numeric, 2), a.residual_value);
  v_nbv := erp.asset_net_value_at(a.id, v_date - 1);
  v_gone := erp.asset_months_at(a.useful_life_months, a.start_date, v_date - 1);
  if v_life = a.useful_life_months and v_res = a.residual_value then raise exception 'Nothing changes: write a new useful life or a new residual value'; end if;
  if v_gone >= a.useful_life_months then raise exception 'Asset % is fully depreciated', a.code; end if;
  if v_life <= v_gone then raise exception 'The new useful life (% months) must be longer than the time already used (% months)', v_life, round(v_gone, 1); end if;
  if v_res < 0 or v_res >= v_nbv then raise exception 'The new residual value must be between 0 and the net book value (%)', v_nbv; end if;
  return jsonb_build_object('asset_id', a.id, 'code', a.code, 'name', a.name, 'date', v_date, 'net_value', v_nbv,
    'old_life_months', a.useful_life_months, 'new_life_months', v_life, 'old_residual', a.residual_value, 'new_residual', v_res,
    'months_used', v_gone, 'months_left', v_life - v_gone,
    'old_monthly', round((v_nbv - a.residual_value) / (a.useful_life_months - v_gone), 2), 'new_monthly', round((v_nbv - v_res) / (v_life - v_gone), 2),
    'old_yearly', round((v_nbv - a.residual_value) / (a.useful_life_months - v_gone) * least(12, a.useful_life_months - v_gone), 2),
    'new_yearly', round((v_nbv - v_res) / (v_life - v_gone) * least(12, v_life - v_gone), 2));
end $$;

-- p: asset_id, date (primer día con la estimación nueva), new_life_months (en total, desde el principio), new_residual, reason
create or replace function erp.estimate_change(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a erp.fixed_assets; v jsonb; v_id uuid;
begin
  select * into a from erp.fixed_assets where id = nullif(p->>'asset_id', '')::uuid for update;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'Asset not found (or no permission)'; end if;
  if nullif(btrim(coalesce(p->>'reason', '')), '') is null then raise exception 'Explain why the estimate changes'; end if;
  v := erp.estimate_change_preview(p);
  insert into erp.asset_estimate_changes (company_id, asset_id, effective_date, old_life_months, new_life_months, old_residual, new_residual, net_value, old_monthly, new_monthly, reason)
  values (a.company_id, a.id, (v->>'date')::date, a.useful_life_months, (v->>'new_life_months')::int, a.residual_value, (v->>'new_residual')::numeric,
          (v->>'net_value')::numeric, (v->>'old_monthly')::numeric, (v->>'new_monthly')::numeric, btrim(p->>'reason')) returning id into v_id;
  update erp.fixed_assets set useful_life_months = (v->>'new_life_months')::int, residual_value = (v->>'new_residual')::numeric where id = a.id;
  return v || jsonb_build_object('id', v_id);
end $$;

create or replace function erp.undo_estimate_change(p_change uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare c erp.asset_estimate_changes;
begin
  select * into c from erp.asset_estimate_changes where id = p_change for update;
  if c.id is null or not erp.can_write(c.company_id) then raise exception 'Change of estimate not found (or no permission)'; end if;
  if exists (select 1 from erp.asset_estimate_changes x where x.asset_id = c.asset_id and x.effective_date > c.effective_date)
     or exists (select 1 from erp.asset_events e where e.asset_id = c.asset_id and e.event_date >= c.effective_date)
     or exists (select 1 from erp.asset_depreciations d where d.asset_id = c.asset_id and d.period_end >= c.effective_date) then
    raise exception 'The asset already has depreciation or changes after %: cancel them first', c.effective_date;
  end if;
  update erp.fixed_assets set useful_life_months = c.old_life_months, residual_value = c.old_residual where id = c.asset_id;
  delete from erp.asset_estimate_changes where id = c.id;
end $$;

-- ---------------------------------------------------------------------
-- 5) Hechos posteriores al cierre
-- ---------------------------------------------------------------------
-- El último día para registrarlos: la formulación, o los tres meses del art. 253 LSC si aún no se han formulado
create or replace function erp.formulation_limit(p_company uuid, p_year int)
returns date language sql stable security definer set search_path = erp, public as $$
  select coalesce((select f.formulated_on from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
                  (select (y.ending_date + 1 + interval '3 months' - interval '1 day')::date from erp.fiscal_years y where y.company_id = p_company and y.year = p_year));
$$;

create or replace function erp.formulate_accounts(p_company uuid, p_year int, p_date date)
returns date language plpgsql security definer set search_path = erp, public as $$
declare v_fy erp.fiscal_years; v_max date;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'Fiscal year % does not exist', p_year; end if;
  if exists (select 1 from erp.accounts_formulations where company_id = p_company and year = p_year) then
    raise exception 'The annual accounts of % are already formulated', p_year;
  end if;
  v_max := erp.formulation_limit(p_company, p_year);
  if p_date is null or p_date <= v_fy.ending_date or p_date > v_max then
    raise exception 'The annual accounts are formulated between % and % (art. 253 LSC)', v_fy.ending_date + 1, v_max;
  end if;
  if exists (select 1 from erp.subsequent_events e where e.company_id = p_company and e.year = p_year and e.status = 'active' and e.event_date > p_date) then
    raise exception 'There is a subsequent event after %: choose a later date', p_date;
  end if;
  insert into erp.accounts_formulations (company_id, year, formulated_on) values (p_company, p_year, p_date);
  return p_date;
end $$;

-- p: company_id, year, event_date, description, kind (adjusts | disclosure), estimated_effect, notes
--    y si ajusta: partner_id (deteriora todo su saldo al 31-12) o debit_account_no + credit_account_no (con estimated_effect)
create or replace function erp.register_subsequent_event(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_co uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_date date := nullif(p->>'event_date', '')::date;
  v_kind text := p->>'kind'; v_desc text := btrim(coalesce(p->>'description', '')); v_eff numeric := round(nullif(p->>'estimated_effect', '')::numeric, 2);
  v_partner uuid := nullif(p->>'partner_id', '')::uuid; v_fy erp.fiscal_years; v_max date; v_imp uuid[] := '{}'; v_ent uuid[] := '{}';
  o record; r record; d erp.gl_accounts; c erp.gl_accounts; v_entry uuid; v_id uuid;
begin
  if v_co is null or not erp.can_write(v_co) then raise exception 'No permission to write in this company'; end if;
  if v_kind is null or v_kind not in ('adjusts', 'disclosure') then raise exception 'Answer first: did it already exist at year end?'; end if;
  if v_desc = '' then raise exception 'Explain what happened'; end if;
  select * into v_fy from erp.fiscal_years where company_id = v_co and year = v_year;
  if not found then raise exception 'Fiscal year % does not exist', v_year; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_year; end if;
  if exists (select 1 from erp.accounts_formulations where company_id = v_co and year = v_year) then
    raise exception 'The annual accounts of % are already formulated', v_year;
  end if;
  v_max := erp.formulation_limit(v_co, v_year);
  if v_date is null or v_date <= v_fy.ending_date or v_date > v_max then
    raise exception 'A subsequent event of % happens between % and % (until the accounts are formulated)', v_year, v_fy.ending_date + 1, v_max;
  end if;

  if v_kind = 'adjusts' then
    if exists (select 1 from erp.corporate_tax_returns where fiscal_year_id = v_fy.id and status = 'posted') then
      raise exception 'The corporate tax of % is already posted: cancel it first', v_year;
    end if;
    if v_partner is not null then
      if not exists (select 1 from erp.business_partners where id = v_partner and company_id = v_co and partner_type in ('customer', 'debtor')) then
        raise exception 'Choose the customer';
      end if;
      v_eff := 0;
      for o in select i.invoice_id from erp.open_items(v_co, v_fy.ending_date) i
               where i.partner_id = v_partner and i.invoice_type = 'sale' and i.pending > 0
                 and not exists (select 1 from erp.receivable_impairments x where x.invoice_id = i.invoice_id and x.status = 'active')
               order by i.invoice_date, i.invoice_no loop
        select * into r from erp.impair_receivable(jsonb_build_object('invoice_id', o.invoice_id, 'impair_date', v_fy.ending_date));
        v_imp := v_imp || r.impairment_id; v_eff := v_eff + r.amount;
        v_ent := v_ent || (select x.entry_id from erp.receivable_impairments x where x.id = r.impairment_id);
      end loop;
      if v_eff = 0 then raise exception 'That customer owed nothing at %', v_fy.ending_date; end if;
    else
      if v_eff is null or v_eff <= 0 then raise exception 'Write the amount of the adjustment'; end if;
      select * into d from erp.gl_accounts where company_id = v_co and account_no = p->>'debit_account_no' and account_type = 'posting';
      select * into c from erp.gl_accounts where company_id = v_co and account_no = p->>'credit_account_no' and account_type = 'posting';
      if d.id is null or c.id is null or d.id = c.id then raise exception 'Choose the customer, or the two accounts of the adjustment'; end if;
      if d.account_no !~ '^[67]' and c.account_no !~ '^[67]' then raise exception 'An event that adjusts changes the result: one of the accounts is group 6 or 7'; end if;
      if d.account_no ~ '^57' or c.account_no ~ '^57' then raise exception 'What was collected or paid after year end does not change the bank balance at year end'; end if;
      v_entry := erp.adjust_post(v_co, v_fy.ending_date, 'Hecho posterior del ' || to_char(v_date, 'DD/MM/YYYY') || ' · ' || v_desc, null, d.id, c.id, v_eff);
      v_ent := array[v_entry];
    end if;
  elsif v_eff is null or v_eff < 0 then raise exception 'Write the estimated effect (0 if it cannot be estimated)';
  end if;

  insert into erp.subsequent_events (company_id, year, event_date, description, kind, estimated_effect, notes, partner_id, impairment_ids, entry_ids)
  values (v_co, v_year, v_date, v_desc, v_kind, v_eff, nullif(btrim(coalesce(p->>'notes', '')), ''), case when v_kind = 'adjusts' then v_partner end, v_imp, v_ent)
  returning id into v_id;
  if v_entry is not null then perform erp.adjust_finish(v_entry); end if;
  return jsonb_build_object('id', v_id, 'kind', v_kind, 'effect', v_eff, 'entries',
    (select coalesce(jsonb_agg(e.entry_no order by e.entry_no), '[]') from erp.journal_entries e where e.id = any (v_ent)));
end $$;

create or replace function erp.undo_subsequent_event(p_event uuid)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare e erp.subsequent_events; v_fy erp.fiscal_years; v uuid;
begin
  select * into e from erp.subsequent_events where id = p_event for update;
  if e.id is null or not erp.can_write(e.company_id) then raise exception 'Subsequent event not found (or no permission)'; end if;
  if e.status <> 'active' then raise exception 'This subsequent event is already undone'; end if;
  select * into v_fy from erp.fiscal_years where company_id = e.company_id and year = e.year;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', e.year; end if;
  if exists (select 1 from erp.accounts_formulations where company_id = e.company_id and year = e.year) then
    raise exception 'The annual accounts of % are already formulated', e.year;
  end if;
  if e.kind = 'adjusts' and exists (select 1 from erp.corporate_tax_returns where fiscal_year_id = v_fy.id and status = 'posted') then
    raise exception 'The corporate tax of % is already posted: cancel it first', e.year;
  end if;
  if cardinality(e.impairment_ids) > 0 then
    perform set_config('erp.event_engine', 'on', true);
    foreach v in array e.impairment_ids loop perform erp.cancel_impairment(v); end loop;
    perform set_config('erp.event_engine', 'off', true);
  else
    foreach v in array e.entry_ids loop perform erp.adjust_reverse(v, v_fy.ending_date, 'Hecho posterior deshecho'); end loop;
  end if;
  update erp.subsequent_events set status = 'cancelled' where id = e.id;
end $$;

-- Lo que enseña la pantalla: el ejercicio, su límite, los hechos y los clientes con saldo al 31-12
create or replace function erp.subsequent_events_overview(p_company uuid, p_year int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_fy erp.fiscal_years;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'Fiscal year % does not exist', p_year; end if;
  return jsonb_build_object('year', p_year, 'ending_date', v_fy.ending_date, 'status', v_fy.status, 'limit', erp.formulation_limit(p_company, p_year),
    'formulated_on', (select f.formulated_on from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
    'open', v_fy.status = 'open' and not exists (select 1 from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
    'events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'date', e.event_date, 'description', e.description, 'kind', e.kind, 'effect', e.estimated_effect,
        'notes', e.notes, 'status', e.status, 'partner', (select b.name from erp.business_partners b where b.id = e.partner_id),
        'entries', (select coalesce(jsonb_agg(j.entry_no order by j.entry_no), '[]') from erp.journal_entries j where j.id = any (e.entry_ids))) order by e.event_date, e.created_at)
      from erp.subsequent_events e where e.company_id = p_company and e.year = p_year), '[]'),
    'customers', coalesce((select jsonb_agg(jsonb_build_object('partner_id', x.partner_id, 'name', x.name, 'balance', x.balance) order by x.balance desc)
      from (select i.partner_id, max(i.partner_name) as name, sum(i.pending) as balance from erp.open_items(p_company, v_fy.ending_date) i
            where i.invoice_type = 'sale' and i.pending > 0
              and not exists (select 1 from erp.receivable_impairments r where r.invoice_id = i.invoice_id and r.status = 'active')
            group by i.partner_id) x), '[]'));
end $$;

-- ---------------------------------------------------------------------
-- 6) Partes vinculadas
-- ---------------------------------------------------------------------
create or replace function erp.save_related_party(p jsonb)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_co uuid := (p->>'company_id')::uuid; v_partner uuid := nullif(p->>'partner_id', '')::uuid;
begin
  if v_co is null or not erp.can_write(v_co) then raise exception 'No permission to write in this company'; end if;
  if not exists (select 1 from erp.business_partners where id = v_partner and company_id = v_co) then raise exception 'Choose the related party'; end if;
  if coalesce(p->>'relation', '') not in ('shareholder', 'shareholder_company', 'director', 'family', 'group') then raise exception 'Choose the relation with the company'; end if;
  insert into erp.related_parties (company_id, partner_id, relation, notes) values (v_co, v_partner, p->>'relation', nullif(btrim(coalesce(p->>'notes', '')), ''))
  on conflict (company_id, partner_id) do update set relation = excluded.relation, notes = coalesce(excluded.notes, erp.related_parties.notes);
end $$;

-- La factura con parte vinculada: cada línea baja o sube a su valor razonable y la diferencia va en una línea a la 113, con el
-- mismo impuesto (así la cuota sale sobre el precio pactado). related_diff: +1 suma a la factura, −1 resta. Solo lo pone esta
-- función: lo que llegue escrito desde fuera se quita.
create or replace function erp.related_invoice_payload(p jsonb)
returns jsonb language plpgsql stable set search_path = erp, public set jit = off as $$
declare v_lines jsonb := '[]'; v_new jsonb := '[]'; l jsonb; v_price numeric; v_fair numeric; v_left numeric; v_amt numeric; v_f numeric; n int; i int := 0; v_113 text; t record;
begin
  p := p - 'related_price';
  if jsonb_typeof(p->'lines') is distinct from 'array' then return p; end if;
  if exists (select 1 from jsonb_array_elements(p->'lines') x where x ? 'related_diff') then
    p := p || jsonb_build_object('lines', (select jsonb_agg(x - 'related_diff' order by o) from jsonb_array_elements(p->'lines') with ordinality y(x, o)));
  end if;
  if not coalesce((p->>'related_party')::boolean, false) then return p; end if;
  if coalesce(upper(nullif(btrim(p->>'currency_code'), '')), 'EUR') <> 'EUR' then raise exception 'A related-party invoice goes in euros in this lab'; end if;
  if coalesce((p->>'is_advance')::boolean, false) or exists (select 1 from jsonb_array_elements(p->'lines') x
       where nullif(x->>'advance_invoice_id', '') is not null or coalesce((x->>'outlay')::boolean, false) or coalesce((x->>'discount')::boolean, false)
          or btrim(x->>'account_no') ~ '^(606|608|609|706|708|709)') then
    raise exception 'A related-party invoice has no advances, outlays or discounts in this lab';
  end if;
  v_fair := round(nullif(btrim(p->>'fair_value'), '')::numeric, 2);
  if v_fair is null then raise exception 'Write the fair value: what an independent party would charge'; end if;
  if v_fair <= 0 then raise exception 'The fair value cannot be negative or zero'; end if;
  select sum(round(nullif(x->>'amount', '')::numeric, 2)), count(*) into v_price, n from jsonb_array_elements(p->'lines') x;
  if coalesce(v_price, 0) <= 0 then return p; end if;   -- las líneas ya dan su propio error
  p := p || jsonb_build_object('related_price', v_price, 'fair_value', v_fair);
  if v_price = v_fair then return p; end if;

  v_left := v_fair;
  for l in select x from jsonb_array_elements(p->'lines') with ordinality y(x, o) order by o loop
    i := i + 1;
    v_amt := round((l->>'amount')::numeric, 2);
    v_f := case when i = n then v_left else round(v_amt * v_fair / v_price, 2) end;
    if v_f <= 0 then raise exception 'The fair value is too small for the lines of this invoice'; end if;
    v_left := v_left - v_f;
    v_lines := v_lines || (l || jsonb_build_object('amount', v_f));
    v_new := v_new || jsonb_build_object('tax_code', l->>'tax_code', 'd', v_amt - v_f);
  end loop;
  select rpad('113', c.posting_account_digits - 1, '0') || '1' into v_113 from erp.companies c where c.id = (p->>'company_id')::uuid;
  for t in select x->>'tax_code' as code, sum((x->>'d')::numeric) as d from jsonb_array_elements(v_new) x group by 1 having sum((x->>'d')::numeric) <> 0 order by 1 loop
    v_lines := v_lines || jsonb_build_object('account_no', v_113, 'amount', abs(t.d), 'tax_code', t.code, 'related_diff', sign(t.d)::int,
      'description', case when (t.d > 0) = (p->>'invoice_type' = 'purchase') then 'Reparto al socio (precio distinto del valor razonable)'
                          else 'Aportación del socio (precio distinto del valor razonable)' end);
  end loop;
  return p || jsonb_build_object('lines', v_lines);
end $$;

-- La cuenta de reservas de las operaciones vinculadas, creada si es la primera
create or replace function erp.related_account(p_company uuid)
returns uuid language plpgsql security definer set search_path = erp, public as $$
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register invoices in this company'; end if;
  return erp.adjust_account(p_company, '113', 'Reservas voluntarias');
end $$;

-- La ficha de la operación vinculada (la llama post_invoice, con su motor encendido)
create or replace function erp.related_register(p_invoice uuid, p jsonb)
returns void language plpgsql security definer set search_path = erp, public as $$
declare i erp.invoices; s int; v_price numeric; v_fair numeric; v_d numeric;
begin
  select * into i from erp.invoices where id = p_invoice;
  if i.id is null or not erp.can_write(i.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  s := case when i.document_kind = 'credit_memo' then -1 else 1 end;
  v_price := s * (p->>'related_price')::numeric; v_fair := s * (p->>'fair_value')::numeric; v_d := v_price - v_fair;
  insert into erp.related_party_operations (invoice_id, company_id, partner_id, price, fair_value, difference, effect)
  values (i.id, i.company_id, i.partner_id, v_price, v_fair, v_d,
          case when v_d = 0 then 'none' when (s * v_d > 0) = (i.invoice_type = 'purchase') then 'distribution' else 'contribution' end);
  insert into erp.related_parties (company_id, partner_id, relation)
  values (i.company_id, i.partner_id, coalesce(nullif(p->>'relation', ''), 'shareholder_company'))
  on conflict (company_id, partner_id) do nothing;
end $$;

-- Las operaciones vinculadas del año, por parte: el aviso del umbral de documentación (250.000 € por persona y año, de memoria)
create or replace function erp.related_party_summary(p_company uuid, p_year int)
returns jsonb language sql stable security definer set search_path = erp, public set jit = off as $$
  select case when erp.can_read(p_company) then coalesce(jsonb_agg(jsonb_build_object('partner_id', x.partner_id, 'name', x.name, 'relation', x.relation, 'price', x.price,
           'fair_value', x.fair, 'difference', x.dif, 'over_threshold', x.volume > 250000, 'threshold', 250000, 'operations', x.ops) order by x.name), '[]') end
  from (select o.partner_id, b.name, max(r.relation) as relation, sum(o.price) as price, sum(o.fair_value) as fair, sum(o.difference) as dif, abs(sum(o.fair_value)) as volume,
               jsonb_agg(jsonb_build_object('invoice_id', i.id, 'invoice_no', i.invoice_no, 'external_no', i.external_document_no, 'type', i.invoice_type, 'date', i.invoice_date,
                 'description', i.description, 'price', o.price, 'fair_value', o.fair_value, 'difference', o.difference, 'effect', o.effect) order by i.invoice_date, i.invoice_no) as ops
        from erp.related_party_operations o join erp.invoices i on i.id = o.invoice_id join erp.fiscal_years y on y.id = i.fiscal_year_id
        join erp.business_partners b on b.id = o.partner_id left join erp.related_parties r on r.company_id = o.company_id and r.partner_id = o.partner_id
        where o.company_id = p_company and y.year = p_year group by o.partner_id, b.name) x;
$$;

-- Los ajustes y cambios de estimación de la empresa, para «Cierre y ajustes»
create or replace function erp.restatements_overview(p_company uuid)
returns jsonb language sql stable security definer set search_path = erp, public set jit = off as $$
  select case when erp.can_read(p_company) then jsonb_build_object(
    'adjustments', coalesce((select jsonb_agg(erp.prior_adjust_json(a.id) order by a.code desc) from erp.prior_period_adjustments a where a.company_id = p_company), '[]'),
    'estimates', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'asset', f.code, 'name', f.name, 'date', c.effective_date, 'old_life_months', c.old_life_months,
        'new_life_months', c.new_life_months, 'old_residual', c.old_residual, 'new_residual', c.new_residual, 'net_value', c.net_value, 'old_monthly', c.old_monthly,
        'new_monthly', c.new_monthly, 'reason', c.reason) order by c.effective_date desc, f.code)
      from erp.asset_estimate_changes c join erp.fixed_assets f on f.id = c.asset_id where c.company_id = p_company), '[]'),
    'years', coalesce((select jsonb_agg(jsonb_build_object('year', y.year, 'status', y.status) order by y.year) from erp.fiscal_years y where y.company_id = p_company), '[]'),
    'stock_method', (select erp.stock_method(p_company, max(y.year)) from erp.fiscal_years y where y.company_id = p_company and y.status = 'open'
                     having exists (select 1 from erp.stock_settings s where s.company_id = p_company))) end;
$$;


-- ---------------------------------------------------------------------
-- 7) Funciones que ya existían (la definición vigente con lo nuevo, marcado con 0137)
-- ---------------------------------------------------------------------
-- El cuadro de amortización: hasta el día del cambio, con la vida y el residual de antes; desde ese día, con los nuevos
create or replace function erp.asset_depr_at(p_asset uuid, p_date date)
returns numeric language plpgsql stable set jit = off as $$
declare
  a      erp.fixed_assets;
  e      record;
  v_t    date;        -- inicio del tramo
  v_d    numeric;     -- amortizado al inicio del tramo
  v_rem  numeric;     -- lo que queda por amortizar al inicio del tramo
  v_at   numeric;
  v_life int; v_res numeric;   -- 0137: la vida y el residual vigentes en cada tramo
begin
  select * into a from erp.fixed_assets where id = p_asset;
  if not found or p_date < a.start_date then return 0; end if;
  select c.old_life_months, c.old_residual into v_life, v_res from erp.asset_estimate_changes c where c.asset_id = a.id order by c.effective_date limit 1;
  v_life := coalesce(v_life, a.useful_life_months); v_res := coalesce(v_res, a.residual_value);
  if not exists (select 1 from erp.asset_events x where x.asset_id = a.id and x.event_date <= p_date)
     and not exists (select 1 from erp.asset_estimate_changes c where c.asset_id = a.id and c.effective_date <= p_date) then
    return erp.asset_accumulated_at(erp.asset_cost_at(a.id, p_date), v_res, v_life, a.start_date, p_date);
  end if;
  v_t := a.start_date - 1; v_d := 0;      -- el día antes de empezar: 0 meses transcurridos
  v_rem := erp.asset_cost_at(a.id, a.start_date - 1) - v_res;
  for e in
    select x.event_date as d, x.created_at as at, 0 as ord, case x.kind when 'impairment' then -x.amount else x.amount end as delta, null::int as life
    from erp.asset_events x where x.asset_id = a.id and x.event_date <= p_date
    union all
    select c.effective_date - 1, c.created_at, 1, c.old_residual - c.new_residual, c.new_life_months
    from erp.asset_estimate_changes c where c.asset_id = a.id and c.effective_date <= p_date
    order by 1, 3, 2
  loop
    v_at := erp.asset_tranche_at(v_life, a.start_date, v_t, v_d, v_rem, e.d);
    v_rem := v_rem - (v_at - v_d) + e.delta;
    v_d := v_at; v_t := e.d; v_life := coalesce(e.life, v_life);
  end loop;
  return erp.asset_tranche_at(v_life, a.start_date, v_t, v_d, v_rem, p_date);
end $$;

CREATE OR REPLACE FUNCTION erp.stock_valuate(p_material uuid, p_method text DEFAULT NULL::text)
 RETURNS TABLE(move_id uuid, move_date date, kind text, method text, qty numeric, unit_cost numeric, amount numeric, balance_qty numeric, balance_value numeric, avg_cost numeric, lots jsonb, state jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
#variable_conflict use_variable
declare
  r record; chg record; v_co uuid; v_method text; v_new text; v_year int;
  bq numeric := 0; bv numeric := 0; av numeric;
  l_id uuid[] := '{}'; l_date date[] := '{}'; l_cost numeric[] := '{}'; l_left numeric[] := '{}'; l_in numeric[] := '{}';
  taken jsonb := '{}'; tk jsonb; e jsonb; out_lots jsonb;
  q numeric; t numeric; a numeric; uc numeric; d numeric; i int; n int; rem numeric;
begin
  select m.company_id into v_co from erp.materials m where m.id = p_material;
  if v_co is null then return; end if;
  -- 0137: los movimientos y, si hubo un cambio de criterio, su fila del 1 de enero (con el método nuevo en r.new_method)
  for r in select sm.id, sm.move_date, sm.kind, sm.seq, sm.qty_input, sm.amount_input, sm.return_of, null::text as new_method
           from erp.stock_moves sm where sm.material_id = p_material
           union all
           select null, make_date(c.year, 1, 1), 'method_change', 0, null, null, null, c.method
           from erp.stock_method_changes c where c.company_id = v_co and p_method is null
           order by 2, 8 nulls last, 4 loop
    continue when r.kind = 'method_change' and v_year is null;   -- aún no había nada en el almacén
    -- El método del año (al cambiar de año con otro método, el saldo pasa entero de uno a otro)
    if v_year is distinct from extract(year from r.move_date)::int then
      v_year := extract(year from r.move_date)::int;
      v_new := coalesce(p_method, erp.stock_method(v_co, v_year));
      if v_method is not null and v_new <> v_method and bq > 0 and r.kind <> 'method_change' then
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
    if r.kind = 'method_change' then
      -- 0137 · cambio de criterio: el saldo pasa a ser el que habría con el método nuevo desde el principio
      select x.balance_value as bv, x.avg_cost as av, x.state as st into chg
      from erp.stock_valuate(p_material, r.new_method) with ordinality x where x.move_date < r.move_date order by x.ordinality desc limit 1;
      q := 0; a := chg.bv - bv; bv := chg.bv; taken := '{}';
      l_id := '{}'; l_date := '{}'; l_cost := '{}'; l_left := '{}'; l_in := '{}';
      if v_method = 'fifo' then
        select coalesce(array_agg(nullif(s->>'move_id', '')::uuid order by (s->>'lot')::int), '{}'), coalesce(array_agg((s->>'date')::date order by (s->>'lot')::int), '{}'),
               coalesce(array_agg((s->>'cost')::numeric order by (s->>'lot')::int), '{}'), coalesce(array_agg((s->>'qty')::numeric order by (s->>'lot')::int), '{}'),
               coalesce(array_agg((s->>'qty_in')::numeric order by (s->>'lot')::int), '{}')
          into l_id, l_date, l_cost, l_left, l_in
        from jsonb_array_elements(chg.st) s;
      else av := chg.av; end if;

    elsif r.kind = 'purchase' then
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
end $function$
;

CREATE OR REPLACE FUNCTION erp.stock_rows(p_material uuid, p_method text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('n', v.n, 'id', v.move_id, 'date', v.move_date, 'kind', v.kind, 'method', v.method,
           'qty_input', m.qty_input, 'qty', v.qty, 'unit_cost', v.unit_cost, 'amount', v.amount,
           'balance_qty', v.balance_qty, 'balance_value', v.balance_value, 'avg_cost', v.avg_cost,
           'lots', v.lots, 'state', v.state, 'center', c.code, 'center_name', c.name, 'center_name_en', c.name_en,
           'return_of', m.return_of, 'return_of_date', ri.move_date, 'order_id', m.order_id, 'order', (select w.code from erp.work_orders w where w.id = m.order_id), 'note', m.note,
           'invoice_id', m.invoice_id, 'invoice_no', i.invoice_no, 'invoice_ext', i.external_document_no,
           'returnable', case when m.kind = 'issue' then m.qty_input - coalesce((select sum(x.qty_input) from erp.stock_moves x where x.return_of = m.id), 0) end)
           order by v.n), '[]')
  from (select row_number() over () as n, s.* from erp.stock_valuate(p_material, p_method) s) v
  left join erp.stock_moves m on m.id = v.move_id   -- 0137: la fila del cambio de criterio no es un movimiento
  left join erp.cost_centers c on c.id = m.center_id
  left join erp.stock_moves ri on ri.id = m.return_of
  left join erp.invoices i on i.id = m.invoice_id;
$function$
;

CREATE OR REPLACE FUNCTION erp.stock_revalue(p_material uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_last record; v_co uuid;
begin
  select company_id into v_co from erp.materials where id = p_material;
  with v as (select * from erp.stock_valuate(p_material))
  update erp.stock_moves m set qty = v.qty, unit_cost = v.unit_cost, amount = v.amount, balance_qty = v.balance_qty,
    balance_value = v.balance_value, avg_cost = v.avg_cost, lots = v.lots
  from v where v.move_id = m.id;
  delete from erp.stock_lots where material_id = p_material;
  select v.* into v_last from erp.stock_valuate(p_material) with ordinality v order by v.ordinality desc limit 1;   -- 0137
  if found and v_last.method = 'fifo' then
    insert into erp.stock_lots (company_id, material_id, move_id, lot_date, unit_cost, qty_in, qty_left)
    select v_co, p_material, nullif(l->>'move_id', '')::uuid, (l->>'date')::date, (l->>'cost')::numeric,
           (l->>'qty_in')::numeric, (l->>'qty')::numeric
    from jsonb_array_elements(v_last.state) l;
  end if;
end $function$
;

CREATE OR REPLACE FUNCTION erp.stock_period_totals(p_rows jsonb, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  with r as (select x, (x->>'date')::date as d, x->>'kind' as k, (x->>'amount')::numeric as a, (x->>'qty')::numeric as q
             from jsonb_array_elements(coalesce(p_rows, '[]')) x),
  op as (select x from r where d < p_from or (d = p_from and k = 'method_change')   -- 0137: el cambio de criterio, en el saldo inicial
         order by d desc, (x->>'n')::int desc limit 1),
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
$function$
;

CREATE OR REPLACE FUNCTION erp.stock_overview(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
                   left join lateral (select v.balance_qty, v.balance_value, v.avg_cost, v.move_date from erp.stock_valuate(ma.id) with ordinality v
                                      order by v.ordinality desc limit 1) l on true   -- 0137: también tras un cambio de criterio
                   where ma.company_id = p_company), '[]'),
    'centers', coalesce((select jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code)
                         from erp.cost_centers c where c.company_id = p_company and c.kind = 'production'), '[]'),
    'months', coalesce((select jsonb_agg(jsonb_build_object('year', s.year, 'month', s.month, 'status', s.status) order by s.year, s.month)
                        from erp.stock_months s where s.company_id = p_company), '[]'),
    'last_move', (select max(m.move_date) from erp.stock_moves m where m.company_id = p_company),
    -- 0121: los pedidos abiertos (un vale puede ir a uno de ellos)
    'orders', coalesce((select jsonb_agg(jsonb_build_object('code', w.code, 'description', w.description, 'description_en', w.description_en,
                         'center', (select c.code from erp.cost_centers c where c.id = w.center_id)) order by w.code)
                       from erp.work_orders w where w.company_id = p_company and w.status = 'open'), '[]')) end;
$function$
;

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
  -- 0130 · moneda extranjera
  v_cur       text;
  v_rate      numeric;
  v_base_fc   numeric;
  v_ret       numeric;   -- 0134: retención de garantía
  v_outlay    numeric;   -- 0135: suplidos
begin
  -- 0130 · v0.91.0: en divisa, cada línea se pasa a euros al tipo del día (importe en divisa / tipo, al céntimo) y desde
  -- ahí todo sigue igual: el IGIC o el IVA se calcula sobre la base en euros. En euros no cambia nada (tipo 1).
  -- 0137 · v0.98.0: con parte vinculada, las líneas van a valor razonable y la diferencia a reservas (113)
  p := erp.related_invoice_payload(p);
  if p ? 'related_price' then perform erp.related_account(v_company); end if;
  p := erp.fx_invoice_payload(p);
  v_cur := p->>'currency_code'; v_rate := (p->>'fx_rate')::numeric;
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
      if not p ? 'related_price' and exists (select 1 from erp.related_party_operations o where o.invoice_id = v_corr) then   -- 0137
        raise exception 'Invoice % is with a related party: tick the box and write the fair value here too', c.invoice_no;
      end if;
      if c.currency_code <> v_cur then   -- 0130
        raise exception 'The credit memo must be in the currency of the invoice it corrects (%)', c.currency_code;
      end if;
    end if;
  end if;

  select * into v_fy from erp.fiscal_years
  where company_id = v_company and v_posting between starting_date and ending_date;
  if v_fy.id is null then
    raise exception 'No fiscal year for date %', v_posting;
  end if;

  -- 0134 · v0.95.0: el contrato y la retención de garantía, con su subcuenta creada si es la primera vez
  p := erp.contract_invoice_payload(p);
  if nullif(p->>'retention_pct', '') is not null then
    perform erp.retention_account(v_partner.id, (p->>'retention_long')::boolean);
  end if;

  -- Cálculo (valida líneas, cuentas, tipos y regla del lado)
  select jsonb_agg(to_jsonb(e)) into v_lines from erp.invoice_entry_lines(p) e;
  select e.tax_base, case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end
    into v_wh_base, v_wh_amt
  from jsonb_to_recordset(v_lines) as e(tax_base numeric, debit numeric, credit numeric, line_role text)
  where e.line_role = 'withholding';

  select case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end into v_ret   -- 0134
  from jsonb_to_recordset(v_lines) as e(debit numeric, credit numeric, line_role text) where e.line_role = 'retention';

  select e.credit into v_outlay from jsonb_to_recordset(v_lines) as e(credit numeric, line_role text) where e.line_role = 'outlay';   -- 0135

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
  -- 0130 · el total en divisa: la base tal como se escribió (con su signo) + el impuesto pasado a divisa al mismo tipo
  if v_cur <> 'EUR' then
    select sum(e.sign * nullif(p->'lines'->(e.src_line - 1)->>'amount_fc', '')::numeric) into v_base_fc
    from jsonb_to_recordset(v_lines) as e(src_line int, sign int, line_role text) where e.line_role = 'base';
    v_base_fc := round(v_base_fc + (v_tax + v_surcharge) * v_rate, 2);
  end if;

  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, external_document_no,
                            partner_id, invoice_date, posting_date, description, corrected_invoice_id, corrected_reference,
                            total_base, total_tax, total_amount, entry_id,
                            withholding_code, withholding_base, withholding_amount, total_surcharge, is_advance,
                            currency_code, fx_rate, book_fx_rate, total_amount_fc,
                            contract_id, retention_pct, retention_amount, retention_due_date, outlay_amount)   -- 0134 y 0135
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p),   -- 0103: factura de anticipo
          v_cur, v_rate, v_rate, v_base_fc,   -- 0130: divisa, tipo inicial, tipo en libros y total en divisa
          nullif(p->>'contract_id', '')::uuid, case when v_ret is not null then (p->>'retention_pct')::numeric end, coalesce(v_ret, 0),   -- 0134
          case when v_ret is not null then (p->>'retention_due_date')::date end, coalesce(v_outlay, 0))
  returning id into v_inv;

  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign,
                                 advance_invoice_id, material_id, quantity, product_id)
  select v_inv, v_company, e.src_line, e.gl_account_id, e.description, e.amount, e.tax_code, e.sign,
         case when erp.invoice_is_advance(p) then null   -- 0105 · SEG-34: la factura de anticipo no descuenta nada
              else nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid end,   -- 0103: la línea que descuenta un anticipo
         (select m.id from erp.materials m where m.company_id = v_company
           and m.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'material'))),   -- 0120: material del almacén
         nullif(p->'lines'->(e.src_line - 1)->>'quantity', '')::numeric,
         (select cp.id from erp.cost_products cp where cp.company_id = v_company
           and cp.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'product')))   -- 0125: producto vendido (cajas)
  from jsonb_to_recordset(v_lines) as e(src_line int, gl_account_id uuid, description text, amount numeric,
                                        tax_code text, sign int, line_role text)
  where e.line_role = 'base';

  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, surcharge_amount, deductible,
                                     deductible_amount)
  select v_inv, v_company, x.tax_code, x.tax_base, x.tax_amount, x.surcharge_amount, x.deductible,
         case when v_type = 'purchase' then x.deductible_amount else 0 end
  from jsonb_to_recordset(v_taxes) as x(tax_code text, tax_base numeric, tax_amount numeric, surcharge_amount numeric,
                                        deductible boolean, deductible_amount numeric);
  if v_ret is not null then perform erp.retention_register(v_inv); end if;   -- 0134
  if v_outlay > 0 then perform erp.outlay_register(v_inv); end if;   -- 0135
  if p ? 'related_price' then perform erp.related_register(v_inv, p); end if;   -- 0137
  -- 0120 · la factura de compra con material crea su entrada en el kárdex
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'material'), '') is not null) then
    perform erp.stock_invoice_lines(v_inv, p);
  end if;
  -- 0125 · la factura emitida con producto guarda las cajas vendidas (el pronóstico las lee)
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'product'), '') is not null) then
    perform erp.invoice_product_check(v_inv, p);
  end if;
  perform set_config('erp.invoice_engine', 'off', true);

  return query select v_inv, v_no, v_entry_no;
exception
  when unique_violation then
    raise exception 'Invoice % of % is already registered', v_ext, v_partner.name;
end $function$
;

CREATE OR REPLACE FUNCTION erp.preview_invoice(p jsonb)
 RETURNS TABLE(line_no integer, account_no text, account_name text, debit numeric, credit numeric, tax_code text, tax_base numeric, line_role text)
 LANGUAGE sql
AS $function$
  select e.line_no, e.account_no, e.account_name, e.debit, e.credit,
         case when e.line_role = 'base' then null else e.tax_code end, e.tax_base, e.line_role
  from erp.invoice_entry_lines(erp.fx_invoice_payload(erp.related_invoice_payload(p))) e
  order by e.line_no nulls last;
$function$
;

CREATE OR REPLACE FUNCTION erp.invoice_entry_lines(p jsonb)
 RETURNS TABLE(line_no integer, gl_account_id uuid, account_no text, account_name text, debit numeric, credit numeric, tax_code text, tax_base numeric, line_role text, src_line integer, amount numeric, sign integer, description text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_company   uuid := (p->>'company_id')::uuid;
  v_type      text := p->>'invoice_type';
  v_kind      text := coalesce(p->>'document_kind', 'invoice');
  v_partner   erp.business_partners;
  v_pacc      erp.gl_accounts;
  v_work      jsonb := '[]'::jsonb;   -- líneas ya validadas (sin tablas temporales)
  v_total     numeric := 0;
  v_n         int := 0;
  v_signed    numeric;
  v_sign      int;
  r           record;
  t           record;
  a           erp.gl_accounts;
  s           erp.tax_setup;
  tc          erp.tax_codes;
  v_comp      erp.companies;
  v_wh_code   text := nullif(btrim(p->>'withholding_code'), '');
  v_wh        erp.withholding_codes;
  v_whs       erp.withholding_setup;
  v_base_total numeric := 0;
  v_wh_amt    numeric := 0;
  v_nd        boolean;              -- compras de un comerciante en recargo de equivalencia: nada es deducible
  v_re        numeric;
  v_side_acc  uuid;
  v_posting   date := coalesce(nullif(p->>'posting_date', ''), p->>'invoice_date')::date;
  v_pr        numeric;              -- prorrata provisional del año (null = deducción total)
  v_ded       numeric;
  v_con_acc   uuid;                 -- 0134: la 4309 del contrato que se certifica
  v_ret_amt   numeric := 0;         -- 0134: retención de garantía
  v_outlay    numeric := 0;         -- 0135: suplidos
  v_job_acc   text := coalesce(current_setting('erp.job_engine', true), '');   -- 0135: la 4309 del trabajo que factura erp.bill_hours
begin
  -- 0134 · v0.95.0: el contrato y la retención de garantía (también los que hereda una rectificativa)
  p := erp.contract_invoice_payload(p);
  if v_type = 'sale' and nullif(p->>'contract_id', '') is not null then
    select k.asset_account_id into v_con_acc from erp.contracts k where k.id = (p->>'contract_id')::uuid;
  end if;
  if v_type is null or v_type not in ('purchase', 'sale') then
    raise exception 'Invalid invoice type: %', v_type;
  end if;
  if v_kind not in ('invoice', 'credit_memo') then
    raise exception 'Invalid document kind: %', v_kind;
  end if;

  -- Tercero: proveedor/acreedor en compras, cliente/deudor en ventas
  select * into v_partner from erp.business_partners bp
  where bp.id = nullif(p->>'partner_id', '')::uuid and bp.company_id = v_company;
  if not found then
    raise exception 'Choose the partner of the invoice';
  end if;
  if v_type = 'purchase' and v_partner.partner_type not in ('vendor', 'creditor') then
    raise exception 'A received invoice needs a vendor (400) or creditor (410), not a %', v_partner.partner_type;
  end if;
  if v_type = 'sale' and v_partner.partner_type not in ('customer', 'debtor') then
    raise exception 'An issued invoice needs a customer (430) or debtor (440), not a %', v_partner.partner_type;
  end if;
  if v_partner.blocked then
    raise exception 'Partner % is blocked', v_partner.name;
  end if;
  select * into v_pacc from erp.gl_accounts g where g.id = v_partner.gl_account_id;
  if v_pacc.id is null then
    raise exception 'Partner % has no posting account', v_partner.name;
  end if;

  select * into v_comp from erp.companies c where c.id = v_company;
  v_nd := v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'purchase';

  -- Retención IRPF (opcional): debe existir y estar configurada en la empresa
  if v_wh_code is not null then
    select * into v_wh from erp.withholding_codes w where w.code = v_wh_code;
    if not found then
      raise exception 'Unknown withholding code %', v_wh_code;
    end if;
    select * into v_whs from erp.withholding_setup ws where ws.company_id = v_company and ws.withholding_code = v_wh_code;
    if not found or v_whs.blocked then
      raise exception 'Withholding % is not set up for this company (Taxes tab)', v_wh_code;
    end if;
  end if;

  if jsonb_array_length(coalesce(p->'lines', '[]'::jsonb)) = 0 then
    raise exception 'The invoice has no lines';
  end if;

  -- 0) Validar y resolver cada línea
  for r in
    select x.ord::int as n, btrim(x.l->>'account_no') as acc_no, x.l->>'amount' as amount_txt,
           x.l->>'tax_code' as code, nullif(btrim(x.l->>'description'), '') as descr,
           nullif(x.l->>'advance_invoice_id', '')::uuid as adv,   -- 0103: la línea que descuenta un anticipo
           coalesce((x.l->>'outlay')::boolean, false) as outlay, coalesce((x.l->>'discount')::boolean, false) as discount,   -- 0135
           coalesce((x.l->>'related_diff')::int, 0) as rel   -- 0137: la diferencia con el valor razonable
    from jsonb_array_elements(p->'lines') with ordinality as x(l, ord)
  loop
    -- 0135 · suplido: ni cuenta, ni impuesto, ni base. Solo cuánto se le pide al cliente de lo que se pagó por él
    if r.outlay then
      if v_type <> 'sale' or v_kind <> 'invoice' or erp.invoice_is_advance(p) then raise exception 'Line %: outlays go only in an ordinary issued invoice', r.n; end if;
      if upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR')) <> 'EUR' then raise exception 'Line %: an outlay needs an invoice in euros in this lab', r.n; end if;
      if coalesce(nullif(r.amount_txt, '')::numeric, 0) <= 0 then raise exception 'Line %: the amount must be greater than zero', r.n; end if;
      v_outlay := v_outlay + round(r.amount_txt::numeric, 2);
      continue;
    end if;
    select * into a from erp.gl_accounts g where g.company_id = v_company and g.account_no = r.acc_no;
    if not found and r.rel <> 0 then   -- 0137: en la vista previa la 113 puede no existir aún (se crea al registrar)
      a.id := null; a.account_no := r.acc_no; a.name := 'Reservas voluntarias'; a.account_type := 'posting'; a.template_account := '113';
    elsif not found then
      raise exception 'Line %: account % does not exist', r.n, coalesce(r.acc_no, '');
    end if;
    if a.account_type <> 'posting' then
      raise exception 'Line %: account % is a heading account', r.n, a.account_no;
    end if;
    -- Regla contable: compras a grupos 2 (inmovilizado) o 6 (gastos); ventas al grupo 7 (ingresos)
    -- v0.42.0: también la 113 (gastos de constitución o de ampliación de capital, que van contra reservas: NRV 9.ª)
    -- v0.43.0: la cuota de un leasing (desde Financiación): 174 / 524 (principal) y 527 / 528 (intereses devengados)
    -- v0.62.0 · ANTICIPOS (H-007): la factura de anticipo va a la 438 (de clientes) o a la 407 (a proveedores), con su
    --   impuesto (el cobro anticipado devenga el IVA: art. 75.Dos LIVA); la factura final lo descuenta con una línea
    --   a esa misma cuenta, en negativo, que señala la factura de anticipo
    if erp.invoice_is_advance(p) then
      -- 0105 · AF-51: el anticipo de una compra de inmovilizado va a la 239 (material) o la 209 (intangible)
      if not erp.advance_account_ok(v_type, a.account_no) then
        raise exception 'Line %: an advance invoice goes to account % (advances)', r.n, case v_type when 'sale' then '438' else '407/239/209' end;
      end if;
      -- 0105 · SEG-34: una factura de anticipo no descuenta otro anticipo
      if r.adv is not null then
        raise exception 'Line %: an advance invoice cannot deduct another advance', r.n;
      end if;
    elsif r.adv is not null then
      perform erp.check_advance_line(v_company, v_type, v_partner.id, r.adv, a.account_no, r.code,
                                     coalesce(nullif(r.amount_txt, '')::numeric, 0), r.n);
    end if;
    if v_type = 'purchase' and a.account_no ~ '^(174|524|527|528)' and coalesce(current_setting('erp.loan_engine', true), '') <> 'on' then
      raise exception 'Line %: account % belongs to a finance lease: register the instalment invoice from Financing', r.n, a.account_no;
    end if;
    if v_type = 'purchase' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) not in ('2', '6') and a.account_no not like '113%'
       and not (a.account_no ~ '^(174|524|527|528)' and coalesce(current_setting('erp.loan_engine', true), '') = 'on') then
      raise exception 'Line %: account % is not valid in a received invoice (use group 6 or 2, or 113 for incorporation or capital increase costs)', r.n, a.account_no;
    end if;
    -- 0134: la certificación de un contrato no es ingreso (lo pone el avance): reduce lo pendiente de certificar (4309)
    if v_con_acc is not null and r.adv is null and not erp.invoice_is_advance(p) and a.id <> v_con_acc then
      raise exception 'Line %: a certification goes to the account of its contract (%), not to %', r.n,
        (select g.account_no from erp.gl_accounts g where g.id = v_con_acc), a.account_no;
    end if;
    -- v0.35.0: la venta de un inmovilizado se factura a su cuenta (20x / 21x / 22x); la baja la hace el módulo
    if v_type = 'sale' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) <> '7' and left(a.account_no, 2) not in ('20', '21', '22')
       and r.rel = 0                         -- 0137
       and a.id is distinct from v_con_acc   -- 0134
       and a.id::text <> v_job_acc           -- 0135: el trabajo en curso, solo desde erp.bill_hours
       -- 0133 · AF-138: el depósito de la apertura (su IGIC se declaró al cobrarlo), solo desde la salida de una estancia
       and not (a.account_no like '438%' and coalesce(current_setting('erp.stay_engine', true), '') = 'on') then
      raise exception 'Line %: account % is not valid in an issued invoice (use group 7, or the asset account to sell a fixed asset)', r.n, a.account_no;
    end if;
    if coalesce(nullif(r.amount_txt, '')::numeric, 0) <= 0 then
      raise exception 'Line %: the amount must be greater than zero', r.n;
    end if;

    select * into tc from erp.tax_codes c where c.code = r.code;
    if not found then
      raise exception 'Line %: choose a tax code', r.n;
    end if;
    select * into s from erp.tax_setup ts where ts.company_id = v_company and ts.tax_code = r.code;
    if not found or s.blocked then
      raise exception 'Line %: tax code % is not set up for this company (Taxes tab)', r.n, r.code;
    end if;

    -- Operaciones sin cuota: cada causa tiene sus condiciones (lo que comprobaría un inspector)
    if tc.rate_category in ('export', 'intra_eu') and v_type <> 'sale' then
      raise exception 'Line %: % (export / intra-EU supply) is only for issued invoices', r.n, r.code;
    end if;
    if tc.rate_category = 'intra_eu' and v_partner.tax_territory <> 'eu' then
      raise exception 'Line %: an intra-EU supply (%) needs a customer from another EU country', r.n, r.code;
    end if;
    if tc.rate_category = 'export' and v_comp.tax_territory = 'mainland' and v_partner.tax_territory = 'eu' then
      raise exception 'Line %: a sale of goods to another EU country is an intra-EU supply, not an export', r.n;
    end if;
    if tc.rate_category in ('export', 'not_subject') and v_partner.tax_territory = v_comp.tax_territory then
      raise exception 'Line %: % is only for partners outside the company tax territory (%)', r.n, r.code, v_comp.tax_territory;
    end if;

    -- Inversión del sujeto pasivo y adquisición intracomunitaria: solo en compras
    if tc.rate_category in ('reverse_charge', 'intra_eu_acquisition') and v_type <> 'purchase' then
      raise exception 'Line %: % (reverse charge) is only for received invoices', r.n, r.code;
    end if;
    -- 0134: la venta con inversión del sujeto pasivo, solo en facturas emitidas y a un empresario (con su NIF)
    if tc.rate_category = 'reverse_charge_sale' and v_type <> 'sale' then
      raise exception 'Line %: % (sale under the reverse charge) is only for issued invoices', r.n, r.code;
    end if;
    if tc.rate_category = 'reverse_charge_sale' and nullif(btrim(v_partner.vat_registration_no), '') is null then
      raise exception 'Line %: a sale under the reverse charge needs a business customer with its tax ID', r.n;
    end if;
    if tc.rate_category = 'intra_eu_acquisition' and v_partner.tax_territory <> 'eu' then
      raise exception 'Line %: an intra-EU acquisition (%) needs a vendor from another EU country', r.n, r.code;
    end if;
    if tc.rate_category in ('reverse_charge', 'intra_eu_acquisition') and v_comp.vat_regime = 'equivalence_surcharge' then
      raise exception 'Line %: reverse charge is not available for a retailer under the equivalence surcharge in this lab', r.n;
    end if;
    -- Recargo de equivalencia: el minorista vende con el IVA incluido en el precio (no lo liquida)
    if tc.rate_category = 'retail_surcharge' and not (v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'sale') then
      raise exception 'Line %: % is only for sales of a retailer under the equivalence surcharge', r.n, r.code;
    end if;
    if v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'sale' and tc.rate_pct > 0 then
      raise exception 'Line %: a retailer under the equivalence surcharge records its sales with VAT included (code VAT_RE_INC)', r.n;
    end if;
    if v_type = 'sale' and v_partner.equivalence_surcharge and tc.equivalence_surcharge_pct is not null
       and s.surcharge_account_id is null then
      raise exception 'Line %: the equivalence surcharge account for % is not set up (Taxes: run the setup again)', r.n, r.code;
    end if;

    -- Regla del lado: reducen las cuentas 606/608/609 · 706/708/709 y todas las líneas de una rectificativa
    v_sign := case when r.rel <> 0 then r.rel * case when v_kind = 'credit_memo' then -1 else 1 end   -- 0137
                   when v_kind = 'credit_memo'
                     or a.template_account in ('606', '608', '609', '706', '708', '709')
                     or (v_type = 'sale' and a.account_no like '438%' and not erp.invoice_is_advance(p))   -- 0133
                     or (r.discount and v_job_acc <> '')   -- 0135: el descuento sobre la tarifa
                     or r.adv is not null then -1 else 1 end;   -- 0103: descontar un anticipo también reduce

    v_work := v_work || jsonb_build_object(
      'n', r.n, 'gl_account_id', a.id, 'account_no', a.account_no, 'account_name', a.name,
      'amount', round(r.amount_txt::numeric, 2), 'tax_code', r.code, 'sign', v_sign, 'rate', tc.rate_pct,
      'description', r.descr,
      'cat', tc.rate_category, 're_pct', tc.equivalence_surcharge_pct, 'ttype', tc.tax_type,
      'in_acc', s.input_account_id, 'out_acc', s.output_account_id, 're_acc', s.surcharge_account_id);
  end loop;

  -- 0135 · suplidos: no más de lo pendiente de ese cliente, y siempre con algo propio que facturar
  if v_outlay > 0 then
    if jsonb_array_length(v_work) = 0 then raise exception 'An invoice needs at least one line of its own besides the outlays'; end if;
    if v_outlay > erp.outlay_pending(v_company, v_partner.id, v_posting) then
      raise exception 'Only % of outlays is pending with %: you cannot invoice %', erp.outlay_pending(v_company, v_partner.id, v_posting), v_partner.name, v_outlay;
    end if;
  end if;

  -- 1) Líneas de base: compras aumentan al DEBE · ventas aumentan al HABER
  for r in select * from jsonb_to_recordset(v_work)
             as w(n int, gl_account_id uuid, account_no text, account_name text, amount numeric,
                  tax_code text, sign int, description text) order by n
  loop
    v_n := v_n + 1;
    v_signed := r.sign * r.amount;
    v_total := v_total + v_signed;
    line_no := v_n; gl_account_id := r.gl_account_id; account_no := r.account_no; account_name := r.account_name;
    debit  := case when (v_type = 'purchase') = (v_signed > 0) then abs(v_signed) else 0 end;
    credit := case when (v_type = 'purchase') = (v_signed > 0) then 0 else abs(v_signed) end;
    tax_code := r.tax_code; tax_base := null; line_role := 'base';
    src_line := r.n; amount := r.amount; sign := r.sign; description := r.description;
    return next;
  end loop;

  v_base_total := v_total;   -- base imponible neta de la factura (con signo)

  -- 2) Cuotas: una por tipo, sobre la base neta de la factura, redondeada a céntimos
  for t in
    select w.tax_code as code, max(w.rate) as rate, max(w.re_pct) as re_pct, max(w.cat) as cat, max(w.ttype) as ttype,
           sum(w.sign * w.amount) as base,
           (array_agg(w.in_acc))[1] as in_acc, (array_agg(w.out_acc))[1] as out_acc, (array_agg(w.re_acc))[1] as re_acc,
           (array_agg(w.gl_account_id order by w.n))[1] as first_acc
    from jsonb_to_recordset(v_work) as w(n int, tax_code text, rate numeric, re_pct numeric, cat text, ttype text, sign int,
                                         amount numeric, in_acc uuid, out_acc uuid, re_acc uuid, gl_account_id uuid)
    group by w.tax_code order by w.tax_code
  loop
    v_signed := round(t.base * t.rate / 100, 2);
    src_line := null; amount := null; sign := null; description := null;
    tax_code := t.code; tax_base := t.base;

    if v_signed = 0 then
      -- tipo 0 % o sin cuota: no hay apunte, pero sí base para el libro registro
      line_no := null; gl_account_id := null; account_no := null; account_name := null;
      debit := 0; credit := 0; line_role := 'tax_exempt';
      return next;
      continue;
    end if;

    -- Prorrata: en las compras solo se deduce el porcentaje provisional del año; el resto es más coste
    v_pr := null;
    if v_type = 'purchase' and not v_nd then
      select pr.provisional_pct into v_pr from erp.pro_rata pr
      where pr.company_id = v_company and pr.tax_type = t.ttype and pr.year = extract(year from v_posting);
    end if;
    v_ded := case when v_pr is null then v_signed else round(v_signed * v_pr / 100, 2) end;

    if t.cat in ('reverse_charge', 'intra_eu_acquisition') then
      -- ISP / adquisición intracomunitaria: la EMPRESA se repercute y se soporta la cuota.
      -- 472 al Debe y 477 al Haber por el mismo importe; el proveedor no la cobra (no suma al total)
      if v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.in_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.in_acc;
        debit  := case when v_ded > 0 then v_ded else 0 end;
        credit := case when v_ded > 0 then 0 else -v_ded end;
        line_role := 'tax';
        return next;
      end if;
      if v_signed - v_ded <> 0 then   -- parte no deducible por la prorrata: a la cuenta de la compra
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.first_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.first_acc;
        debit  := case when v_signed - v_ded > 0 then v_signed - v_ded else 0 end;
        credit := case when v_signed - v_ded > 0 then 0 else v_ded - v_signed end;
        line_role := 'tax_nd';
        return next;
      end if;
      v_n := v_n + 1;
      line_no := v_n; gl_account_id := t.out_acc;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.out_acc;
      debit  := case when v_signed > 0 then 0 else -v_signed end;
      credit := case when v_signed > 0 then v_signed else 0 end;
      line_role := 'tax_rc';
      return next;
      continue;
    end if;

    v_total := v_total + v_signed;
    if v_pr is not null then
      -- Prorrata: 472 por la parte deducible y la cuenta de la compra por el resto
      if v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.in_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.in_acc;
        debit  := case when v_ded > 0 then v_ded else 0 end;
        credit := case when v_ded > 0 then 0 else -v_ded end;
        line_role := 'tax';
        return next;
      end if;
      if v_signed - v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.first_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.first_acc;
        debit  := case when v_signed - v_ded > 0 then v_signed - v_ded else 0 end;
        credit := case when v_signed - v_ded > 0 then 0 else v_ded - v_signed end;
        line_role := 'tax_nd';
        return next;
      end if;
    else
      -- Cuota normal (o no deducible: comerciante en recargo de equivalencia → mayor coste, a la cuenta de la compra)
      v_side_acc := case when v_nd then t.first_acc when v_type = 'purchase' then t.in_acc else t.out_acc end;
      v_n := v_n + 1;
      line_no := v_n; gl_account_id := v_side_acc;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = v_side_acc;
      debit  := case when (v_type = 'purchase') = (v_signed > 0) then abs(v_signed) else 0 end;
      credit := case when (v_type = 'purchase') = (v_signed > 0) then 0 else abs(v_signed) end;
      line_role := case when v_nd then 'tax_nd' else 'tax' end;
      return next;
    end if;

    -- Recargo de equivalencia: lo cobra el mayorista al minorista (477 recargo) y el minorista lo paga sin deducirlo
    if t.re_pct is not null and (v_nd or (v_type = 'sale' and v_partner.equivalence_surcharge)) then
      v_re := round(t.base * t.re_pct / 100, 2);
      if v_re <> 0 then
        v_total := v_total + v_re;
        v_side_acc := case when v_nd then t.first_acc else t.re_acc end;
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := v_side_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = v_side_acc;
        debit  := case when (v_type = 'purchase') = (v_re > 0) then abs(v_re) else 0 end;
        credit := case when (v_type = 'purchase') = (v_re > 0) then 0 else abs(v_re) end;
        line_role := case when v_nd then 'surcharge_nd' else 'surcharge' end;
        return next;
      end if;
    end if;
  end loop;

  -- 3) Retención IRPF sobre la base imponible (sin el impuesto):
  --    compras → 4751 al HABER (la empresa la retiene y la ingresa en Hacienda: modelos 111 / 115)
  --    ventas  → 473 al DEBE (el cliente nos la retiene: es un pago a cuenta de nuestro impuesto)
  if v_wh_code is not null then
    v_wh_amt := round(v_base_total * v_wh.rate_pct / 100, 2);
    if v_wh_amt <> 0 then
      v_n := v_n + 1;
      line_no := v_n;
      gl_account_id := case v_type when 'purchase' then v_whs.payable_account_id else v_whs.receivable_account_id end;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g
      where g.id = case v_type when 'purchase' then v_whs.payable_account_id else v_whs.receivable_account_id end;
      debit  := case when (v_type = 'purchase') = (v_wh_amt > 0) then 0 else abs(v_wh_amt) end;
      credit := case when (v_type = 'purchase') = (v_wh_amt > 0) then abs(v_wh_amt) else 0 end;
      tax_code := v_wh_code; tax_base := v_base_total; line_role := 'withholding';
      src_line := null; amount := null; sign := null; description := null;
      return next;
    end if;
  end if;

  -- 0134 · 3 bis) Retención de garantía sobre la base: se queda en su subcuenta (4305 / 4306 · 4005 / 4006) hasta que acaba la garantía
  if nullif(p->>'retention_pct', '') is not null then
    v_ret_amt := round(v_base_total * (p->>'retention_pct')::numeric / 100, 2);
    if v_ret_amt <> 0 then
      v_n := v_n + 1;
      line_no := v_n;
      select ra.account_id into gl_account_id from erp.retention_accounts ra
      where ra.partner_id = v_partner.id and ra.is_long = (p->>'retention_long')::boolean;
      -- en la vista previa puede no existir aún: se crea al registrar la primera factura con retención
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = gl_account_id;
      account_no := coalesce(account_no, left(v_pacc.account_no, 3) || case when (p->>'retention_long')::boolean then '6' else '5' end || '…');
      account_name := coalesce(account_name, 'Retención de garantía · ' || v_partner.name);
      debit  := case when (v_type = 'purchase') = (v_ret_amt > 0) then 0 else abs(v_ret_amt) end;
      credit := case when (v_type = 'purchase') = (v_ret_amt > 0) then abs(v_ret_amt) else 0 end;
      tax_code := null; tax_base := null; line_role := 'retention';
      src_line := null; amount := null; sign := null; description := null;
      return next;
    end if;
  end if;
  v_wh_amt := v_wh_amt + v_ret_amt;   -- 0134: al tercero, ni una ni otra

  -- 0135 · 3 ter) Suplidos: se recupera lo pagado por el cliente (440 H). Suma a lo que se le cobra, no al total de la factura
  if v_outlay > 0 then
    v_n := v_n + 1;
    line_no := v_n;
    select o.account_id into gl_account_id from erp.outlays o where o.company_id = v_company limit 1;
    select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = gl_account_id;
    debit := 0; credit := v_outlay; tax_code := null; tax_base := null; line_role := 'outlay';
    src_line := null; amount := null; sign := null; description := 'Suplidos';
    return next;
    v_wh_amt := v_wh_amt - v_outlay;
  end if;

  -- 4) Tercero: lado contrario, por el total menos la retención (lo que realmente se paga o se cobra)
  if v_total = 0 then
    raise exception 'The invoice total is zero';
  end if;
  if v_kind = 'invoice' and v_total < 0 then
    raise exception 'The invoice total is negative: register it as a credit memo';
  end if;
  v_n := v_n + 1;
  line_no := v_n; gl_account_id := v_pacc.id; account_no := v_pacc.account_no; account_name := v_pacc.name;
  debit  := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then 0 else abs(v_total - v_wh_amt) end;
  credit := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then abs(v_total - v_wh_amt) else 0 end;
  tax_code := null; tax_base := null; line_role := 'partner';
  src_line := null; amount := null; sign := null; description := null;
  return next;
end $function$
;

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
end $function$
;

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
     and not exists (select 1 from erp.order_months om where om.entry_id = e.id)   -- v0.82.0: cierre de pedidos
     and not exists (select 1 from erp.asset_operations ao where e.id = any (ao.entry_ids))   -- v0.90.0: permuta y compra de un negocio
     and not exists (select 1 from erp.invoice_fx_revaluations fx where fx.entry_id = e.id)   -- v0.91.0: diferencias de cambio del cierre
     and not exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))   -- v0.92.0: recuento mensual del comercio
     and not exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id))   -- v0.93.0: depósitos y no-shows
     and not exists (select 1 from erp.stay_accruals sa where e.id in (sa.entry_id, sa.reversal_entry_id))   -- v0.93.0: devengo de noches
     and not exists (select 1 from erp.internal_consumptions ic2 where ic2.entry_id = e.id)   -- v0.93.0: consumo interno de cocina
     and not exists (select 1 from erp.settlements sl where sl.entry_id = e.id)   -- v0.94.0: liquidaciones de intermediarios
     and not exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))   -- v0.94.0: devoluciones
     and not exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))   -- v0.94.0: devoluciones esperadas
     and not exists (select 1 from erp.contract_months cm2 where e.id = any (cm2.entry_ids))   -- v0.95.0: grado de avance de los contratos
     and not exists (select 1 from erp.retention_moves rmv where rmv.entry_id = e.id)   -- v0.95.0: retenciones de garantía
     and not exists (select 1 from erp.job_months jm where e.id = any (jm.entry_ids))   -- v0.96.0: trabajo en curso por horas
     and not exists (select 1 from erp.outlays ol where ol.entry_id = e.id)   -- v0.96.0: suplidos
     and not exists (select 1 from erp.prior_period_adjustments pa where pa.entry_id = e.id)   -- v0.98.0: errores y cambios de criterio
     and not exists (select 1 from erp.prior_period_releases pr2 where pr2.entry_id = e.id)
     and not exists (select 1 from erp.subsequent_events se where e.id = any (se.entry_ids))   -- v0.98.0: hechos posteriores
  from erp.journal_entries e where e.id = p_entry;
$function$
;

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
    -- v0.98.0: correcciones de otro año y hechos posteriores
    if exists (select 1 from erp.prior_period_adjustments where entry_id = new.reversal_of)
       or exists (select 1 from erp.prior_period_releases where entry_id = new.reversal_of) then
      raise exception 'This entry belongs to a correction of another year: undo it from Year-end adjustments';
    end if;
    if exists (select 1 from erp.subsequent_events where status = 'active' and new.reversal_of = any (entry_ids)) then
      raise exception 'This entry belongs to a subsequent event: undo it from Subsequent events';
    end if;
    -- v0.72.0: el cierre de un mes de costes
    if exists (select 1 from erp.cost_months where new.reversal_of in (close_entry_id, wip_entry_id)) then
      raise exception 'This entry belongs to a costing month: undo it by reopening the month in Costs';
    end if;
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION erp.cancel_impairment(p_impairment uuid, p_date date DEFAULT NULL::date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare i erp.receivable_impairments; v_no int;
begin
  select * into i from erp.receivable_impairments where id = p_impairment;
  if not found then raise exception 'Impairment not found'; end if;
  if not erp.can_write(i.company_id) then raise exception 'No permission to register impairments in this company'; end if;
  if i.status = 'cancelled' then raise exception 'Impairment % is already cancelled', i.code; end if;
  if i.status = 'written_off' then raise exception 'Impairment % was applied to a write-off: cancel the write-off first', i.code; end if;
  if i.status = 'active' and coalesce(current_setting('erp.event_engine', true), '') <> 'on'   -- 0137
     and exists (select 1 from erp.subsequent_events s where s.status = 'active' and i.id = any (s.impairment_ids)) then
    raise exception 'This entry belongs to a subsequent event: undo it from Subsequent events';
  end if;
  if i.status = 'reversed' then
    if exists (select 1 from erp.receivable_impairments x where x.invoice_id = i.invoice_id and x.status = 'active' and x.id <> i.id)
       or (i.method = 'global' and exists (select 1 from erp.receivable_impairments x
                                           where x.company_id = i.company_id and x.method = 'global' and x.status = 'active')) then
      raise exception 'There is a newer active impairment: cancel it first';
    end if;
    v_no := erp.adjust_reverse(i.end_entry_id, coalesce(p_date, i.end_date), 'Reversión deshecha');
    update erp.receivable_impairments set status = 'active', end_date = null, end_entry_id = null where id = i.id;
  else
    v_no := erp.adjust_reverse(i.entry_id, coalesce(p_date, i.impair_date), 'Deterioro anulado');
    update erp.receivable_impairments set status = 'cancelled', cancel_entry_id = (select reversed_by from erp.journal_entries where id = i.entry_id)
    where id = i.id;
  end if;
  return v_no;
end $function$
;

CREATE OR REPLACE FUNCTION erp.reopen_fiscal_year(p_company uuid, p_year integer)
 RETURNS void
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  v_c    erp.year_closings;
  v_fy   erp.fiscal_years;
begin
  if not erp.is_admin(p_company) then
    raise exception 'Only the company admin can reopen the fiscal year';
  end if;
  perform pg_advisory_xact_lock(hashtext('closing/' || p_company));
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  select * into v_c from erp.year_closings where fiscal_year_id = v_fy.id and status = 'posted';
  if v_c.id is null then
    raise exception 'Fiscal year % is not closed', p_year;
  end if;
  if exists (select 1 from erp.fiscal_years where company_id = p_company and year = p_year + 1 and status = 'closed') then
    raise exception 'Reopen fiscal year % first', p_year + 1;
  end if;

  -- 0137: lo que se corrigió o se cambió contando con ese cierre va antes
  if exists (select 1 from erp.prior_period_adjustments a where a.company_id = p_company and a.status = 'active' and a.affected_year = p_year)
     or exists (select 1 from erp.asset_estimate_changes c where c.company_id = p_company and c.effective_date > v_fy.ending_date) then
    raise exception 'Fiscal year % has later corrections or changes of estimate: undo them first (Year-end adjustments)', p_year;
  end if;

  perform set_config('erp.year_closing_engine', 'on', true);
  update erp.fiscal_years set status = 'open' where id = v_fy.id;
  if v_c.opening_entry_id is not null then perform erp.reverse_entry(v_c.opening_entry_id, null, 'Reapertura del ejercicio ' || p_year); end if;
  if v_c.closing_entry_id is not null then perform erp.reverse_entry(v_c.closing_entry_id, null, 'Reapertura del ejercicio ' || p_year); end if;
  if v_c.closing_pl_entry_id is not null then perform erp.reverse_entry(v_c.closing_pl_entry_id, null, 'Reapertura del ejercicio ' || p_year); end if;
  update erp.year_closings set status = 'cancelled' where id = v_c.id;
  perform set_config('erp.year_closing_engine', 'off', true);
end $function$
;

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
  delete from erp.subsequent_events      where company_id = p_company;   -- v0.98.0
  delete from erp.prior_period_adjustments where company_id = p_company; -- v0.98.0 (lo imputado y el cambio de método, en cascada)
  delete from erp.related_party_operations where company_id = p_company; -- v0.98.0
  delete from erp.related_parties        where company_id = p_company;   -- v0.98.0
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

CREATE OR REPLACE FUNCTION erp.memory_data(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_fy  erp.fiscal_years;
  v_co  erp.companies;
  b     jsonb;
  pg    jsonb;
  mv    jsonb;
  v_dist jsonb;
  v_staff numeric;
  v_new jsonb;   -- 0137
  v_paid numeric; v_paid_days numeric; v_pend numeric; v_pend_days numeric;
begin
  if not erp.can_report(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then return null; end if;
  select * into v_co from erp.companies where id = p_company;
  select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance') f;
  select jsonb_object_agg(f.code, f.amount) into pg from erp.financial_statement(p_company, p_year, 'pyg') f;
  select jsonb_object_agg(m.prefix, jsonb_build_object('opening', m.opening, 'debit', m.debit, 'credit', m.credit, 'closing', m.closing))
  into mv from erp.memory_moves(p_company, p_year, array[
    '20', '21', '22', '280', '281', '282', '29',              -- inmovilizado, amortización y deterioro
    '25', '26', '53', '54', '43', '44', '57',                 -- activos financieros
    '170', '171', '173', '174', '175', '176', '177', '178', '179', '520', '521', '523', '524', '525', '526', '527', '528', '529',
    '40', '41', '465',                                        -- pasivos financieros
    '100', '102', '103', '104', '110', '112', '113', '114', '115', '118', '119', '120', '121', '129', '557',
    '473', '4752', '474', '479', '630',                       -- situación fiscal
    '600', '601', '602', '61', '640', '641', '642', '643', '644', '649',
    '130', '131', '132', '746', '747']) m;

  -- Aplicación del resultado: la distribución aprobada al año siguiente (si ya se hizo)
  select coalesce(jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'amount', x.amount) order by x.account_no), '[]')
  into v_dist
  from (select g.account_no, g.name, sum(l.credit - l.debit) as amount
        from erp.equity_operations o
        join erp.journal_lines l on l.entry_id = any (o.entry_ids)
        join erp.gl_accounts g on g.id = l.gl_account_id
        where o.company_id = p_company and o.kind = 'distribution' and o.status <> 'cancelled'
          and o.op_date > v_fy.ending_date and o.op_date <= v_fy.ending_date + interval '1 year'
          and g.account_no not like '129%'
        group by g.account_no, g.name having sum(l.credit - l.debit) <> 0) x;

  -- Plantilla media: los días de alta de cada empleado (ficticio) en el ejercicio / los días del ejercicio
  select coalesce(round(sum(greatest(0, least(coalesce(em.end_date, v_fy.ending_date), v_fy.ending_date)
                                      - greatest(em.hire_date, v_fy.starting_date) + 1))::numeric
                        / (v_fy.ending_date - v_fy.starting_date + 1), 2), 0)
  into v_staff
  from erp.employees em where em.company_id = p_company and em.hire_date <= v_fy.ending_date
    and (em.end_date is null or em.end_date >= v_fy.starting_date);

  -- Periodo medio de pago a proveedores: pagos del ejercicio (días desde la factura) y facturas pendientes al cierre
  select coalesce(sum(a.amount), 0), coalesce(sum(a.amount * (p.payment_date - i.invoice_date)), 0)
  into v_paid, v_paid_days
  from erp.payment_applications a
  join erp.payments p on p.id = a.payment_id
  join erp.invoices i on i.id = a.invoice_id
  where a.company_id = p_company and i.invoice_type = 'purchase' and a.unapplied_on is null and p.cancelled_on is null
    and p.payment_date between v_fy.starting_date and v_fy.ending_date
    and not exists (select 1 from erp.bills bl where bl.payment_id = p.id);
  select coalesce(sum(o.pending), 0), coalesce(sum(o.pending * (v_fy.ending_date - i.invoice_date)), 0)
  into v_pend, v_pend_days
  from erp.open_items(p_company, v_fy.ending_date) o join erp.invoices i on i.id = o.invoice_id
  where o.invoice_type = 'purchase' and o.pending > 0;

  -- 0137 · v0.98.0: hechos posteriores, partes vinculadas, comparativos reexpresados y cambios de estimación
  v_new := jsonb_build_object(
    'subsequent', coalesce((select jsonb_agg(jsonb_build_object('date', s.event_date, 'description', s.description, 'kind', s.kind, 'effect', s.estimated_effect,
        'notes', s.notes, 'partner', (select bp.name from erp.business_partners bp where bp.id = s.partner_id)) order by s.event_date, s.created_at)
      from erp.subsequent_events s where s.company_id = p_company and s.year = p_year and s.status = 'active'), '[]'),
    'formulated_on', (select f.formulated_on from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
    'related', erp.related_party_summary(p_company, p_year),
    'restatements', coalesce((select jsonb_agg(jsonb_build_object('code', a.code, 'kind', a.kind, 'affected_year', a.affected_year, 'date', a.adjustment_date,
        'description', a.description, 'gross', a.gross, 'tax', a.tax, 'net', a.net, 'restate', a.restate_comparatives) order by a.code)
      from erp.prior_period_adjustments a where a.company_id = p_company and a.status = 'active' and a.adjustment_date between v_fy.starting_date and v_fy.ending_date), '[]'),
    'estimates', coalesce((select jsonb_agg(jsonb_build_object('asset', fa.name, 'date', c.effective_date, 'old_life_months', c.old_life_months, 'new_life_months', c.new_life_months,
        'old_residual', c.old_residual, 'new_residual', c.new_residual, 'old_monthly', c.old_monthly, 'new_monthly', c.new_monthly, 'reason', c.reason) order by c.effective_date, fa.code)
      from erp.asset_estimate_changes c join erp.fixed_assets fa on fa.id = c.asset_id
      where c.company_id = p_company and c.effective_date between v_fy.starting_date and v_fy.ending_date), '[]'));

  return v_new || jsonb_build_object(
    'company', jsonb_build_object('name', v_co.name, 'vat_no', v_co.vat_registration_no, 'legal_form', v_co.legal_form,
                                  'currency', v_co.currency_code, 'territory', v_co.tax_territory),
    'year', p_year, 'starting_date', v_fy.starting_date, 'ending_date', v_fy.ending_date, 'status', v_fy.status,
    'balance', b, 'pyg', pg, 'moves', mv, 'distribution', v_dist,
    'result', coalesce((pg->>'PD')::numeric, 0),
    'staff_avg', v_staff,
    'pmp', jsonb_build_object('paid', v_paid, 'paid_ratio', case when v_paid > 0 then round(v_paid_days / v_paid, 1) end,
                              'pending', v_pend, 'pending_ratio', case when v_pend > 0 then round(v_pend_days / v_pend, 1) end,
                              'days', case when v_paid + v_pend > 0 then round((v_paid_days + v_pend_days) / (v_paid + v_pend), 1) end));
end $function$
;

CREATE OR REPLACE FUNCTION erp.case_continue(p_company uuid, p_months integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
    elsif l.case_key = 'salsas_laurisilva' then perform erp.fin4_case_stage(p_company, l.next_month, l.mode);   -- v0.98.0: por tandas
    else raise exception 'Case % does not load by months', l.case_key; end if;
    l.next_month := l.next_month + 1; i := i + 1;
  end loop;
  if l.next_month > l.last_month and i > 0 then perform erp.budget_case_model(p_company); end if;   -- v0.97.0 · con el año entero, su presupuesto del siguiente
  update erp.case_loads set next_month = l.next_month, updated_at = now() where company_id = p_company;
  return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
    'left', greatest(l.last_month - l.next_month + 1, 0), 'done', l.next_month > l.last_month,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
end $function$
;

CREATE OR REPLACE FUNCTION erp.load_case(p_company uuid, p_case text DEFAULT 'taller_atlantico'::text, p_mode text DEFAULT 'full'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
AS $function$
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

  -- v0.96.0 · la asesoría (Asesores Mareta Alta) tiene su propio cargador, por meses
  if p_case = 'mareta_alta' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'services' where id = e;
    perform erp.advisory_case_mareta(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
  end if;

  -- v0.95.0 · la constructora (Construcciones Jable Oscuro) tiene su propio cargador, por meses
  if p_case = 'jable_oscuro' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'services' where id = e;
    perform erp.construction_case_jable(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
  end if;

  -- v0.94.0 · la tienda online (Malpaís Cosmética) tiene su propio cargador, por meses
  if p_case = 'malpais_cosmetica' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'ecommerce' where id = e;
    perform erp.online_case_malpais(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
  end if;

  -- v0.93.0 · el hotel (Hotel Cardón Azul) tiene su propio cargador, por meses como el supermercado
  if p_case = 'cardon_azul' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'services' where id = e;
    perform erp.hotel_case_cardon(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
  end if;

  -- v0.92.0 · el supermercado (Autoservicio Tajinaste Rojo) tiene su propio cargador
  if p_case = 'tajinaste_rojo' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'retail' where id = e;
    perform erp.retail_case_tajinaste(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
  end if;

  -- v0.82.0 · el caso de costes por pedidos (Imprenta Tabaiba Azul) tiene su propio cargador
  if p_case = 'imprenta_tabaiba' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'manufacturing' where id = e;
    perform erp.order_case_tabaiba(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'));
  end if;

  -- v0.72.0 · el caso de costes (Salsas Laurisilva) tiene su propio cargador
  if p_case = 'salsas_laurisilva' then
    update erp.companies set case_key = p_case, case_mode = p_mode, industry = 'manufacturing' where id = e;
    perform erp.cost_case_salsas(e, p_mode);
    -- 0137 · v0.98.0: el cierre de 2026 y lo que pasa después se cargan por tandas (erp.case_continue)
    perform erp.fin4_case_start(e, p_mode);
    return jsonb_build_object('company_id', e, 'case', p_case, 'mode', p_mode,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = e and j.status = 'posted'),
      'left', (select greatest(l.last_month - l.next_month + 1, 0) from erp.case_loads l where l.company_id = e));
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
end $function$
;

CREATE OR REPLACE FUNCTION erp.case_progress(p_company uuid)
 RETURNS TABLE(n integer, phase text, date_label text, date_label_en text, title text, title_en text, entry text, why text, why_en text, screen text, checklist_code text, status text, entries jsonb)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case erp.cases; v_cl jsonb;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_case from erp.cases where key = (select case_key from erp.companies where id = p_company);
  if not found then raise exception 'No case loaded in this company'; end if;
  select jsonb_object_agg(k.code, k.status) into v_cl from erp.closing_checklist(p_company, v_case.year) k;
  -- 0137 · v0.98.0: los pasos de Financiera IV no están en la lista del cierre
  v_cl := v_cl || jsonb_build_object(
    'sub_adjusts',    case when exists (select 1 from erp.subsequent_events x where x.company_id = p_company and x.status = 'active' and x.kind = 'adjusts') then 'done' else 'pending' end,
    'sub_disclosure', case when exists (select 1 from erp.subsequent_events x where x.company_id = p_company and x.status = 'active' and x.kind = 'disclosure') then 'done' else 'pending' end,
    'formulated',     case when exists (select 1 from erp.accounts_formulations x where x.company_id = p_company) then 'done' else 'pending' end,
    'estimate',       case when exists (select 1 from erp.asset_estimate_changes x where x.company_id = p_company) then 'done' else 'pending' end,
    'method_change',  case when exists (select 1 from erp.stock_method_changes x where x.company_id = p_company) then 'done' else 'pending' end,
    'related_op',     case when exists (select 1 from erp.related_party_operations x where x.company_id = p_company) then 'done' else 'pending' end,
    'prior_error',    case when exists (select 1 from erp.prior_period_adjustments x where x.company_id = p_company and x.status = 'active' and x.kind = 'error') then 'done' else 'pending' end);
  return query
  select s.n, s.phase, s.date_label, s.date_label_en, s.title, s.title_en, s.entry, s.why, s.why_en, s.screen, s.checklist_code,
         case when exists (select 1 from erp.case_entries ce where ce.company_id = p_company and ce.n = s.n) then 'done'
              when s.n = 14 and exists (select 1 from erp.case_entries ce where ce.company_id = p_company and ce.n = 13) then 'done'
              when s.checklist_code is not null and v_cl->>s.checklist_code in ('done', 'na') then 'done'
              else 'pending' end,
         coalesce((select jsonb_agg(jsonb_build_object('entry_id', j.id, 'year', fy.year, 'entry_no', j.entry_no, 'date', j.posting_date,
                                                       'description', j.description) order by j.posting_date, j.entry_no)
                   from erp.case_entries ce join erp.journal_entries j on j.id = ce.entry_id
                   join erp.fiscal_years fy on fy.id = j.fiscal_year_id
                   where ce.company_id = p_company and ce.n = s.n), '[]'::jsonb)
  from erp.case_steps s where s.case_key = v_case.key
  order by s.n;
end $function$
;

CREATE OR REPLACE FUNCTION erp.audit_lines(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS TABLE(entry_id uuid, entry_no integer, posting_date date, k uuid, source text, account_no text, account_name text, debit numeric, credit numeric, tax_code text)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 20000
 SET search_path TO 'erp', 'public'
AS $function$
  with docs as (
    select i.entry_id as k, 1 as p, 'invoice' as s from erp.invoices i where i.company_id = p_company
    union all select s.entry_id, 2, 'settlement' from erp.tax_settlements s where s.company_id = p_company
    union all select p.entry_id, 3, 'pro_rata' from erp.pro_rata p where p.company_id = p_company
    -- v0.36.0: periodificaciones y deterioros (antes que los cobros: la insolvencia firme también lo es)
    union all select x, 4, 'accrual' from erp.accruals ac, unnest(array[ac.entry_id, ac.reversal_entry_id]) x where ac.company_id = p_company
    union all select x, 5, 'impairment' from erp.receivable_impairments ri, unnest(array[ri.entry_id, ri.end_entry_id]) x where ri.company_id = p_company
    union all select w.entry_id, 5, 'impairment' from erp.receivable_writeoffs w where w.company_id = p_company
    -- v0.37.0: provisiones · v0.36.0: existencias
    union all select pm.entry_id, 6, 'provision' from erp.provision_movements pm where pm.company_id = p_company
    union all select ic.entry_id, 7, 'inventory' from erp.inventory_counts ic where ic.company_id = p_company
    -- 0133 · v0.94.0: el recuento del comercio, la mercancía devuelta, las devoluciones esperadas y las liquidaciones de intermediarios
    union all select x, 7, 'inventory' from erp.goods_counts gc, unnest(array[gc.entry_id, gc.undo_entry_id]) x where gc.company_id = p_company
    union all select sr.stock_entry_id, 7, 'inventory' from erp.sales_returns sr where sr.company_id = p_company
    union all select x, 6, 'provision' from erp.return_months rm, unnest(rm.entry_ids) x where rm.company_id = p_company
    -- 0134 · v0.95.0: el grado de avance de los contratos y las retenciones de garantía
    union all select x, 4, 'accrual' from erp.contract_months cm, unnest(cm.entry_ids) x where cm.company_id = p_company
    union all select rv.entry_id, 13, 'payment' from erp.retention_moves rv where rv.company_id = p_company
    -- 0137 · v0.98.0: errores y cambios de criterio (con lo que se imputa después) y hechos posteriores
    union all select pa.entry_id, 4, 'accrual' from erp.prior_period_adjustments pa where pa.company_id = p_company and pa.entry_id is not null
    union all select pr2.entry_id, 4, 'accrual' from (select distinct x.entry_id from erp.prior_period_releases x where x.company_id = p_company) pr2
    union all select x, 4, 'accrual' from erp.subsequent_events se, unnest(se.entry_ids) x where se.company_id = p_company and cardinality(se.impairment_ids) = 0
    -- 0135 · v0.96.0: el trabajo en curso por horas y los suplidos
    union all select x, 4, 'accrual' from erp.job_months jm, unnest(jm.entry_ids) x where jm.company_id = p_company
    union all select ol.entry_id, 13, 'payment' from erp.outlays ol where ol.company_id = p_company
    union all select sl.entry_id, 13, 'payment' from erp.settlements sl where sl.company_id = p_company
    -- v0.41.0: Impuesto sobre Sociedades · v0.42.0: operaciones societarias
    union all select x, 8, 'corporate_tax' from erp.corporate_tax_returns ct, unnest(array[ct.current_entry_id, ct.deferred_entry_id]) x where ct.company_id = p_company
    union all select x, 9, 'equity' from erp.equity_operations eo, unnest(eo.entry_ids) x where eo.company_id = p_company
    -- v0.43.0: préstamos y arrendamiento financiero · v0.44.0: subvenciones
    union all select le.entry_id, 10, 'financing' from erp.loan_events le where le.company_id = p_company
    union all select ge.entry_id, 11, 'grant' from erp.grant_events ge where ge.company_id = p_company
    -- v0.38.0: nóminas y sus pagos
    union all select x, 12, 'payroll' from erp.payroll_runs pr, unnest(array[pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id]) x where pr.company_id = p_company
    union all select x, 13, 'payment' from erp.payments py, unnest(array[py.entry_id, py.cancel_entry_id]) x where py.cancelled_on is null and py.company_id = p_company and not py.linked
    union all select d.entry_id, 14, 'asset' from erp.asset_depreciations d where d.company_id = p_company
    union all select fa.disposal_entry_id, 14, 'asset' from erp.fixed_assets fa where fa.company_id = p_company
    union all select ae.entry_id, 14, 'asset' from erp.asset_events ae where ae.company_id = p_company
  ), src as (
    select d.k, (array_agg(d.s order by d.p))[1] as s from docs d where d.k is not null group by d.k
  )
  select e.id, e.entry_no, e.posting_date, coalesce(e.reversal_of, e.id),
         coalesce(src.s, case when (case when e.reversal_of is null then e.import_batch_id
                                         else (select o.import_batch_id from erp.journal_entries o where o.id = e.reversal_of) end)
                                   is not null then 'import' else 'manual' end),
         l.account_no, l.name, l.debit, l.credit, l.tax_code
  -- primero los asientos del ejercicio (por su índice) y después los apuntes de cada asiento (por su índice):
  -- v0.52.3 · así no se recorren los apuntes ni los asientos de toda la base, que crecen con las demás empresas
  from (select e.* from erp.journal_entries e
        where e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
          and e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
          and (p_to_date is null or e.posting_date <= p_to_date) and erp.can_report(p_company)
        offset 0) e
  left join src on src.k = coalesce(e.reversal_of, e.id)
  cross join lateral (
    select g.account_no, g.name, jl.debit, jl.credit, jl.tax_code
    from erp.journal_lines jl join erp.gl_accounts g on g.id = jl.gl_account_id
    where jl.entry_id = e.id
    offset 0) l
$function$
;

CREATE OR REPLACE FUNCTION erp.audit_lines_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS SETOF erp.audit_line
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 20000
 SET search_path TO 'erp', 'public'
AS $function$
  with docs as (
    select i.entry_id as k, 1 as p, 'invoice' as s from erp.invoices i where i.company_id = p_company
    union all select s.entry_id, 2, 'settlement' from erp.tax_settlements s where s.company_id = p_company
    union all select p.entry_id, 3, 'pro_rata' from erp.pro_rata p where p.company_id = p_company
    -- v0.36.0: periodificaciones y deterioros (antes que los cobros: la insolvencia firme también lo es)
    union all select x, 4, 'accrual' from erp.accruals ac, unnest(array[ac.entry_id, ac.reversal_entry_id]) x where ac.company_id = p_company
    union all select x, 5, 'impairment' from erp.receivable_impairments ri, unnest(array[ri.entry_id, ri.end_entry_id]) x where ri.company_id = p_company
    union all select w.entry_id, 5, 'impairment' from erp.receivable_writeoffs w where w.company_id = p_company
    -- v0.37.0: provisiones · v0.36.0: existencias
    union all select pm.entry_id, 6, 'provision' from erp.provision_movements pm where pm.company_id = p_company
    union all select ic.entry_id, 7, 'inventory' from erp.inventory_counts ic where ic.company_id = p_company
    -- 0133 · v0.94.0: el recuento del comercio, la mercancía devuelta, las devoluciones esperadas y las liquidaciones de intermediarios
    union all select x, 7, 'inventory' from erp.goods_counts gc, unnest(array[gc.entry_id, gc.undo_entry_id]) x where gc.company_id = p_company
    union all select sr.stock_entry_id, 7, 'inventory' from erp.sales_returns sr where sr.company_id = p_company
    union all select x, 6, 'provision' from erp.return_months rm, unnest(rm.entry_ids) x where rm.company_id = p_company
    -- 0134 · v0.95.0: el grado de avance de los contratos y las retenciones de garantía
    union all select x, 4, 'accrual' from erp.contract_months cm, unnest(cm.entry_ids) x where cm.company_id = p_company
    union all select rv.entry_id, 13, 'payment' from erp.retention_moves rv where rv.company_id = p_company
    -- 0137 · v0.98.0: errores y cambios de criterio (con lo que se imputa después) y hechos posteriores
    union all select pa.entry_id, 4, 'accrual' from erp.prior_period_adjustments pa where pa.company_id = p_company and pa.entry_id is not null
    union all select pr2.entry_id, 4, 'accrual' from (select distinct x.entry_id from erp.prior_period_releases x where x.company_id = p_company) pr2
    union all select x, 4, 'accrual' from erp.subsequent_events se, unnest(se.entry_ids) x where se.company_id = p_company and cardinality(se.impairment_ids) = 0
    -- 0135 · v0.96.0: el trabajo en curso por horas y los suplidos
    union all select x, 4, 'accrual' from erp.job_months jm, unnest(jm.entry_ids) x where jm.company_id = p_company
    union all select ol.entry_id, 13, 'payment' from erp.outlays ol where ol.company_id = p_company
    union all select sl.entry_id, 13, 'payment' from erp.settlements sl where sl.company_id = p_company
    -- v0.41.0: Impuesto sobre Sociedades · v0.42.0: operaciones societarias
    union all select x, 8, 'corporate_tax' from erp.corporate_tax_returns ct, unnest(array[ct.current_entry_id, ct.deferred_entry_id]) x where ct.company_id = p_company
    union all select x, 9, 'equity' from erp.equity_operations eo, unnest(eo.entry_ids) x where eo.company_id = p_company
    -- v0.43.0: préstamos y arrendamiento financiero · v0.44.0: subvenciones
    union all select le.entry_id, 10, 'financing' from erp.loan_events le where le.company_id = p_company
    union all select ge.entry_id, 11, 'grant' from erp.grant_events ge where ge.company_id = p_company
    -- v0.38.0: nóminas y sus pagos
    union all select x, 12, 'payroll' from erp.payroll_runs pr, unnest(array[pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id]) x where pr.company_id = p_company
    union all select x, 13, 'payment' from erp.payments py, unnest(array[py.entry_id, py.cancel_entry_id]) x where py.cancelled_on is null and py.company_id = p_company and not py.linked
    union all select d.entry_id, 14, 'asset' from erp.asset_depreciations d where d.company_id = p_company
    union all select fa.disposal_entry_id, 14, 'asset' from erp.fixed_assets fa where fa.company_id = p_company
    union all select ae.entry_id, 14, 'asset' from erp.asset_events ae where ae.company_id = p_company
  ), src as (
    select d.k, (array_agg(d.s order by d.p))[1] as s from docs d where d.k is not null group by d.k
  )
, ents as (
    -- los asientos del ejercicio (por su índice), con su origen
    select e.id, e.entry_no, e.posting_date, coalesce(e.reversal_of, e.id) as k,
           coalesce(src.s, case when (case when e.reversal_of is null then e.import_batch_id
                                           else (select o.import_batch_id from erp.journal_entries o where o.id = e.reversal_of) end)
                                     is not null then 'import' else 'manual' end) as source
    from (select e.* from erp.journal_entries e
          where e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
            and e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
            and (p_to_date is null or e.posting_date <= p_to_date) and erp.can_report(p_company)
          offset 0) e
    left join src on src.k = coalesce(e.reversal_of, e.id)
  ), lines as (
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from erp.journal_lines l
    where l.company_id = p_company
      and l.gl_account_id in (select g.id from erp.gl_accounts g where g.company_id = p_company and g.account_no like '47%')
    union
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from erp.journal_lines l
    where l.company_id = p_company and l.tax_code is not null
    union
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from ents e cross join lateral (select jl.* from erp.journal_lines jl where jl.entry_id = e.id offset 0) l
    where e.source = 'manual'
  )
  select e.id, e.entry_no, e.posting_date, e.k, e.source, g.account_no, g.name, l.debit, l.credit, l.tax_code
  from lines l
  join ents e on e.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id;
$function$
;

CREATE OR REPLACE FUNCTION erp.run_audit_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS TABLE(code text, sort integer, area text, status text, title text, title_en text, why text, why_en text, fix text, fix_en text, screen text, book numeric, ledger numeric, difference numeric, items integer, details jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_to     date := coalesce(p_to_date, (select f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year));
  v_type   text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  r        record;
  v_sev    text;
  v_prefix text;
  v_sign   int;
  v_err    boolean;
  v_book numeric; v_ledger numeric; v_items int; v_det jsonb;
  v_al     erp.audit_line[];   -- v0.52.3: los apuntes del ejercicio con su origen, calculados UNA vez para todas
  v_rules  jsonb;   -- v0.52.2: reglas de las cuentas controladas de la empresa
begin
  -- v0.52.3: el permiso, una vez (erp.can_report, como la seguridad fila a fila) y no en cada fila de cada consulta;
  -- todas las consultas de abajo filtran por la empresa
  if not erp.can_report(p_company) then return; end if;
  if v_type is null or v_to is null then return; end if;
  -- v0.52.4: solo los apuntes que usan las comprobaciones (cuentas 47, con impuesto y asientos manuales)
  select array_agg(x) into v_al from erp.audit_lines_checks(p_company, p_year, v_to) x;
  v_al := coalesce(v_al, '{}');     -- empresa o ejercicio que no existe (o no se puede ver)

  for r in select * from erp.audit_checks c order by c.sort loop
    v_book := null; v_ledger := null; v_items := 0; v_det := '[]'; v_sev := r.severity;

    if r.code in ('vat_input', 'vat_output') then
      -- 472 al Debe (soportado) · 477 al Haber (repercutido); sin liquidación ni prorrata
      v_prefix := case r.code when 'vat_input' then '472' else '477' end;
      v_sign   := case r.code when 'vat_input' then 1 else -1 end;
      select coalesce(sum(v_sign * (a.debit - a.credit)) filter (where a.source = 'invoice'), 0),
             coalesce(sum(v_sign * (a.debit - a.credit)), 0)
      into v_book, v_ledger
      from unnest(v_al) a
      where a.account_no like v_prefix || '%' and a.source not in ('settlement', 'pro_rata');
      -- Detalle: asientos manuales o importados (cada uno junto con su contraasiento: si se anularon, no salen)
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(v_sign * (a.debit - a.credit)) as amount
        from unnest(v_al) a
        where a.account_no like v_prefix || '%' and a.source in ('manual', 'import')
        group by a.k, a.source having sum(a.debit - a.credit) <> 0
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'tax_quota' then
      -- v0.33.1: apuntes manuales o importados en 472 / 477 con base y tipo, cuya cuota no es base × tipo
      --   (tolerancia de 1 céntimo por redondeo; un asiento ya anulado no cuenta)
      with x as (
        select e.id as entry_id, e.entry_no, e.posting_date,
               case when e.import_batch_id is not null then 'import' else 'manual' end as source,
               g.account_no, l.tax_code, c.rate_pct, l.tax_base,
               abs(l.debit - l.credit) as amount, round(abs(l.tax_base) * c.rate_pct / 100, 2) as expected
        from erp.journal_lines l
        join erp.journal_entries e on e.id = l.entry_id
        join erp.fiscal_years fy on fy.id = e.fiscal_year_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        join erp.tax_codes c on c.code = l.tax_code
        where e.company_id = p_company and fy.year = p_year and e.status = 'posted' and e.entry_type = 'normal'
          and l.company_id = p_company and g.company_id = p_company and fy.company_id = p_company   -- v0.52.3
          and e.posting_date <= v_to and e.reversal_of is null
          and not exists (select 1 from erp.journal_entries rv
                          where rv.reversal_of = e.id and rv.status = 'posted' and rv.posting_date <= v_to)
          and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
          and (g.account_no like '472%' or g.account_no like '477%')
          and coalesce(l.tax_base, 0) <> 0
      ), n as (
        select x.*, row_number() over (order by x.posting_date, x.entry_no) as rn
        from x where abs(x.amount - x.expected) > 0.01
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'rate_pct', n.rate_pct, 'tax_base', n.tax_base,
                                                   'amount', n.amount, 'expected', n.expected)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'withholdings' then
      -- Libro: retenciones practicadas en facturas recibidas (modelos 111 / 115)
      select coalesce(sum(w.withholding_amount), 0) into v_book
      from erp.v_withholding_register w
      where w.company_id = p_company and w.fiscal_year = p_year and w.side = 'withheld' and w.posting_date <= v_to;
      -- v0.38.0: más el IRPF de las nóminas (también va al modelo 111, casillas 01 a 03)
      v_book := v_book + coalesce((select sum(s.irpf) from erp.payslips s
                                   join erp.payroll_runs pr on pr.id = s.run_id
                                   join erp.journal_entries je on je.id = pr.entry_id
                                   join erp.fiscal_years f on f.id = je.fiscal_year_id
                                   where pr.company_id = p_company and pr.status = 'posted' and f.year = p_year and pr.period <= v_to), 0);
      -- Contabilidad: asientos que ABONAN la 4751 (las retenciones). Los que la cargan son el ingreso en Hacienda.
      -- Un contraasiento va con su original (por eso se agrupa por k y el signo es el del original).
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(a.credit - a.debit) as amount,
               (select sum(l.credit - l.debit) from erp.journal_lines l join erp.gl_accounts ga on ga.id = l.gl_account_id
                where l.entry_id = a.k and ga.account_no like '4751%' and ga.account_no not like '47512%') as original
        from unnest(v_al) a
        where a.account_no like '4751%' and a.account_no not like '47512%'   -- v0.42.0: la 47512 (dividendos) va al modelo 123
        group by a.k, a.source
      ), n as (
        select g.*, e.entry_no, e.posting_date,
               row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
        where g.original > 0
      )
      select coalesce(sum(n.amount), 0),
             count(*) filter (where n.source in ('manual', 'import') and n.amount <> 0)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.source in ('manual', 'import') and n.amount <> 0), '[]')
      into v_ledger, v_items, v_det
      from n;

    elsif r.code = 'tax_forms_settlements' then
      -- v0.39.0 · el resultado de cada modelo trimestral (303 / 420, desde el libro registro) frente a su liquidación
      --   contabilizada (desde la contabilidad): un trimestre liquidado aceptando una diferencia
      with q as (
        select g.q, erp.quarter_end(p_year, g.q) as q_end,
               (select b.amount from erp.tax_form_boxes(p_company, p_year, g.q) b where b.box = case v_type when 'VAT' then '46' else '41' end) as form_result,
               (select s.output_tax - s.input_tax from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type
                  and s.year = p_year and s.quarter = g.q and s.status = 'posted') as settled
        from generate_series(1, 4) g(q)
        where erp.quarter_end(p_year, g.q) <= v_to
      ), n as (   -- solo los trimestres liquidados (los que faltan por liquidar los avisa el asistente de cierre)
        select q.*, row_number() over (order by q.q) as rn from q
        where q.settled is not null and q.settled <> q.form_result
      )
      select (select coalesce(sum(form_result), 0) from q where settled is not null), (select coalesce(sum(settled), 0) from q), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('quarter', n.q, 'form', case v_type when 'VAT' then '303' else '420' end,
                                                   'form_result', n.form_result, 'settled', n.settled, 'amount', coalesce(n.settled, 0) - n.form_result)
                                order by n.rn), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'form347_missing_vat' then
      -- v0.39.0 · terceros que hay que declarar en el 347 (más de 3.005,06 € en el año) y no tienen NIF
      with n as (select f.*, row_number() over (order by f.partner_name) as rn from erp.form_347(p_company, p_year) f where f.missing_vat_no)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', n.partner_id, 'partner_name', n.partner_name, 'op_key', n.op_key,
                                                   'amount', n.total) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'sources_review' then
      -- v0.39.0 · fuentes oficiales sin revisar en más de un año (las normas y las instrucciones cambian)
      with n as (select s.*, row_number() over (order by s.checked, s.key) as rn from erp.sources s where s.checked < current_date - interval '1 year')
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('key', n.key, 'name', n.title, 'issuer', n.issuer, 'checked', n.checked) order by n.rn), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'partners' then
      with x as (
        select 'purchase' as t, a.* from erp.aging(p_company, 'purchase', v_to) a
        union all
        select 'sale', a.* from erp.aging(p_company, 'sale', v_to) a
      ), d as (
        select x.*, row_number() over (order by abs(x.account_balance - x.total) desc, x.partner_name) as rn
        from x where x.account_balance <> x.total
      )
      select coalesce(sum(d.total), 0), coalesce(sum(d.account_balance), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', d.partner_id, 'partner_name', d.partner_name,
                                                   'account_no', d.partner_account_no, 'invoice_type', d.t,
                                                   'pending', d.total, 'balance', d.account_balance,
                                                   'amount', d.account_balance - d.total)
                                order by d.rn) filter (where d.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from d;

    elsif r.code = 'anomalies' then
      select count(*)::int, bool_or(b.severity = 'error'),
             coalesce(jsonb_agg(jsonb_build_object('account_no', b.account_no, 'account_name', b.name, 'expected', b.expected,
                                                   'amount', b.balance, 'reclass_to', b.reclass_to, 'severity', b.severity,
                                                   'note', b.note, 'note_en', b.note_en)), '[]')
      into v_items, v_err, v_det
      from erp.balance_anomalies(p_company, p_year, null, v_to) b;
      if v_err then v_sev := 'error'; end if;
      v_det := coalesce((select jsonb_agg(j.d) from jsonb_array_elements(v_det) with ordinality j(d, n) where j.n <= 50), '[]');

    elsif r.code = 'tax_territory' then
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, min(a.tax_code) as tax_code, sum(a.debit - a.credit) as amount
        from unnest(v_al) a join erp.tax_codes c on c.code = a.tax_code
        where c.tax_type <> v_type
        group by a.k, a.source
        having count(*) filter (where a.entry_id = a.k) > count(*) filter (where a.entry_id <> a.k)  -- sin anular
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'controlled' then
      -- Manuales sin anular que tocan una cuenta controlada; no cuentan los vinculados a un pago (ya están conciliados)
      -- v0.52.2: en bloque (antes, erp.entry_controlled_lines asiento por asiento: 20 s con muchos asientos manuales).
      -- Las reglas de las cuentas de la empresa, en un mapa { cuenta: { modules, side } } (una búsqueda por cuenta), y
      -- cada asiento se queda con su primera línea (por su orden) que toca una cuenta controlada por el lado que controla.
      select coalesce(jsonb_object_agg(d.account_no, jsonb_build_object('modules', to_jsonb(x.modules), 'side', x.side)), '{}')
      into v_rules
      from (select g.account_no from erp.gl_accounts g where g.company_id = p_company) d
      cross join lateral erp.control_rule_for(d.account_no) x
      where x.account_prefix is not null and cardinality(x.modules) > 0;

      with m as (
        select distinct a.entry_id, a.entry_no, a.posting_date
        from unnest(v_al) a
        where a.source = 'manual' and a.entry_id = a.k
      ), hit as (
        select distinct on (m.entry_id) m.entry_id, m.entry_no, m.posting_date, g.account_no,
               v_rules -> g.account_no -> 'modules' as modules
        from m
        join erp.journal_lines l on l.entry_id = m.entry_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        where v_rules ? g.account_no
          and (v_rules -> g.account_no ->> 'side' = 'both'
               or (v_rules -> g.account_no ->> 'side' = 'debit'  and coalesce(l.debit, 0) > 0)
               or (v_rules -> g.account_no ->> 'side' = 'credit' and coalesce(l.credit, 0) > 0))
          and not exists (select 1 from erp.journal_entries x
                          where x.reversal_of = m.entry_id and x.status = 'posted' and x.posting_date <= v_to)
          and not exists (select 1 from erp.payments py where py.entry_id = m.entry_id and py.linked and py.cancelled_on is null)
        order by m.entry_id, l.line_no
      ), n as (
        select hit.*, row_number() over (order by hit.posting_date, hit.entry_no) as rn from hit
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'account_no', n.account_no, 'modules', n.modules)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'assets_ledger' then
      -- v0.35.0 · cada cuenta de inmovilizado (coste de los activos en uso) y de amortización acumulada (lo amortizado)
      --   frente a su saldo contable a la fecha (sin terrenos 210 / 220, que no tienen ficha amortizable)
      with f as (
        select a.asset_account_id as acc, sum(a.cost) as book from erp.fixed_assets a
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to) and a.acquisition_date <= v_to
        group by 1
        union all
        select a.depreciation_account_id, -sum(d.amount) from erp.fixed_assets a
        join erp.asset_depreciations d on d.asset_id = a.id and d.period_end <= v_to
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
        union all
        -- v0.37.0 · el deterioro (29x) frente al deterioro neto de las fichas
        select (select jl.gl_account_id from erp.journal_lines jl join erp.gl_accounts g2 on g2.id = jl.gl_account_id
                where jl.entry_id = ev.entry_id and g2.account_no like '29%' limit 1),
               -sum(case ev.kind when 'impairment' then ev.amount else -ev.amount end)
        from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
        where ev.company_id = p_company and ev.kind in ('impairment', 'reversal') and ev.event_date <= v_to
          and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
      ), l as (
        -- saldo acumulado a la fecha: todos los ejercicios, sin los asientos de cierre ni las aperturas del propio ERP
        -- (repetirían saldos); una apertura IMPORTADA sí cuenta
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (left(g.account_no, 2) in ('20', '21', '22', '28') or left(g.account_no, 3) in ('290', '291', '292'))
          and left(g.account_no, 3) not in ('210', '220')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'assets_pending' then
      -- v0.35.0 · activos con amortización pendiente hasta el último fin de mes de la fecha de corte
      -- (último fin de mes: la propia fecha si es fin de mes; si no, el del mes anterior)
      with c as (select (date_trunc('month', v_to + 1) - interval '1 day')::date as cut),
      p as (
        select a.id, a.code, a.name, a.start_date,
               erp.asset_depr_at(a.id, c.cut) - erp.asset_posted(a.id) as pending,
               (select max(d.period_end) from erp.asset_depreciations d where d.asset_id = a.id) as last_period
        from erp.fixed_assets a cross join c
        where a.company_id = p_company and a.status = 'active'
      ), n as (select p.*, row_number() over (order by p.code) as rn from p where p.pending > 0)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('asset_id', n.id, 'code', n.code, 'name', n.name, 'amount', n.pending,
                                                   'last_period', n.last_period) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'adjustments_ledger' then
      -- v0.36.0 · 480 / 485 / 4009 / 4309 frente a las periodificaciones vivas y 490 frente a los deterioros vivos, a la fecha
      --   (viva: contabilizada hasta la fecha y aún sin revertir, aplicar ni anular a esa fecha)
      with f as (
        select a.balance_account_id as acc,
               sum(case when a.kind in ('prepaid_expense', 'accrued_income') then a.amount else -a.amount end) as book
        from erp.accruals a
        where a.company_id = p_company and a.cutoff_date <= v_to
          and (a.reversal_date is null or a.reversal_date > v_to)
          and (a.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = a.cancel_entry_id) > v_to)
        group by 1
        union all
        select (select g.id from erp.gl_accounts g join erp.journal_lines jl on jl.gl_account_id = g.id
                where jl.entry_id = i.entry_id and g.account_no like '490%' limit 1), -sum(i.amount)
        from erp.receivable_impairments i
        where i.company_id = p_company and i.impair_date <= v_to
          and (i.end_date is null or i.end_date > v_to)
          and (i.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = i.cancel_entry_id) > v_to)
        group by 1
        union all
        -- 0134 · v0.95.0: lo pendiente de certificar de cada contrato (ingreso apuntado − certificado + lo que ya está en el pasivo)
        select k.asset_account_id, coalesce(cm.income, 0) + greatest(-coalesce(cm.balance, 0), 0)
               - coalesce((select sum(il.amount * il.sign) from erp.invoices ci join erp.invoice_lines il on il.invoice_id = ci.id and il.gl_account_id = k.asset_account_id
                           where ci.contract_id = k.id and ci.invoice_type = 'sale' and ci.posting_date <= v_to), 0)
        from erp.contracts k left join lateral (select m.income, m.balance from erp.contract_months m where m.contract_id = k.id
          and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 <= v_to order by m.year desc, m.month desc limit 1) cm on true
        where k.company_id = p_company
        union all
        -- 0137 · v0.98.0: lo corregido de otro año en esas cuentas, menos lo ya imputado
        select pa.account_id, pa.gross - sign(pa.gross) * coalesce((select sum(r2.amount) from erp.prior_period_releases r2 join erp.journal_entries e2 on e2.id = r2.entry_id
               where r2.adjustment_id = pa.id and e2.posting_date <= v_to), 0)
        from erp.prior_period_adjustments pa join erp.gl_accounts pg on pg.id = pa.account_id
        where pa.company_id = p_company and pa.status = 'active' and pa.adjustment_date <= v_to and pg.account_no ~ '^(480|485|4009|4309|490)'
        union all
        -- 0135 · v0.96.0: el trabajo hecho y sin facturar de cada trabajo por horas (lo apuntado − lo que ya salió en sus facturas)
        select sj.asset_account_id,
               coalesce((select sum(jm.move) from erp.job_months jm where jm.job_id = sj.id and (make_date(jm.year, jm.month, 1) + interval '1 month')::date - 1 <= v_to), 0)
               - coalesce((select sum(jb.wip_amount) from erp.job_bills jb where jb.job_id = sj.id and jb.bill_date <= v_to), 0)
        from erp.service_jobs sj where sj.company_id = p_company and sj.kind = 'hourly'
      ), l as (
        -- saldo acumulado a la fecha (todos los ejercicios, sin cierres ni aperturas del propio ERP), como assets_ledger
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (g.account_no like '480%' or g.account_no like '485%' or g.account_no like '4009%'
               or g.account_no like '4309%' or g.account_no like '490%')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'accruals_unreversed' then
      -- v0.36.0 · periodificaciones de un ejercicio anterior que siguen sin revertir en este
      with fy as (select f.starting_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select a.id, a.code, a.description, a.cutoff_date, a.amount, row_number() over (order by a.code) as rn
        from erp.accruals a cross join fy
        where a.company_id = p_company and a.status = 'active' and a.cutoff_date < fy.starting_date and fy.starting_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('accrual_id', n.id, 'code', n.code, 'name', n.description,
                                                   'cutoff_date', n.cutoff_date, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code in ('provisions_ledger', 'inventory_ledger', 'payroll_ledger', 'financing_ledger', 'grants_ledger', 'advances_ledger') then
      -- v0.37.0 · las cuentas de provisiones (141 / 142 / 5292 / 5293 / 499) y de existencias (30-36 / 39) frente a lo
      --   que han contabilizado sus módulos: la diferencia es un asiento manual o un saldo importado sin su ficha
      with lm as (
        select g.id as acc, sum(jl.debit - jl.credit) as amount,
               bool_or(exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
                       or exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id and ic.status = 'posted')
                       -- v0.38.0: la nómina y sus pagos
                       or exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))
                       -- v0.43.0: los préstamos y el leasing (también la factura de la cuota)
                       or exists (select 1 from erp.loan_events le where le.entry_id = e.id and le.status = 'posted')
                       -- v0.44.0: las subvenciones, y la regularización de los grupos 8 y 9 contra la 130 del cierre
                       or exists (select 1 from erp.grant_events ge where ge.entry_id = e.id and ge.status = 'posted')
                       or e.entry_type = 'closing_pl'
                       -- v0.62.0: las facturas de anticipo y las que lo descuentan (438 / 407)
                       or exists (select 1 from erp.invoices iv where iv.entry_id = e.id
                                  and (iv.is_advance or exists (select 1 from erp.invoice_lines il
                                                                where il.invoice_id = iv.id and il.advance_invoice_id is not null)))
                       -- v0.93.0: los depósitos de las estancias (cobro, aplicación en la factura y no-show)
                       or exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id))
                       or exists (select 1 from erp.stays st join erp.payments sp on sp.id = st.applied_payment_id where sp.entry_id = e.id)
                       -- v0.94.0: la factura de salida que descuenta un depósito, las devoluciones y su ajuste de fin de mes
                       or exists (select 1 from erp.stays st join erp.invoices si on si.id = st.invoice_id where si.entry_id = e.id and st.deposit > 0)
                       or exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))
                       or exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))
                       or exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))
                       -- v0.98.0: el cambio de método del almacén (31) y las correcciones de otro año
                       or exists (select 1 from erp.prior_period_adjustments pa where pa.entry_id in (e.id, e.reversal_of))
                       -- v0.95.0: el grado de avance de los contratos (4999 y 4994)
                       or exists (select 1 from erp.contract_months cm where e.id = any (cm.entry_ids))) as module
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and case r.code when 'provisions_ledger' then g.account_no ~ '^(141|142|5292|5293|499)'
                          when 'payroll_ledger' then g.account_no ~ '^(465|476)'   -- v0.38.0
                          when 'financing_ledger' then g.account_no ~ '^(170|171|174|520|521|524|527|528)'   -- v0.43.0
                          when 'grants_ledger' then g.account_no ~ '^(13[0-2]|172|522|4708|8|9)'   -- v0.44.0
                          when 'advances_ledger' then g.account_no ~ '^(407|438|239|209)'   -- v0.62.0 · 0105: AF-51
                          else g.account_no ~ '^3[0-6]|^39' end
          -- un movimiento anulado y su contraasiento se compensan: ninguno de los dos cuenta como del módulo
          and not (e.reversal_of is not null or e.reversed_by is not null)
        group by g.id, e.id
      ), x as (
        select acc, coalesce(sum(amount) filter (where module), 0) as book, sum(amount) as ledger from lm group by acc
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'provisions_review' then
      -- v0.37.0 · al cierre, provisiones vivas sin revisar en el ejercicio (NRV 15.ª: se revisan en cada cierre)
      with fy as (select f.starting_date, f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select pv.id, pv.code, pv.description, erp.provision_balance(pv.id) as balance,
               (select max(m.movement_date) from erp.provision_movements m where m.provision_id = pv.id) as last_date,
               row_number() over (order by pv.code) as rn
        from erp.provisions pv cross join fy
        where pv.company_id = p_company and pv.status = 'active' and v_to >= fy.ending_date
          and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date < fy.starting_date)
          and not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                          and m.movement_date between fy.starting_date and fy.ending_date)
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('provision_id', n.id, 'code', n.code, 'name', n.description,
                                                   'amount', n.balance, 'last_date', n.last_date) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bank_reconciliation' then
      -- 0105 · K5: un banco con movimientos en los dos últimos meses y sin conciliación cerrada en ese tiempo
      with n as (
        select g.account_no, g.name,
               (select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed') as last_rec,
               row_number() over (order by g.account_no) as rn
        from erp.cash_accounts ca join erp.gl_accounts g on g.id = ca.gl_account_id
        where ca.company_id = p_company and ca.kind = 'bank' and ca.active
          and exists (select 1 from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
                      where jl.gl_account_id = g.id and e.status = 'posted' and e.posting_date between v_to - 60 and v_to
                        and e.entry_type not in ('closing', 'closing_pl'))
          and coalesce((select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed'),
                       '-infinity'::date) < v_to - 60
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'last_date', n.last_rec)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bills_overdue' then
      -- 0107 · efectos vencidos (a la fecha) que siguen en cartera, en el banco, descontados o cedidos
      with n as (
        select b.bill_no, b.instrument, b.status, b.due_date, b.amount, bp.name as partner_name,
               row_number() over (order by b.due_date, b.bill_no) as rn
        from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
        where b.company_id = p_company and b.status in ('portfolio', 'collection', 'discounted', 'factored')
          and b.due_date < v_to and b.issue_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('bill_no', n.bill_no, 'instrument', n.instrument, 'status', n.status,
                                                   'due_date', n.due_date, 'partner_name', n.partner_name, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'impairments_collected' then
      -- v0.36.0 · deterioro individual vivo de una factura que ya no tiene nada pendiente (cobrada o rectificada)
      with n as (
        select i.id, i.code, i.amount, o.invoice_no, o.partner_name, row_number() over (order by i.code) as rn
        from erp.receivable_impairments i
        join erp.open_items(p_company, v_to) o on o.invoice_id = i.invoice_id
        where i.company_id = p_company and i.method = 'individual' and i.status = 'active' and i.impair_date <= v_to
          and o.pending <= 0
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('impairment_id', n.id, 'code', n.code, 'invoice_no', n.invoice_no,
                                                   'partner_name', n.partner_name, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;
    end if;

    code := r.code; sort := r.sort; area := r.area;
    status := case when coalesce(v_ledger, 0) = coalesce(v_book, 0) and v_items = 0 then 'ok' else v_sev end;
    title := r.title; title_en := r.title_en; why := r.why; why_en := r.why_en; fix := r.fix; fix_en := r.fix_en;
    screen := r.screen; book := v_book; ledger := v_ledger;
    difference := case when v_book is null then null else v_ledger - v_book end;
    items := v_items; details := v_det;
    return next;
  end loop;
end $function$
;


-- ---------------------------------------------------------------------
-- 8) El caso «Salsas Laurisilva»: cierra 2026 y sigue en 2027 (pasos 56 a 64)
-- ---------------------------------------------------------------------
alter table erp.case_steps drop constraint if exists case_steps_phase_check;
alter table erp.case_steps add constraint case_steps_phase_check check (phase in ('year', 'closing', 'after'));
alter table erp.memory_notes drop constraint if exists memory_notes_note_key_check;
alter table erp.memory_notes add constraint memory_notes_note_key_check check (note_key in ('activity', 'basis', 'comparatives', 'result', 'policies',
  'fixed_assets', 'fin_assets', 'fin_liabilities', 'equity', 'tax', 'income', 'grants', 'subsequent', 'related', 'other', 'payment_period'));

-- Por tandas, para no pasar del tiempo de una llamada web. Completo: 4. Hasta el cierre: solo la primera (diciembre).
create or replace function erp.fin4_case_start(e uuid, p_mode text)
returns void language plpgsql security definer set search_path = erp, public as $$
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if (select case_key from erp.companies where id = e) is distinct from 'salsas_laurisilva' then raise exception 'This company has no case being loaded'; end if;
  insert into erp.case_loads (company_id, case_key, mode, next_month, last_month)
  values (e, 'salsas_laurisilva', p_mode, 1, case p_mode when 'full' then 4 else 1 end)
  on conflict (company_id) do nothing;
end $$;

create or replace function erp.fin4_case_stage(e uuid, p_stage int, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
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
    -- 57. Lo que ajusta: el concurso del cliente que más debía · 58. Lo que solo se cuenta: el incendio
    select i.partner_id into v from erp.open_items(e, '2026-12-31') i where i.invoice_type = 'sale' group by i.partner_id order by sum(i.pending) desc limit 1;
    perform erp.register_subsequent_event(jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-02-15', 'kind', 'adjusts',
      'description', 'El cliente que más debía entra en concurso de acreedores', 'partner_id', v,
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
end $$;

insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 56, 'year', '28 de diciembre', '28 December', 'Un seguro pagado por adelantado (y un error)', 'Insurance paid in advance (and a mistake)',
 '625 a 572 · 2.400,00',
 'Se paga el seguro de todo 2027: 2.400 €. Se apunta entero como gasto de 2026, y está mal: aún no se ha gastado nada. Nadie se da cuenta hasta abril de 2027 (paso 64). Unos días antes, el 15, se cobra una factura de la tienda gourmet (11.235 €): sin ese cobro, el banco no llegaba.',
 'The insurance for the whole of 2027 is paid: €2,400. It is recorded in full as a 2026 expense, and that is wrong: nothing has been used yet. Nobody notices until April 2027 (step 64). A few days earlier, on the 15th, an invoice from the gourmet shop is collected (€11,235): without it, the bank balance was not enough.', 'entry', null),
('salsas_laurisilva', 57, 'closing', '15 de febrero de 2027', '15 February 2027', 'Un cliente quiebra después del cierre: ajusta', 'A customer goes bankrupt after year end: it adjusts',
 '694 a 490 · 174.388,60 (con fecha 31-12-2026)',
 'Supermercados Ficticios Isleños entra en concurso el 15 de febrero. Era el cliente que más debía: 174.388,60 €. ¿Ya existía el 31-12? Sí: la deuda estaba ahí y el cliente ya no podía pagarla. Como las cuentas de 2026 aún no están formuladas, el deterioro va a 2026.',
 'Supermercados Ficticios Isleños files for bankruptcy on 15 February. It was the customer that owed the most: €174,388.60. Did it already exist at 31 December? Yes: the debt was there and the customer could no longer pay it. As the 2026 accounts are not formulated yet, the impairment goes to 2026.', 'subsequent', 'sub_adjusts'),
('salsas_laurisilva', 58, 'closing', '10 de marzo de 2027', '10 March 2027', 'Un incendio después del cierre: solo se cuenta', 'A fire after year end: it is only disclosed',
 'Sin asiento · 15.000,00 en la memoria',
 'Arde el almacén de envases. Daños estimados: 15.000 €. ¿Ya existía el 31-12? No: ese día el almacén estaba bien. Las cifras de 2026 no cambian. Se explica en la memoria, para que quien la lea lo sepa.',
 'The packaging warehouse burns. Estimated damage: €15,000. Did it already exist at 31 December? No: that day the warehouse was fine. The 2026 figures do not change. It is explained in the notes, so that the reader knows.', 'subsequent', 'sub_disclosure'),
('salsas_laurisilva', 59, 'closing', '31 de diciembre', '31 December', 'El impuesto y el cierre de 2026', 'The tax and the closing of 2026',
 '6 y 7 a 129 · −121.575,06',
 'Se liquida el IGIC de los cuatro trimestres, se calcula el Impuesto sobre Sociedades y se cierra el año. Con el cliente perdido, 2026 acaba en pérdidas: −121.575,06 €. No se paga impuesto y Hacienda devuelve los 22,80 € retenidos en un dividendo.',
 'The IGIC of the four quarters is settled, the corporate tax is worked out and the year is closed. With the lost customer, 2026 ends in a loss: −€121,575.06. No tax is paid and the tax office returns the €22.80 withheld on a dividend.', 'closing', 'close'),
('salsas_laurisilva', 60, 'closing', '31 de marzo de 2027', '31 March 2027', 'Se formulan las cuentas de 2026', 'The 2026 accounts are formulated',
 'Sin asiento',
 'Los administradores firman las cuentas. Es el último día: hay tres meses desde el cierre (art. 253 LSC). Desde aquí, el ERP ya no deja añadir hechos posteriores a 2026.',
 'The directors sign the accounts. It is the last day: there are three months from year end (art. 253 LSC). From here on, the ERP no longer lets you add subsequent events to 2026.', 'subsequent', 'formulated'),
('salsas_laurisilva', 61, 'after', '1 de enero de 2027', '1 January 2027', 'El molino durará menos: se cambia de aquí en adelante', 'The mill will last less: it changes from now on',
 '681 a 2813 · 720,00 al mes (antes, 400,00)',
 'El molino costó 48.000 € y se calculó para 10 años. Se desgasta más: durará 6 en total. No era un error, es una estimación mejor. Quedan 43.200 € y 5 años: 8.640 al año, 720 al mes. Lo amortizado en 2026 (4.800 €) no se toca.',
 'The mill cost €48,000 and was planned for 10 years. It wears out faster: it will last 6 in total. It was not a mistake, it is a better estimate. €43,200 and 5 years are left: 8,640 a year, 720 a month. What was depreciated in 2026 (€4,800) is not touched.', 'adjustments', 'estimate'),
('salsas_laurisilva', 62, 'after', '1 de enero de 2027', '1 January 2027', 'Otra forma de valorar el aceite: a reservas', 'Another way to value the oil: to reserves',
 '310 a 113 y 4752 · 29,14',
 'El aceite se valoraba a precio medio y se pasa a FIFO. Es un cambio de criterio: se calcula como si siempre hubiera sido así. A precio medio había 1.347,86 €; con FIFO, 1.377,00. Los 29,14 de más van a reservas (21,85) y al impuesto (7,29). La PyG de 2027 no se entera.',
 'The oil was valued at average cost and moves to FIFO. It is a change of accounting policy: it is worked out as if it had always been so. At average cost there were €1,347.86; with FIFO, 1,377.00. The extra 29.14 goes to reserves (21.85) and to tax (7.29). The 2027 income statement does not notice.', 'adjustments', 'method_change'),
('salsas_laurisilva', 63, 'after', '5 de febrero de 2027', '5 February 2027', 'Comprar a la empresa del socio, a precio de mercado', 'Buying from the shareholder''s company, at market price',
 '601, 113 y 472 a 400 · 6.420,00',
 'Se compran 1.000 kg de pimienta a Finca El Socio, S.L. (ficticia), del socio mayoritario. Cobra 6.000 € y en el mercado vale 5.000. El gasto es 5.000. Los otros 1.000 no son pimienta: son un reparto al socio, y salen de reservas. El IGIC va sobre los 6.000 pactados (criterio pendiente de validar).',
 '1,000 kg of pepper are bought from Finca El Socio, S.L. (fictitious), owned by the majority shareholder. It charges €6,000 and the market price is 5,000. The expense is 5,000. The other 1,000 are not pepper: they are a distribution to the shareholder, and come out of reserves. The IGIC is worked out on the agreed 6,000 (criterion pending validation).', 'invoices', 'related_op'),
('salsas_laurisilva', 64, 'after', '20 de abril de 2027', '20 April 2027', 'Se descubre el error del seguro: a reservas', 'The insurance mistake is found: to reserves',
 '480 a 113 y 4752 · 2.400,00 · después, 625 a 480 · 200,00 al mes',
 'El seguro de 2027 estaba entero en 2026. 2026 ya está cerrado: no se reabre. Se corrige contra reservas (1.800) y el impuesto (600). Los 2.400 vuelven a ser un gasto anticipado, y cada mes de 2027 se lleva sus 200. Equivocarse no cambia la PyG de este año. Ojo: 2026 acabó en pérdidas, así que en la realidad esos 600 no se pagarían.',
 'The 2027 insurance was entirely in 2026. 2026 is already closed: it is not reopened. It is corrected against reserves (1,800) and tax (600). The 2,400 become a prepaid expense again, and each month of 2027 takes its 200. A mistake does not change this year''s income statement. Note: 2026 ended in a loss, so in real life those 600 would not be paid.', 'adjustments', 'prior_error')
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

update erp.cases set
  description = description || ' Y cierra 2026 y sigue en 2027: un cliente que quiebra después del cierre, un error de otro año y una compra a la empresa del socio.',
  description_en = description_en || ' And it closes 2026 and goes on into 2027: a customer that goes bankrupt after year end, a mistake from another year and a purchase from the shareholder''s company.'
where key = 'salsas_laurisilva' and description not like '%quiebra después del cierre%';

-- ---------------------------------------------------------------------
-- 9) Permisos
-- ---------------------------------------------------------------------
-- Los núcleos, solo por dentro
revoke all on function erp.prior_adjust_core(jsonb, jsonb), erp.prior_adjust_json(uuid), erp.formulation_limit(uuid, int), erp.fin4_case_stage(uuid, int, text) from public, anon, authenticated;
revoke all on function erp.fin4_case_start(uuid, text) from public, anon;
grant execute on function erp.fin4_case_start(uuid, text) to authenticated;
revoke all on function erp.prior_tax_effect(numeric, numeric), erp.prior_period_adjustment(jsonb), erp.prior_period_release(uuid, date),
  erp.inventory_method_preview(uuid, date, text, numeric), erp.inventory_method_change(uuid, date, text, text, numeric), erp.undo_prior_period_adjustment(uuid),
  erp.estimate_change_preview(jsonb), erp.estimate_change(jsonb), erp.undo_estimate_change(uuid), erp.formulate_accounts(uuid, int, date),
  erp.register_subsequent_event(jsonb), erp.undo_subsequent_event(uuid), erp.subsequent_events_overview(uuid, int), erp.save_related_party(jsonb),
  erp.related_invoice_payload(jsonb), erp.related_account(uuid), erp.related_register(uuid, jsonb), erp.related_party_summary(uuid, int), erp.restatements_overview(uuid)
  from public, anon;
grant execute on function erp.prior_tax_effect(numeric, numeric), erp.prior_period_adjustment(jsonb), erp.prior_period_release(uuid, date),
  erp.inventory_method_preview(uuid, date, text, numeric), erp.inventory_method_change(uuid, date, text, text, numeric), erp.undo_prior_period_adjustment(uuid),
  erp.estimate_change_preview(jsonb), erp.estimate_change(jsonb), erp.undo_estimate_change(uuid), erp.formulate_accounts(uuid, int, date),
  erp.register_subsequent_event(jsonb), erp.undo_subsequent_event(uuid), erp.subsequent_events_overview(uuid, int), erp.save_related_party(jsonb),
  erp.related_invoice_payload(jsonb), erp.related_account(uuid), erp.related_register(uuid, jsonb), erp.related_party_summary(uuid, int), erp.restatements_overview(uuid)
  to authenticated;
