-- =====================================================================
-- 0134 · v0.95.0 · CASO 4 DE 5: una constructora (ADR 0106)
-- ---------------------------------------------------------------------
-- Diseño v0.95.0 (21-12-2026). Tres piezas que sirven a cualquier contrato largo, no solo a una obra:
--   K1 · Contratos con ingreso por grado de avance (erp.contracts, erp.contract_month_end, erp.contract_revise). A fin de mes:
--        avance = coste incurrido ÷ coste previsto; el ingreso (705) es el precio por el avance. Lo hecho y sin facturar va a la
--        4309; lo facturado de más, a la 4999. Si el contrato va a perder dinero, la pérdida que falta se provisiona entera
--        (6954 a 4994) y se devuelve (4994 a 79544) según se avanza.
--   K2 · Retención de garantía en facturas y compras: una parte de la base se queda en su propia subcuenta (4305x o 4306x del
--        cliente, 4005x o 4006x del proveedor) hasta que acaba la garantía (erp.release_retention). El impuesto, sobre la
--        factura entera. Y la venta con inversión del sujeto pasivo (código IGIC_ISP_V), sin cuota y con su mención.
--   K3 · Ficha del sector, plantilla de constructora (erp.construction_kpis, desde erp.sector_kpis).
-- El coste de cada contrato es el de su departamento (v0.93.0): una subcuenta de gasto por obra.
-- Criterios del diseño, todos PENDIENTES DE VALIDAR por Diosvely (AF-141, ADR 0106).
-- El caso «Construcciones Jable Oscuro, S. L. (ficticio)»: Gran Canaria, año 2026 (erp.construction_case_jable).
-- También: el número de cuenta de un tercero nuevo ya no salta detrás de la 4309 ni de las retenciones (erp.create_partner).
-- Pruebas: fase 118 (nueva) y fase 80 (parámetro p_contract). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
-- K1 · El contrato: precio cerrado, coste previsto y las cuentas donde se apunta
create table if not exists erp.contracts (
  id                    uuid primary key default gen_random_uuid(),
  company_id            uuid not null references erp.companies (id) on delete cascade,
  code                  text not null check (code ~ '^[0-9A-Z]{1,8}$'),
  name                  text not null check (length(btrim(name)) between 1 and 80),
  name_en               text,
  partner_id            uuid not null references erp.business_partners (id) on delete cascade,
  department_id         uuid not null references erp.departments (id) on delete cascade,   -- de aquí sale el coste
  price                 numeric(15, 2) not null check (price > 0),                          -- sin impuesto
  start_date            date not null,
  end_date              date not null,
  tax_code              text not null references erp.tax_codes (code),
  retention_pct         numeric(5, 2) not null default 0 check (retention_pct >= 0 and retention_pct < 100),
  warranty_months       int not null default 12 check (warranty_months between 0 and 240),   -- la retención vence al acabar la garantía
  certification_amount  numeric(15, 2) check (certification_amount > 0),                     -- lo que se certifica cada mes (orientativo)
  income_account_id     uuid not null references erp.gl_accounts (id) on delete cascade,     -- 705x
  asset_account_id      uuid not null references erp.gl_accounts (id) on delete cascade,     -- 4309x: hecho y sin facturar
  liability_account_id  uuid not null references erp.gl_accounts (id) on delete cascade,     -- 4999x: facturado de más
  provision_account_id  uuid not null references erp.gl_accounts (id) on delete cascade,     -- 4994x: contrato con pérdidas
  expense_account_id    uuid not null references erp.gl_accounts (id) on delete cascade,     -- dotación
  reversal_account_id   uuid not null references erp.gl_accounts (id) on delete cascade,     -- exceso
  status                text not null default 'open' check (status in ('open', 'closed')),
  closed_on             date,
  created_by            uuid default auth.uid(),
  created_at            timestamptz not null default now(),
  unique (company_id, code),
  unique (department_id),
  check (end_date >= start_date),
  check ((status = 'closed') = (closed_on is not null))
);
comment on table erp.contracts is 'Long contracts with income by percentage of completion: price, cost department and accounts (705, 4309, 4999, 4994)';

-- El coste previsto y su historia: el primero es el del presupuesto; cada revisión vale desde su fecha
create table if not exists erp.contract_revisions (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid not null references erp.companies (id) on delete cascade,
  contract_id     uuid not null references erp.contracts (id) on delete cascade,
  revision_date   date not null,
  estimated_cost  numeric(15, 2) not null check (estimated_cost > 0),
  created_by      uuid default auth.uid(),
  created_at      timestamptz not null default now(),
  unique (contract_id, revision_date)
);
comment on table erp.contract_revisions is 'Estimated total cost of a contract over time (the first one is the budget)';

-- Cada fin de mes calculado
create table if not exists erp.contract_months (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies (id) on delete cascade,
  contract_id      uuid not null references erp.contracts (id) on delete cascade,
  year             int not null,
  month            int not null check (month between 1 and 12),
  estimated_cost   numeric(15, 2) not null,
  cost             numeric(15, 2) not null,       -- acumulado
  income           numeric(15, 2) not null,       -- acumulado
  income_month     numeric(15, 2) not null,
  certified        numeric(15, 2) not null,       -- acumulado
  balance          numeric(15, 2) not null,       -- ingreso − certificado: > 0, pendiente de certificar; < 0, facturado de más
  provision        numeric(15, 2) not null check (provision >= 0),
  provision_move   numeric(15, 2) not null,       -- > 0 dotación; < 0 reversión
  entry_ids        uuid[] not null default '{}',
  updated_at       timestamptz not null default now(),
  unique (contract_id, year, month)
);
comment on table erp.contract_months is 'Month-end of each contract: cumulative cost, income and certified, balance with the customer and onerous-contract provision';

-- K2 · La retención de garantía de una factura
alter table erp.invoices add column if not exists contract_id uuid references erp.contracts (id) on delete cascade;
alter table erp.invoices add column if not exists retention_pct numeric(5, 2) check (retention_pct > 0 and retention_pct < 100);
alter table erp.invoices add column if not exists retention_amount numeric(15, 2) not null default 0;   -- con signo: negativa en una rectificativa
alter table erp.invoices add column if not exists retention_due_date date;

-- Las subcuentas de retención de cada tercero: a corto y a largo plazo
create table if not exists erp.retention_accounts (
  company_id  uuid not null references erp.companies (id) on delete cascade,
  partner_id  uuid not null references erp.business_partners (id) on delete cascade,
  is_long     boolean not null,
  account_id  uuid not null references erp.gl_accounts (id) on delete cascade,
  primary key (partner_id, is_long)
);
comment on table erp.retention_accounts is 'Guarantee retention subaccounts of each partner (short and long term)';

create table if not exists erp.retentions (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  side         text not null check (side in ('sale', 'purchase')),   -- la del cliente · la del proveedor
  partner_id   uuid not null references erp.business_partners (id) on delete cascade,
  contract_id  uuid references erp.contracts (id) on delete cascade,
  invoice_id   uuid not null unique references erp.invoices (id) on delete cascade,
  posting_date date not null,
  due_date     date not null,                     -- fin de la garantía
  amount       numeric(15, 2) not null,           -- negativa en una rectificativa
  released     numeric(15, 2) not null default 0,
  is_long      boolean not null,                  -- en qué subcuenta está ahora
  created_at   timestamptz not null default now(),
  check (abs(released) <= abs(amount) and released * amount >= 0)
);
comment on table erp.retentions is 'Guarantee retention of each invoice: amount, due date and what has been released';

create table if not exists erp.retention_moves (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  kind         text not null check (kind in ('release', 'reclass')),   -- cobro o pago · paso de largo a corto plazo
  side         text check (side in ('sale', 'purchase')),
  partner_id   uuid references erp.business_partners (id) on delete cascade,
  contract_id  uuid references erp.contracts (id) on delete cascade,
  move_date    date not null,
  amount       numeric(15, 2) not null check (amount > 0),
  entry_id     uuid not null references erp.journal_entries (id) on delete cascade,
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now()
);
comment on table erp.retention_moves is 'Releases (collection or payment) and long-to-short reclassifications of guarantee retentions';

-- K3 · la plantilla de constructora
do $$ declare c text; begin
  for c in select conname from pg_constraint where conrelid = 'erp.business_facts'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%template%' loop
    execute format('alter table erp.business_facts drop constraint %I', c);
  end loop;
  alter table erp.business_facts add constraint business_facts_template_check check (template in ('retail', 'hotel', 'online', 'construction'));
end $$;

create index if not exists contracts_partner_idx on erp.contracts (partner_id);
create index if not exists contracts_tax_idx on erp.contracts (tax_code);
create index if not exists contracts_income_idx on erp.contracts (income_account_id);
create index if not exists contracts_asset_idx on erp.contracts (asset_account_id);
create index if not exists contracts_liability_idx on erp.contracts (liability_account_id);
create index if not exists contracts_provision_idx on erp.contracts (provision_account_id);
create index if not exists contracts_expense_idx on erp.contracts (expense_account_id);
create index if not exists contracts_reversal_idx on erp.contracts (reversal_account_id);
create index if not exists contract_revisions_company_idx on erp.contract_revisions (company_id);
create index if not exists contract_months_company_idx on erp.contract_months (company_id, year, month);
create index if not exists invoices_contract_idx on erp.invoices (contract_id) where contract_id is not null;
create index if not exists retention_accounts_company_idx on erp.retention_accounts (company_id);
create index if not exists retention_accounts_account_idx on erp.retention_accounts (account_id);
create index if not exists retentions_company_idx on erp.retentions (company_id, side, due_date);
create index if not exists retentions_partner_idx on erp.retentions (partner_id);
create index if not exists retentions_contract_idx on erp.retentions (contract_id);
create index if not exists retention_moves_company_idx on erp.retention_moves (company_id, move_date);
create index if not exists retention_moves_partner_idx on erp.retention_moves (partner_id);
create index if not exists retention_moves_contract_idx on erp.retention_moves (contract_id);
create index if not exists retention_moves_entry_idx on erp.retention_moves (entry_id);

do $$ declare t text; begin
  foreach t in array array['contracts', 'contract_revisions', 'contract_months', 'retention_accounts', 'retentions', 'retention_moves'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- La venta con inversión del sujeto pasivo: sin cuota; la declara el cliente (Ley 20/1991, art. 19.1.2.º; en obras, letra h).
-- No la crea la configuración general de impuestos: se activa al dar de alta el primer contrato que la usa.
insert into erp.tax_codes (code, tax_type, rate_category, rate_pct, valid_from, description, description_en, exemption_key)
values ('IGIC_ISP_V', 'IGIC', 'reverse_charge_sale', 0, '2012-07-01',
        'Venta con inversión del sujeto pasivo: el IGIC lo declara el cliente (obras para empresas…)',
        'Sale under the reverse charge: the customer declares the IGIC (construction work for businesses…)', 'S2')
on conflict (code) do update set rate_category = excluded.rate_category, rate_pct = excluded.rate_pct, description = excluded.description,
  description_en = excluded.description_en, exemption_key = excluded.exemption_key;

-- ---------------------------------------------------------------------
-- 2) El cálculo (funciones puras; Vitest comprueba lo mismo en src/contracts.js)
-- ---------------------------------------------------------------------
-- Avance, en %: coste incurrido ÷ coste previsto
create or replace function erp.contract_progress(p_cost numeric, p_estimated numeric)
returns numeric language sql immutable as $$ select case when p_estimated > 0 then round(least(p_cost / p_estimated, 1) * 100, 2) end $$;
-- Ingreso acumulado: el precio por el avance (sin redondear el avance)
create or replace function erp.contract_income(p_price numeric, p_cost numeric, p_estimated numeric)
returns numeric language sql immutable as $$ select case when p_estimated > 0 then round(p_price * least(p_cost / p_estimated, 1), 2) end $$;
-- Contrato con pérdidas: la pérdida total prevista menos la que ya está en los resultados (coste − ingreso)
create or replace function erp.contract_provision(p_price numeric, p_estimated numeric, p_cost numeric, p_income numeric)
returns numeric language sql immutable as $$ select case when p_estimated > p_price then greatest(p_estimated - p_price - (p_cost - p_income), 0) else 0 end $$;
revoke all on function erp.contract_progress(numeric, numeric), erp.contract_income(numeric, numeric, numeric),
  erp.contract_provision(numeric, numeric, numeric, numeric) from public, anon;
grant execute on function erp.contract_progress(numeric, numeric), erp.contract_income(numeric, numeric, numeric),
  erp.contract_provision(numeric, numeric, numeric, numeric) to authenticated;

-- Las cuentas de la provisión por contrato oneroso (PGC, quinta parte): 6954 al dotar y 79544 al devolver, contra la 4994 (interna)
create or replace function erp.onerous_prefix(p_kind text)
returns text language sql immutable as $$ select case p_kind when 'expense' then '6954' when 'reversal' then '79544' else '4994' end $$;
revoke all on function erp.onerous_prefix(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) K1 · Contratos
-- ---------------------------------------------------------------------
-- Los códigos de impuesto sin cuota que se activan solo cuando hacen falta (interna)
create or replace function erp.enable_reverse_charge_sale(p_company uuid)
returns void language sql security definer set search_path = erp, public as $$
  insert into erp.tax_setup (company_id, tax_code) select p_company, 'IGIC_ISP_V'
  where exists (select 1 from erp.companies c where c.id = p_company and c.tax_territory = 'canary_islands')
  on conflict do nothing;
$$;
revoke all on function erp.enable_reverse_charge_sale(uuid) from public, anon, authenticated;

-- Alta: { company_id, code, name, name_en, partner_id, price, estimated_cost, start_date, end_date, tax_code, retention_pct,
--         warranty_months, certification_amount, cost_accounts: ["601", "607", …] }
--   Crea el departamento del contrato, sus cuentas (705, 4309, 4999, 4994, 6954 y 79544) y una subcuenta de gasto por cada
--   grupo pedido. Con «id» cambia lo que no toca al cálculo: nombre, fecha de fin, retención, garantía y certificación prevista.
create or replace function erp.save_contract(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_id uuid := nullif(btrim(p->>'id'), '')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_name text := btrim(p->>'name');
  v_price numeric := nullif(btrim(p->>'price'), '')::numeric;
  v_cost numeric := nullif(btrim(p->>'estimated_cost'), '')::numeric;
  v_start date := nullif(btrim(p->>'start_date'), '')::date;
  v_end date := nullif(btrim(p->>'end_date'), '')::date;
  v_ret numeric := coalesce(nullif(btrim(p->>'retention_pct'), '')::numeric, 0);
  v_war int := coalesce(nullif(btrim(p->>'warranty_months'), '')::int, 12);
  v_cert numeric := nullif(btrim(p->>'certification_amount'), '')::numeric;
  v_partner erp.business_partners; tc erp.tax_codes; v erp.contracts; v_dept uuid; c text; v_acc uuid; v_label text; v_n int := 0;
  a_income uuid; a_asset uuid; a_liab uuid; a_prov uuid; a_exp uuid; a_rev uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the contract'; end if;
  if v_ret < 0 or v_ret >= 100 then raise exception 'The guarantee retention is a percentage from 0 to 99.99'; end if;
  if v_war not between 0 and 240 then raise exception 'The warranty lasts from 0 to 240 months'; end if;
  if v_cert is not null and v_cert <= 0 then raise exception 'The certification amount must be greater than zero'; end if;
  if v_start is null or v_end is null or v_end < v_start then raise exception 'Write the start and the end of the contract (the end cannot be earlier)'; end if;
  if v_id is not null then
    select * into v from erp.contracts where id = v_id and company_id = v_company for update;
    if not found then raise exception 'Contract not found (or no permission)'; end if;
    if v.status = 'closed' then raise exception 'Contract % is closed', v.code; end if;
    update erp.contracts set name = v_name, name_en = coalesce(nullif(btrim(p->>'name_en'), ''), name_en), end_date = greatest(v_end, v.start_date),
      retention_pct = v_ret, warranty_months = v_war, certification_amount = v_cert where id = v_id;
    return jsonb_build_object('id', v_id, 'code', v.code);
  end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Contract code: up to 8 letters or digits'; end if;
  if exists (select 1 from erp.contracts where company_id = v_company and code = v_code)
     or exists (select 1 from erp.departments where company_id = v_company and code = v_code) then
    raise exception 'Code % is already used by a contract or a department', v_code;
  end if;
  if v_price is null or v_price <= 0 then raise exception 'The price of the contract must be greater than zero'; end if;
  if v_cost is null or v_cost <= 0 then raise exception 'The estimated cost must be greater than zero'; end if;
  select * into v_partner from erp.business_partners where id = nullif(btrim(p->>'partner_id'), '')::uuid and company_id = v_company;
  if v_partner.id is null or v_partner.partner_type not in ('customer', 'debtor') then raise exception 'Choose the customer of the contract'; end if;
  select * into tc from erp.tax_codes where code = p->>'tax_code';
  if tc.code is null then raise exception 'Choose the tax code of the contract'; end if;
  if tc.rate_category = 'reverse_charge_sale' then perform erp.enable_reverse_charge_sale(v_company); end if;
  if not exists (select 1 from erp.tax_setup where company_id = v_company and tax_code = tc.code and not blocked) then
    raise exception 'Tax code % is not set up for this company (Taxes tab)', tc.code;
  end if;

  v_dept := (erp.save_department(jsonb_build_object('company_id', v_company, 'code', v_code, 'name', left(v_name, 60), 'name_en', p->>'name_en',
    'kind', 'operating', 'sort', (select coalesce(max(sort), 0) + 10 from erp.departments where company_id = v_company and kind = 'operating')))->>'id')::uuid;
  a_income := erp.retail_account(v_company, null, '705', left('Obra ejecutada · ' || v_name, 80));
  a_asset  := erp.retail_account(v_company, null, '4309', left('Pendiente de certificar · ' || v_name, 80));
  a_liab   := erp.retail_account(v_company, null, '4999', left('Facturado de más · ' || v_name, 80));
  a_prov   := erp.retail_account(v_company, null, erp.onerous_prefix('provision'), left('Provisión por contrato con pérdidas · ' || v_name, 80));
  a_exp    := erp.retail_account(v_company, null, erp.onerous_prefix('expense'), left('Dotación por contrato con pérdidas · ' || v_name, 80));
  a_rev    := erp.retail_account(v_company, null, erp.onerous_prefix('reversal'), left('Exceso de provisión por contrato con pérdidas · ' || v_name, 80));
  insert into erp.account_departments (company_id, gl_account_id, department_id)
  select v_company, x, v_dept from unnest(array[a_income, a_exp, a_rev]) x
  on conflict (company_id, gl_account_id) do update set department_id = excluded.department_id;

  insert into erp.contracts (company_id, code, name, name_en, partner_id, department_id, price, start_date, end_date, tax_code, retention_pct,
    warranty_months, certification_amount, income_account_id, asset_account_id, liability_account_id, provision_account_id, expense_account_id, reversal_account_id)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''), v_partner.id, v_dept, v_price, v_start, v_end, tc.code, v_ret,
    v_war, v_cert, a_income, a_asset, a_liab, a_prov, a_exp, a_rev) returning * into v;
  insert into erp.contract_revisions (company_id, contract_id, revision_date, estimated_cost) values (v_company, v.id, v_start, v_cost);

  -- una subcuenta de gasto por obra y por clase de coste, ya asignada a su departamento
  for c in select distinct btrim(x) from jsonb_array_elements_text(coalesce(p->'cost_accounts', '[]'::jsonb)) x order by 1 loop
    if c !~ '^6[0-9]{2}$' or c like '69%' then raise exception 'Cost accounts are 3-digit groups of expenses (601, 607, 640…): %', c; end if;
    v_label := coalesce((select g.name from erp.gl_accounts g where g.company_id = v_company and g.account_no = c), 'Gasto ' || c);
    v_acc := erp.retail_account(v_company, null, c, left(v_label || ' · ' || v_name, 80));
    insert into erp.account_departments (company_id, gl_account_id, department_id) values (v_company, v_acc, v_dept)
    on conflict (company_id, gl_account_id) do update set department_id = excluded.department_id;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('id', v.id, 'code', v.code, 'cost_accounts', v_n);
end $$;

-- Las cifras de cada contrato a fin de mes (interna): lo que debe haber y lo que ya está apuntado
create or replace function erp.contract_figures(p_company uuid, p_year int, p_month int)
returns table (contract_id uuid, estimated numeric, first_estimate numeric, cost_month numeric, cost numeric, income numeric, income_month numeric,
  certified_month numeric, certified numeric, balance numeric, provision numeric, provision_move numeric,
  posted_income numeric, posted_balance numeric, posted_provision numeric, posted_move numeric, done boolean, later boolean, to_post numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with d as (select make_date(p_year, p_month, 1) as d0, (make_date(p_year, p_month, 1) + interval '1 month')::date - 1 as d1),
  c as (select k.* from erp.contracts k, d where k.company_id = p_company and k.start_date <= d.d1 and (k.closed_on is null or k.closed_on >= d.d0)),
  x as (
    select c.id, c.price, c.asset_account_id,
      coalesce((select r.estimated_cost from erp.contract_revisions r where r.contract_id = c.id and r.revision_date <= d.d1 order by r.revision_date desc limit 1), 0) as est,
      (select r.estimated_cost from erp.contract_revisions r where r.contract_id = c.id order by r.revision_date limit 1) as est0,
      -- el coste incurrido: los gastos del departamento (sin las provisiones, 69x)
      cm.total as cost, cm.this as cost_m, ct.total as cert, ct.this as cert_m,
      -- el último mes calculado hasta este (si es este mismo, está hecho) y el anterior
      l as last, pr as prev
    from c cross join d
    cross join lateral (select coalesce(sum(jl.debit - jl.credit), 0) as total, coalesce(sum(jl.debit - jl.credit) filter (where j.posting_date >= d.d0), 0) as this
      from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id and g.account_no like '6%' and g.account_no not like '69%'
      join erp.journal_lines jl on jl.gl_account_id = g.id and jl.company_id = p_company join erp.journal_entries j on j.id = jl.entry_id
      where ad.company_id = p_company and ad.department_id = c.department_id and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date <= d.d1) cm
    -- lo certificado: lo facturado contra la 4309 del contrato
    cross join lateral (select coalesce(sum(il.amount * il.sign), 0) as total, coalesce(sum(il.amount * il.sign) filter (where i.posting_date >= d.d0), 0) as this
      from erp.invoices i join erp.invoice_lines il on il.invoice_id = i.id and il.gl_account_id = c.asset_account_id
      where i.contract_id = c.id and i.invoice_type = 'sale' and i.posting_date <= d.d1) ct
    left join lateral (select m.* from erp.contract_months m where m.contract_id = c.id and (m.year, m.month) <= (p_year, p_month) order by m.year desc, m.month desc limit 1) l on true
    left join lateral (select m.* from erp.contract_months m where m.contract_id = c.id and (m.year, m.month) < (p_year, p_month) order by m.year desc, m.month desc limit 1) pr on true),
  y as (select x.*, erp.contract_income(x.price, x.cost, x.est) as inc from x),
  z as (select y.*, erp.contract_provision(y.price, y.est, y.cost, y.inc) as prov from y)
  select z.id, z.est, z.est0, z.cost_m, z.cost, z.inc, z.inc - coalesce((z.prev).income, 0), z.cert_m, z.cert, z.inc - z.cert,
    z.prov, z.prov - coalesce((z.prev).provision, 0),
    coalesce((z.last).income, 0), coalesce((z.last).balance, 0), coalesce((z.last).provision, 0),
    case when ((z.last).year, (z.last).month) = (p_year, p_month) then (z.last).provision_move else 0 end,
    coalesce(((z.last).year, (z.last).month) = (p_year, p_month), false),
    exists (select 1 from erp.contract_months m where m.contract_id = z.id and (m.year, m.month) > (p_year, p_month)),
    abs(z.inc - coalesce((z.last).income, 0)) + abs(z.prov - coalesce((z.last).provision, 0))
      + abs(greatest(z.cert - z.inc, 0) - greatest(-coalesce((z.last).balance, 0), 0))
  from z;
$$;
revoke all on function erp.contract_figures(uuid, int, int) from public, anon, authenticated;

-- El fin de mes de todos los contratos abiertos. Un asiento por contrato:
--   4309 D/H y 4999 D/H hasta dejar el saldo con el cliente en su sitio · 705 H el ingreso del mes
--   y, si el contrato pierde dinero, 6954 D / 4994 H (dotación) o 4994 D / 79544 H (reversión).
--   Se puede repetir: solo apunta la diferencia con lo ya apuntado.
create or replace function erp.contract_month_end(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_to date; v_fy erp.fiscal_years; x record; k erp.contracts; v_entry uuid; v_n int; v_ids int[] := '{}'; v_lab text;
  v_a numeric; v_l numeric; v_i numeric; v_dot numeric; v_rev numeric; v_inc numeric := 0; v_mov numeric := 0; v_ct int := 0;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  v_fy := erp.open_year_of(p_company, v_to);
  v_lab := lpad(p_month::text, 2, '0') || '/' || p_year;
  if (select status from erp.accounting_periods where fiscal_year_id = v_fy.id and v_to between starting_date and ending_date) <> 'open' then
    raise exception 'The month % is closed: reopen it first', v_lab;
  end if;
  perform pg_advisory_xact_lock(hashtext('contracts/' || p_company));
  if exists (select 1 from erp.contract_months m where m.company_id = p_company and (m.year, m.month) > (p_year, p_month)) then
    raise exception 'A later month already has its contracts calculated';
  end if;
  for x in select f.* from erp.contract_figures(p_company, p_year, p_month) f join erp.contracts c on c.id = f.contract_id
           where c.status = 'open' order by c.code loop
    select * into k from erp.contracts where id = x.contract_id;
    if x.cost > x.estimated then
      raise exception 'Contract % has already spent % of the % estimated: revise its cost first', k.code, x.cost, x.estimated;
    end if;
    -- cuánto se mueve cada cuenta. La 4309 ya bajó con las certificaciones: antes = ingreso apuntado − certificado + pasivo apuntado
    v_l := greatest(-x.balance, 0) - greatest(-x.posted_balance, 0);
    v_a := greatest(x.balance, 0) - (x.posted_income - x.certified + greatest(-x.posted_balance, 0));
    v_i := x.income - x.posted_income;
    v_dot := greatest(x.provision_move, 0) - greatest(x.posted_move, 0);
    v_rev := greatest(-x.provision_move, 0) - greatest(-x.posted_move, 0);
    v_entry := null; v_n := 0;
    if v_a <> 0 or v_l <> 0 or v_i <> 0 or v_dot <> 0 or v_rev <> 0 then
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
      values (p_company, v_fy.id, v_to, 'Grado de avance de ' || v_lab || ' · ' || k.name, k.code || '-' || p_year || '-' || lpad(p_month::text, 2, '0'))
      returning id into v_entry;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
      select v_entry, p_company, row_number() over (order by q.o), q.acc, greatest(q.d, 0), greatest(-q.d, 0), q.txt
      from (values (1, k.asset_account_id, v_a, 'Hecho y sin certificar'), (2, k.liability_account_id, -v_l, 'Certificado de más: se debe obra al cliente'),
                   (3, k.income_account_id, -v_i, 'Ingreso por el avance del mes'), (4, k.expense_account_id, v_dot, 'Pérdida prevista del contrato'),
                   (5, k.provision_account_id, v_rev - v_dot, 'Provisión por contrato con pérdidas'), (6, k.reversal_account_id, -v_rev, 'La pérdida ya está en los costes: se devuelve la provisión')
           ) q(o, acc, d, txt) where q.d <> 0;
      v_ids := v_ids || erp.post_entry(v_entry);
    end if;
    insert into erp.contract_months (company_id, contract_id, year, month, estimated_cost, cost, income, income_month, certified, balance, provision, provision_move, entry_ids)
    values (p_company, k.id, p_year, p_month, x.estimated, x.cost, x.income, x.income_month, x.certified, x.balance, x.provision, x.provision_move,
            case when v_entry is null then '{}' else array[v_entry] end)
    on conflict (contract_id, year, month) do update set estimated_cost = excluded.estimated_cost, cost = excluded.cost, income = excluded.income,
      income_month = excluded.income_month, certified = excluded.certified, balance = excluded.balance, provision = excluded.provision,
      provision_move = excluded.provision_move, entry_ids = erp.contract_months.entry_ids || excluded.entry_ids, updated_at = now();
    v_inc := v_inc + x.income_month; v_mov := v_mov + x.provision_move; v_ct := v_ct + 1;
  end loop;
  if v_ct = 0 then raise exception 'There is no open contract in that month'; end if;
  return jsonb_build_object('contracts', v_ct, 'income', v_inc, 'provision_move', v_mov, 'entries', to_jsonb(v_ids));
end $$;

-- Un coste previsto nuevo, desde una fecha. Lo ya calculado no cambia: el ajuste cae entero en el mes de la revisión.
create or replace function erp.contract_revise(p_contract uuid, p_cost numeric, p_date date)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare k erp.contracts; v_last erp.contract_revisions; v_spent numeric;
begin
  select * into k from erp.contracts where id = p_contract for update;
  if k.id is null or not erp.can_write(k.company_id) then raise exception 'Contract not found (or no permission)'; end if;
  if k.status = 'closed' then raise exception 'Contract % is closed: its cost cannot be revised', k.code; end if;
  if p_cost is null or p_cost <= 0 then raise exception 'The estimated cost must be greater than zero'; end if;
  if p_date is null then raise exception 'Write the date of the revision'; end if;
  select * into v_last from erp.contract_revisions where contract_id = k.id order by revision_date desc limit 1;
  if p_date <= v_last.revision_date then raise exception 'The revision must be later than the last one (%)', v_last.revision_date; end if;
  if p_cost = v_last.estimated_cost then raise exception 'The estimated cost has not changed'; end if;
  if exists (select 1 from erp.contract_months m where m.contract_id = k.id
             and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 >= p_date) then
    raise exception 'That month already has its contracts calculated: date the revision in the next one';
  end if;
  select coalesce(sum(jl.debit - jl.credit), 0) into v_spent
  from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id and g.account_no like '6%' and g.account_no not like '69%'
  join erp.journal_lines jl on jl.gl_account_id = g.id join erp.journal_entries j on j.id = jl.entry_id
  where ad.company_id = k.company_id and ad.department_id = k.department_id and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date <= p_date;
  if p_cost < v_spent then raise exception 'Contract % has already spent %: the estimated cost cannot be lower', k.code, v_spent; end if;
  insert into erp.contract_revisions (company_id, contract_id, revision_date, estimated_cost) values (k.company_id, k.id, p_date, round(p_cost, 2));
  return jsonb_build_object('contract', k.code, 'before', v_last.estimated_cost, 'after', round(p_cost, 2), 'loss', greatest(round(p_cost, 2) - k.price, 0));
end $$;

-- Una certificación: la factura del contrato, contra su 4309, con su impuesto y su retención de garantía.
--   { contract_id, date, amount, description, due_date }
create or replace function erp.contract_certify(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare k erp.contracts; r record; v_date date := nullif(btrim(p->>'date'), '')::date; v_amount numeric := nullif(btrim(p->>'amount'), '')::numeric; v_n int; i erp.invoices;
begin
  select * into k from erp.contracts where id = nullif(btrim(p->>'contract_id'), '')::uuid;
  if k.id is null or not erp.can_write(k.company_id) then raise exception 'Contract not found (or no permission)'; end if;
  if v_date is null then raise exception 'Write the date of the certification'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The certification amount must be greater than zero'; end if;
  select count(*) + 1 into v_n from erp.invoices x where x.contract_id = k.id and x.invoice_type = 'sale' and x.document_kind = 'invoice';
  select * into r from erp.post_invoice(jsonb_build_object('company_id', k.company_id, 'invoice_type', 'sale', 'document_kind', 'invoice',
    'partner_id', k.partner_id, 'invoice_date', v_date, 'contract_id', k.id, 'retention_pct', case when k.retention_pct > 0 then k.retention_pct end,
    'description', coalesce(nullif(btrim(p->>'description'), ''), 'Certificación ' || v_n || ' · ' || k.name),
    'lines', jsonb_build_array(jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = k.asset_account_id),
      'amount', v_amount, 'tax_code', k.tax_code, 'description', 'Obra certificada'))));
  if nullif(btrim(p->>'due_date'), '') is not null then
    update erp.invoices set due_date = (p->>'due_date')::date where id = r.invoice_id;
  end if;
  select * into i from erp.invoices where id = r.invoice_id;
  return jsonb_build_object('invoice_id', i.id, 'invoice_no', i.invoice_no, 'entry_no', r.entry_no, 'base', i.total_base, 'tax', i.total_tax,
    'total', i.total_amount, 'retention', i.retention_amount, 'to_collect', i.total_amount - i.retention_amount);
end $$;

-- Cerrar un contrato: todo el ingreso apuntado, todo certificado y sin provisión. La retención sigue viva hasta que acaba la garantía.
create or replace function erp.contract_close(p_contract uuid, p_date date)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare k erp.contracts; m erp.contract_months; v_cert numeric;
begin
  select * into k from erp.contracts where id = p_contract for update;
  if k.id is null or not erp.can_write(k.company_id) then raise exception 'Contract not found (or no permission)'; end if;
  if k.status = 'closed' then raise exception 'Contract % is closed', k.code; end if;
  if p_date is null then raise exception 'Write the closing date'; end if;
  select * into m from erp.contract_months where contract_id = k.id order by year desc, month desc limit 1;
  select coalesce(sum(il.amount * il.sign), 0) into v_cert from erp.invoices i join erp.invoice_lines il on il.invoice_id = i.id and il.gl_account_id = k.asset_account_id
  where i.contract_id = k.id and i.invoice_type = 'sale';
  if m.id is null or m.income <> k.price or v_cert <> k.price or m.balance <> 0 or m.provision <> 0 then
    raise exception 'Contract % is not finished: the income and the certified amount must reach its price (%)', k.code, k.price;
  end if;
  if p_date < make_date(m.year, m.month, 1) then raise exception 'The closing date cannot be earlier than the last calculated month'; end if;
  update erp.contracts set status = 'closed', closed_on = p_date where id = k.id;
  return jsonb_build_object('contract', k.code, 'closed_on', p_date);
end $$;

-- Los contratos a fin de mes, con su historia: lo que enseña la pantalla «Contratos»
create or replace function erp.contracts_month(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_c jsonb; v_t jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'name', c.name, 'name_en', c.name_en, 'customer', bp.name, 'price', c.price,
      'start_date', c.start_date, 'end_date', c.end_date, 'tax_code', c.tax_code, 'retention_pct', c.retention_pct, 'warranty_months', c.warranty_months,
      'certification_amount', c.certification_amount, 'status', c.status, 'closed_on', c.closed_on,
      'estimated', f.estimated, 'first_estimate', f.first_estimate, 'cost', f.cost, 'cost_month', f.cost_month,
      'progress', erp.contract_progress(f.cost, f.estimated), 'income', f.income, 'income_month', f.income_month, 'certified', f.certified,
      'certified_month', f.certified_month, 'balance', f.balance, 'provision', f.provision, 'provision_move', f.provision_move,
      'expected_margin', c.price - f.estimated, 'expected_margin_pct', round((c.price - f.estimated) / c.price * 100, 2),
      'actual_margin', f.income - f.cost - f.provision, 'cost_to_finish', f.estimated - f.cost, 'backlog', c.price - f.income,
      'done', f.done, 'later', f.later, 'to_post', f.to_post, 'over', f.cost > f.estimated,
      'retained', coalesce((select sum(r.amount - r.released) from erp.retentions r where r.contract_id = c.id and r.side = 'sale'
        and r.posting_date <= (make_date(p_year, p_month, 1) + interval '1 month')::date - 1), 0),
      'revisions', (select jsonb_agg(jsonb_build_object('date', r.revision_date, 'cost', r.estimated_cost, 'margin', c.price - r.estimated_cost) order by r.revision_date)
        from erp.contract_revisions r where r.contract_id = c.id),
      'months', coalesce((select jsonb_agg(jsonb_build_object('year', m.year, 'month', m.month, 'estimated', m.estimated_cost, 'cost', m.cost,
          'income', m.income, 'income_month', m.income_month, 'certified', m.certified, 'balance', m.balance, 'provision', m.provision,
          'provision_move', m.provision_move) order by m.year, m.month) from erp.contract_months m where m.contract_id = c.id), '[]'::jsonb),
      'accounts', (select jsonb_agg(g.account_no || ' · ' || g.name order by g.account_no) from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id
        where ad.department_id = c.department_id and g.account_no like '6%' and g.account_no not like '69%')) order by c.code), '[]'::jsonb),
    jsonb_build_object('income_month', coalesce(sum(f.income_month), 0), 'to_certify', coalesce(sum(greatest(f.balance, 0)), 0),
      'over_certified', coalesce(sum(greatest(-f.balance, 0)), 0), 'provision', coalesce(sum(f.provision), 0), 'backlog', coalesce(sum(c.price - f.income), 0),
      'to_post', coalesce(sum(f.to_post) filter (where c.status = 'open'), 0), 'done', coalesce(bool_and(f.done) filter (where c.status = 'open'), false),
      'later', coalesce(bool_or(f.later), false))
    into v_c, v_t
  from erp.contract_figures(p_company, p_year, p_month) f join erp.contracts c on c.id = f.contract_id join erp.business_partners bp on bp.id = c.partner_id;
  return jsonb_build_object('year', p_year, 'month', p_month, 'contracts', v_c, 'totals', v_t,
    'any', exists (select 1 from erp.contracts where company_id = p_company),
    -- el último mes calculado: la pantalla se abre en él
    'last', (select jsonb_build_object('year', x.year, 'month', x.month) from erp.contract_months x where x.company_id = p_company order by x.year desc, x.month desc limit 1));
end $$;

-- ---------------------------------------------------------------------
-- 4) K2 · Retención de garantía
-- ---------------------------------------------------------------------
-- La subcuenta de retención de un tercero: la suya, con un 5 (corto plazo) o un 6 (largo plazo) en el cuarto dígito
create or replace function erp.retention_account(p_partner uuid, p_long boolean)
returns uuid language plpgsql security definer set search_path = erp, public as $$
declare b erp.business_partners; g erp.gl_accounts; v uuid; v_no text; v_d text := case when p_long then '6' else '5' end; v_name text;
begin
  select * into b from erp.business_partners where id = p_partner;
  if b.id is null or not erp.can_write(b.company_id) then raise exception 'Partner not found (or no permission)'; end if;
  select account_id into v from erp.retention_accounts where partner_id = p_partner and is_long = p_long;
  if v is not null then return v; end if;
  select * into g from erp.gl_accounts where id = b.gl_account_id;
  if g.id is null then raise exception 'Partner % has no posting account', b.name; end if;
  v_name := left('Retención de garantía' || case when p_long then ' a largo plazo' else '' end || ' · ' || b.name, 100);
  v_no := overlay(g.account_no placing v_d from 4 for 1);
  if length(g.account_no) < 7 or substr(g.account_no, 4, 1) <> '0' or exists (select 1 from erp.gl_accounts where company_id = b.company_id and account_no = v_no) then
    v := erp.retail_account(b.company_id, null, left(g.account_no, 3) || v_d, v_name);
  else
    v := erp.create_posting_account(b.company_id, v_no, v_name);
  end if;
  insert into erp.retention_accounts (company_id, partner_id, is_long, account_id) values (b.company_id, p_partner, p_long, v);
  return v;
end $$;

-- Lo que una factura hereda de su contrato o de la factura que corrige, y sus comprobaciones. La llaman la vista previa y el alta.
create or replace function erp.contract_invoice_payload(p jsonb)
returns jsonb language plpgsql stable set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_type text := p->>'invoice_type'; v_contract uuid := nullif(btrim(p->>'contract_id'), '')::uuid;
  v_pct numeric := nullif(btrim(p->>'retention_pct'), '')::numeric; v_due date := nullif(btrim(p->>'retention_due_date'), '')::date;
  v_posting date := coalesce(nullif(p->>'posting_date', ''), p->>'invoice_date')::date;
  c erp.invoices; k erp.contracts; v_sum numeric; v_cert numeric;
begin
  if p->>'document_kind' = 'credit_memo' and nullif(p->>'corrected_invoice_id', '') is not null then
    select * into c from erp.invoices where id = (p->>'corrected_invoice_id')::uuid and company_id = v_company;
    if c.contract_id is not null and v_contract is not null and v_contract <> c.contract_id then
      raise exception 'The credit memo must belong to the contract of the invoice it corrects';
    end if;
    v_contract := coalesce(v_contract, c.contract_id); v_pct := coalesce(v_pct, c.retention_pct); v_due := coalesce(v_due, c.retention_due_date);
  end if;
  if v_contract is null and coalesce(v_pct, 0) = 0 then return p; end if;
  if v_contract is not null then
    select * into k from erp.contracts where id = v_contract and company_id = v_company;
    if k.id is null then raise exception 'Contract not found (or no permission)'; end if;
    if v_type = 'sale' then
      if k.partner_id <> nullif(p->>'partner_id', '')::uuid then raise exception 'Contract % belongs to another customer', k.code; end if;
      if k.status = 'closed' then raise exception 'Contract % is closed', k.code; end if;
      if p->>'document_kind' is distinct from 'credit_memo' then
        select coalesce(sum((x->>'amount')::numeric), 0) into v_sum from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) x
        where nullif(x->>'advance_invoice_id', '') is null and btrim(x->>'account_no') = (select account_no from erp.gl_accounts where id = k.asset_account_id);
        select coalesce(sum(il.amount * il.sign), 0) into v_cert from erp.invoices i join erp.invoice_lines il on il.invoice_id = i.id and il.gl_account_id = k.asset_account_id
        where i.contract_id = k.id and i.invoice_type = 'sale';
        if v_cert + v_sum > k.price then raise exception 'Contract % has a price of % and % is already certified: only % is left', k.code, k.price, v_cert, k.price - v_cert; end if;
      end if;
    end if;
    v_due := coalesce(v_due, (k.end_date + make_interval(months => k.warranty_months))::date);
  end if;
  if coalesce(v_pct, 0) <> 0 then
    if v_pct < 0 or v_pct >= 100 then raise exception 'The guarantee retention is a percentage from 0 to 99.99'; end if;
    if upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR')) <> 'EUR' then raise exception 'A guarantee retention needs an invoice in euros in this lab'; end if;
    if v_due is null then raise exception 'Write when the guarantee ends: that day the retention is due'; end if;
    if v_due < v_posting then raise exception 'The guarantee cannot end before the invoice'; end if;
  end if;
  return p || jsonb_build_object('contract_id', v_contract, 'retention_pct', nullif(v_pct, 0), 'retention_due_date', case when coalesce(v_pct, 0) <> 0 then v_due end,
    'retention_long', v_due > (v_posting + interval '1 year')::date);
end $$;

-- La ficha de la retención de una factura recién registrada (solo desde erp.post_invoice)
create or replace function erp.retention_register(p_invoice uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare i erp.invoices;
begin
  select * into i from erp.invoices where id = p_invoice;
  if i.id is null or not erp.can_write(i.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  insert into erp.retentions (company_id, side, partner_id, contract_id, invoice_id, posting_date, due_date, amount, is_long)
  values (i.company_id, i.invoice_type, i.partner_id, i.contract_id, i.id, i.posting_date, i.retention_due_date, i.retention_amount,
          i.retention_due_date > (i.posting_date + interval '1 year')::date);
end $$;

-- El cobro (o el pago) de la retención al acabar la garantía: { company_id, side, partner_id, contract_id, date, amount, bank_account_no }
--   Cliente: 572 D / 4305x o 4306x H · Proveedor: 4005x o 4006x D / 572 H. Se liberan primero las que vencen antes.
create or replace function erp.release_retention(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_side text := p->>'side'; v_date date := nullif(btrim(p->>'date'), '')::date;
  v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2); v_contract uuid := nullif(btrim(p->>'contract_id'), '')::uuid;
  b erp.business_partners; v_bank erp.gl_accounts; v_fy erp.fiscal_years; r record; v_open numeric; v_left numeric; v_take numeric;
  v_short numeric := 0; v_long numeric := 0; v_entry uuid; v_no int; v_s int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_side is null or v_side not in ('sale', 'purchase') then raise exception 'Choose whose retention it is: the customer''s or the vendor''s'; end if;
  select * into b from erp.business_partners where id = nullif(btrim(p->>'partner_id'), '')::uuid and company_id = v_company;
  if b.id is null then raise exception 'Choose the partner of the retention'; end if;
  if v_date is null then raise exception 'Write the date of the collection or payment'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The amount must be greater than zero'; end if;
  perform pg_advisory_xact_lock(hashtext('retentions/' || v_company));
  select coalesce(sum(t.amount - t.released), 0) into v_open from erp.retentions t
  where t.company_id = v_company and t.side = v_side and t.partner_id = b.id and (v_contract is null or t.contract_id = v_contract) and t.posting_date <= v_date;
  if v_amount > v_open then raise exception 'Only % is retained with %: you cannot release %', v_open, b.name, v_amount; end if;
  v_fy := erp.open_year_of(v_company, v_date);
  select * into v_bank from erp.gl_accounts where company_id = v_company and account_type = 'posting' and account_no = erp.bank_account_of(v_company, p->>'bank_account_no');
  if v_bank.id is null or v_bank.account_no not like '57%' then raise exception 'Choose a cash or bank account (57)'; end if;
  v_left := v_amount;
  for r in select * from erp.retentions t where t.company_id = v_company and t.side = v_side and t.partner_id = b.id
             and (v_contract is null or t.contract_id = v_contract) and t.posting_date <= v_date and t.amount <> t.released
           order by (t.amount > 0), t.due_date, t.posting_date, t.id for update loop   -- primero lo que resta (rectificativas)
    v_take := least(r.amount - r.released, v_left);
    exit when v_take = 0;
    update erp.retentions set released = released + v_take where id = r.id;
    if r.is_long then v_long := v_long + v_take; else v_short := v_short + v_take; end if;
    v_left := v_left - v_take;
  end loop;
  v_s := case v_side when 'sale' then 1 else -1 end;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (v_company, v_fy.id, v_date, left(case v_side when 'sale' then 'Cobro' else 'Pago' end || ' de la retención de garantía · ' || b.name, 250)) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  select v_entry, v_company, row_number() over (order by q.o), q.acc, greatest(q.d, 0), greatest(-q.d, 0), case when q.o > 1 then b.id end
  from (values (1, v_bank.id, v_s * v_amount), (2, case when v_short <> 0 then erp.retention_account(b.id, false) end, -v_s * v_short),
               (3, case when v_long <> 0 then erp.retention_account(b.id, true) end, -v_s * v_long)) q(o, acc, d) where q.d <> 0;
  v_no := erp.post_entry(v_entry);
  insert into erp.retention_moves (company_id, kind, side, partner_id, contract_id, move_date, amount, entry_id)
  values (v_company, 'release', v_side, b.id, v_contract, v_date, v_amount, v_entry);
  return jsonb_build_object('entry_no', v_no, 'amount', v_amount, 'left', v_open - v_amount);
end $$;

-- Lo que vence en los próximos doce meses pasa de la subcuenta a largo a la subcuenta a corto plazo
create or replace function erp.retentions_reclass(p_company uuid, p_date date)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare r record; v_fy erp.fiscal_years; v_entry uuid; v_no int; v_s int; v_n int := 0; v_total numeric := 0;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_date is null then raise exception 'Write the date'; end if;
  v_fy := erp.open_year_of(p_company, p_date);
  perform pg_advisory_xact_lock(hashtext('retentions/' || p_company));
  for r in select t.partner_id, t.side, sum(t.amount - t.released) as amount from erp.retentions t
           where t.company_id = p_company and t.is_long and t.posting_date <= p_date and t.due_date <= (p_date + interval '1 year')::date
           group by t.partner_id, t.side having sum(t.amount - t.released) > 0 order by t.side, t.partner_id loop
    if v_entry is null then
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
      values (p_company, v_fy.id, p_date, 'Retenciones de garantía que vencen en doce meses: de largo a corto plazo') returning id into v_entry;
    end if;
    v_s := case r.side when 'sale' then 1 else -1 end;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id) values
      (v_entry, p_company, v_n + 1, erp.retention_account(r.partner_id, false), greatest(v_s * r.amount, 0), greatest(-v_s * r.amount, 0), r.partner_id),
      (v_entry, p_company, v_n + 2, erp.retention_account(r.partner_id, true), greatest(-v_s * r.amount, 0), greatest(v_s * r.amount, 0), r.partner_id);
    v_n := v_n + 2; v_total := v_total + r.amount;
    update erp.retentions t set is_long = false where t.company_id = p_company and t.partner_id = r.partner_id and t.side = r.side and t.is_long
      and t.posting_date <= p_date and t.due_date <= (p_date + interval '1 year')::date;
  end loop;
  if v_entry is null then return jsonb_build_object('amount', 0, 'entry_no', null); end if;
  v_no := erp.post_entry(v_entry);
  insert into erp.retention_moves (company_id, kind, move_date, amount, entry_id) values (p_company, 'reclass', p_date, v_total, v_entry);
  return jsonb_build_object('amount', v_total, 'entry_no', v_no);
end $$;

-- Las retenciones vivas a una fecha, por tercero y contrato, y lo que ya se ha cobrado o pagado
create or replace function erp.retentions_list(p_company uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
begin
  if not erp.can_read(p_company) then return null; end if;
  return (
    with t as (
      select r.side, r.partner_id, r.contract_id, bp.name as partner, c.code, c.name as contract, c.name_en as contract_en, min(r.due_date) as due_date,
             sum(r.amount) as retained, sum(r.released) as released, sum(r.amount - r.released) as pending,
             sum(r.amount - r.released) filter (where r.due_date > (p_date + interval '1 year')::date) as long_term,
             sum(r.amount - r.released) filter (where r.due_date <= p_date) as due_now,
             sum(r.amount - r.released) filter (where r.is_long and r.due_date <= (p_date + interval '1 year')::date) as to_reclass
      from erp.retentions r join erp.business_partners bp on bp.id = r.partner_id left join erp.contracts c on c.id = r.contract_id
      where r.company_id = p_company and r.posting_date <= p_date group by r.side, r.partner_id, r.contract_id, bp.name, c.code, c.name, c.name_en)
    select jsonb_build_object('date', p_date,
      'rows', coalesce(jsonb_agg(jsonb_build_object('side', t.side, 'partner_id', t.partner_id, 'partner', t.partner, 'contract_id', t.contract_id, 'code', t.code,
        'contract', t.contract, 'contract_en', t.contract_en, 'due_date', t.due_date, 'retained', t.retained, 'released', t.released, 'pending', t.pending,
        'long_term', coalesce(t.long_term, 0), 'due_now', coalesce(t.due_now, 0)) order by t.side desc, t.code, t.partner), '[]'::jsonb),
      'receivable', coalesce(sum(t.pending) filter (where t.side = 'sale'), 0), 'payable', coalesce(sum(t.pending) filter (where t.side = 'purchase'), 0),
      'to_reclass', coalesce(sum(t.to_reclass), 0),
      'moves', coalesce((select jsonb_agg(jsonb_build_object('date', m.move_date, 'kind', m.kind, 'side', m.side, 'partner', bp.name, 'amount', m.amount,
          'entry_no', j.entry_no) order by m.move_date, j.entry_no) from erp.retention_moves m join erp.journal_entries j on j.id = m.entry_id
          left join erp.business_partners bp on bp.id = m.partner_id where m.company_id = p_company), '[]'::jsonb)) from t);
end $$;

-- ---------------------------------------------------------------------
-- 5) K3 · Ficha del sector, plantilla de constructora
-- ---------------------------------------------------------------------
create or replace function erp.construction_kpis(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare m jsonb; r jsonb; t record; v_result numeric; v_to date;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  m := erp.contracts_month(p_company, p_year, p_month); r := erp.retentions_list(p_company, v_to);
  select coalesce(sum(x.price), 0) as price, coalesce(sum(x.estimated), 0) as estimated, coalesce(sum(x.cost), 0) as cost, coalesce(sum(x.income), 0) as income,
         coalesce(sum(x.provision), 0) as provision, coalesce(sum(x.certified), 0) as certified, count(*) as n into t
  from jsonb_to_recordset(m->'contracts') x(price numeric, estimated numeric, cost numeric, income numeric, provision numeric, certified numeric);
  -- el resultado del año hasta el mes (con la estructura)
  select coalesce(sum(l.credit - l.debit), 0) into v_result from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between make_date(p_year, 1, 1) and v_to and g.account_no ~ '^[67]';
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', extract(day from v_to)::int, 'template', 'construction', 'counted', true,
    'facts', jsonb_build_object('n', t.n, 'price', t.price, 'income', t.income, 'result', v_result, 'done', m#>'{totals,done}',
      'contracts', (select coalesce(jsonb_agg(x - 'months' - 'revisions' - 'accounts' order by x->>'code'), '[]'::jsonb) from jsonb_array_elements(m->'contracts') x)),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'backlog', 'unit', 'eur', 'value', t.price - t.income, 'parts', jsonb_build_object('price', t.price, 'income', t.income)),
      jsonb_build_object('code', 'cost_to_finish', 'unit', 'eur', 'value', t.estimated - t.cost, 'parts', jsonb_build_object('estimated', t.estimated, 'cost', t.cost)),
      jsonb_build_object('code', 'expected_margin', 'unit', 'pct', 'value', case when t.price > 0 then round((t.price - t.estimated) / t.price * 100, 2) end,
        'parts', jsonb_build_object('price', t.price, 'estimated', t.estimated)),
      jsonb_build_object('code', 'actual_margin', 'unit', 'pct', 'value', case when t.income > 0 then round((t.income - t.cost - t.provision) / t.income * 100, 2) end,
        'parts', jsonb_build_object('income', t.income, 'cost', t.cost, 'provision', t.provision)),
      jsonb_build_object('code', 'to_certify', 'unit', 'eur', 'value', (m#>>'{totals,to_certify}')::numeric, 'parts', '{}'::jsonb),
      jsonb_build_object('code', 'over_certified', 'unit', 'eur', 'value', (m#>>'{totals,over_certified}')::numeric, 'parts', '{}'::jsonb),
      jsonb_build_object('code', 'retained_receivable', 'unit', 'eur', 'value', (r->>'receivable')::numeric, 'parts', '{}'::jsonb),
      jsonb_build_object('code', 'retained_payable', 'unit', 'eur', 'value', (r->>'payable')::numeric, 'parts', '{}'::jsonb)));
end $$;

revoke all on function erp.save_contract(jsonb), erp.contract_month_end(uuid, int, int), erp.contract_revise(uuid, numeric, date), erp.contract_certify(jsonb),
  erp.contract_close(uuid, date), erp.contracts_month(uuid, int, int), erp.retention_account(uuid, boolean), erp.contract_invoice_payload(jsonb),
  erp.retention_register(uuid), erp.release_retention(jsonb), erp.retentions_reclass(uuid, date), erp.retentions_list(uuid, date),
  erp.construction_kpis(uuid, int, int) from public, anon;
grant execute on function erp.save_contract(jsonb), erp.contract_month_end(uuid, int, int), erp.contract_revise(uuid, numeric, date), erp.contract_certify(jsonb),
  erp.contract_close(uuid, date), erp.contracts_month(uuid, int, int), erp.retention_account(uuid, boolean), erp.contract_invoice_payload(jsonb),
  erp.retention_register(uuid), erp.release_retention(jsonb), erp.retentions_reclass(uuid, date), erp.retentions_list(uuid, date),
  erp.construction_kpis(uuid, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 6) Funciones de antes que cambian (copia de la vigente con el cambio marcado «0134»)
-- ---------------------------------------------------------------------
-- 0134 · v0.95.0 · la vista de facturas: lo que se cobra o se paga con la factura, sin la retención de garantía; y su contrato
create or replace view erp.v_invoices with (security_invoker = true) as
select i.id, i.company_id, fy.year as fiscal_year, i.invoice_type, i.document_kind, i.invoice_no, i.external_document_no, i.invoice_date,
       i.posting_date, i.description, i.partner_id, bp.name as partner_name, bp.vat_registration_no, g.account_no as partner_account_no,
       i.total_base, i.total_tax, i.total_amount, je.entry_no, ci.invoice_no as corrected_invoice_no,
       coalesce(ci.external_document_no, i.corrected_reference) as corrected_reference,
       i.withholding_code, i.withholding_base, i.withholding_amount,
       i.total_amount - i.withholding_amount - i.retention_amount as amount_due,
       i.total_surcharge, coalesce(i.due_date, i.invoice_date) as due_date,
       i.contract_id, k.code as contract_code, i.retention_pct, i.retention_amount, i.retention_due_date,
       exists (select 1 from erp.invoice_tax_lines t join erp.tax_codes c on c.code = t.tax_code
               where t.invoice_id = i.id and c.rate_category = 'reverse_charge_sale') as reverse_charge_sale
from erp.invoices i
join erp.fiscal_years fy on fy.id = i.fiscal_year_id
join erp.business_partners bp on bp.id = i.partner_id
left join erp.gl_accounts g on g.id = bp.gl_account_id
join erp.journal_entries je on je.id = i.entry_id
left join erp.invoices ci on ci.id = i.corrected_invoice_id
left join erp.contracts k on k.id = i.contract_id;

-- 0134 · v0.95.0 · la retención de garantía, la certificación de un contrato (4309) y la venta con inversión del sujeto pasivo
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
           nullif(x.l->>'advance_invoice_id', '')::uuid as adv   -- 0103: la línea que descuenta un anticipo
    from jsonb_array_elements(p->'lines') with ordinality as x(l, ord)
  loop
    select * into a from erp.gl_accounts g where g.company_id = v_company and g.account_no = r.acc_no;
    if not found then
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
       and a.id is distinct from v_con_acc   -- 0134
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
    v_sign := case when v_kind = 'credit_memo'
                     or a.template_account in ('606', '608', '609', '706', '708', '709')
                     or (v_type = 'sale' and a.account_no like '438%' and not erp.invoice_is_advance(p))   -- 0133
                     or r.adv is not null then -1 else 1 end;   -- 0103: descontar un anticipo también reduce

    v_work := v_work || jsonb_build_object(
      'n', r.n, 'gl_account_id', a.id, 'account_no', a.account_no, 'account_name', a.name,
      'amount', round(r.amount_txt::numeric, 2), 'tax_code', r.code, 'sign', v_sign, 'rate', tc.rate_pct,
      'description', r.descr,
      'cat', tc.rate_category, 're_pct', tc.equivalence_surcharge_pct, 'ttype', tc.tax_type,
      'in_acc', s.input_account_id, 'out_acc', s.output_account_id, 're_acc', s.surcharge_account_id);
  end loop;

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

-- 0134 · v0.95.0 · guarda el contrato y la retención de garantía de la factura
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
begin
  -- 0130 · v0.91.0: en divisa, cada línea se pasa a euros al tipo del día (importe en divisa / tipo, al céntimo) y desde
  -- ahí todo sigue igual: el IGIC o el IVA se calcula sobre la base en euros. En euros no cambia nada (tipo 1).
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
                            contract_id, retention_pct, retention_amount, retention_due_date)   -- 0134
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p),   -- 0103: factura de anticipo
          v_cur, v_rate, v_rate, v_base_fc,   -- 0130: divisa, tipo inicial, tipo en libros y total en divisa
          nullif(p->>'contract_id', '')::uuid, case when v_ret is not null then (p->>'retention_pct')::numeric end, coalesce(v_ret, 0),   -- 0134
          case when v_ret is not null then (p->>'retention_due_date')::date end)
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

-- 0134 · v0.95.0 · lo retenido en garantía no está pendiente de cobrar ni de pagar con la factura
CREATE OR REPLACE FUNCTION erp.open_items(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text, partner_account_no text, invoice_date date, posting_date date, due_date date, amount_due numeric, credited numeric, paid numeric, pending numeric, status text, days_overdue integer)
 LANGUAGE sql
 STABLE
AS $function$
  with d as (select coalesce(p_date, current_date) as d),
  base as (
    select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, bp.name, g.account_no,
           i.invoice_date, i.posting_date, coalesce(i.due_date, i.invoice_date) as due,
           i.total_amount - i.withholding_amount - i.retention_amount   -- 0134
             -- 0130 · v0.91.0: en divisa, lo que el cierre puso al día (en euros no hay filas)
             + coalesce((select sum(r.amount) from erp.invoice_fx_revaluations r
                         where r.invoice_id = i.id and r.revaluation_date <= d.d), 0) as due_amount,
           coalesce((select sum(c.total_amount - c.withholding_amount - c.retention_amount) from erp.invoices c
                     where c.corrected_invoice_id = i.id and c.posting_date <= d.d), 0) as credited,
           coalesce((select sum(a.amount) from erp.payment_applications a
                     join erp.payments p on p.id = a.payment_id
                     where a.invoice_id = i.id and p.payment_date <= d.d
                       and (p.cancel_entry_id is null
                            or (select ce.posting_date from erp.journal_entries ce where ce.id = p.cancel_entry_id) > d.d)
                       -- 0103 · H-011: una aplicación desaplicada (pago vinculado anulado) cuenta hasta el día anterior
                       and (a.unapplied_on is null or a.unapplied_on > d.d)), 0) as paid,
           d.d as at
    from erp.invoices i
    cross join d
    join erp.business_partners bp on bp.id = i.partner_id
    left join erp.gl_accounts g on g.id = bp.gl_account_id
    where i.company_id = p_company and i.document_kind = 'invoice' and i.posting_date <= d.d
  )
  select id, invoice_type, invoice_no, external_document_no, partner_id, name, account_no,
         invoice_date, posting_date, due,
         due_amount, credited, paid, due_amount + credited - paid,
         case when due_amount + credited - paid <= 0 then 'paid'
              when paid > 0 or credited <> 0 then 'partial' else 'pending' end,
         case when due_amount + credited - paid > 0 then greatest(at - due, 0) end
  from base;
$function$
;

-- 0134 · v0.95.0 · sin la retención de garantía
CREATE OR REPLACE FUNCTION erp.case_payment(e uuid, p_type text, p_partner uuid, p_date date, p_invoice uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', p_type, 'partner_id', p_partner,
    'payment_date', p_date, 'cash_account_no', '57200001',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', p_invoice,
      'amount', (select i.total_amount - coalesce(i.withholding_amount, 0) - i.retention_amount from erp.invoices i where i.id = p_invoice)))));
end $function$
;

-- 0134 · v0.95.0 · en cada factura, el tercero queda por el total menos las retenciones
CREATE OR REPLACE FUNCTION erp.integrity_checks(p_company uuid, p_year integer)
 RETURNS TABLE(code text, sort integer, status text, expected numeric, actual numeric, detail jsonb, title text, title_en text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy    erp.fiscal_years;
  v_close erp.year_closings;
  v_n     int;
  v_a     numeric;
  v_b     numeric;
  v_c     numeric;
  v_d     numeric;
  v_det   jsonb;
  v_cf    jsonb;
begin
  select * into v_fy from erp.fiscal_years f where f.company_id = p_company and f.year = p_year;
  if not found then return; end if;
  select * into v_close from erp.year_closings y where y.company_id = p_company and y.fiscal_year_id = v_fy.id;

  -- 1) Cada asiento cuadra
  select count(*), coalesce(jsonb_agg(x.entry_no order by x.entry_no) filter (where x.rn <= 20), '[]')
    into v_n, v_det
  from (select e.entry_no, row_number() over (order by e.entry_no) rn
        from erp.journal_entries e join erp.journal_lines l on l.entry_id = e.id
        where e.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted'
        group by e.id, e.entry_no having sum(l.debit) <> sum(l.credit)) x;
  code := 'entries_balanced'; sort := 10; status := case when v_n = 0 then 'ok' else 'fail' end;
  expected := 0; actual := v_n; detail := v_det;
  title := 'Cada asiento cuadra (Debe = Haber)'; title_en := 'Every entry balances (debit = credit)';
  return next;

  -- 2) Sumas y saldos
  select coalesce(sum(t.total_debit), 0), coalesce(sum(t.total_credit), 0) into v_a, v_b
  from erp.trial_balance(p_company, p_year) t;
  code := 'trial_balance'; sort := 20; status := case when v_a = v_b then 'ok' else 'fail' end;
  expected := v_a; actual := v_b; detail := null;
  title := 'Sumas y saldos: total Debe = total Haber'; title_en := 'Trial balance: total debits = total credits';
  return next;

  -- 3) Activo = Patrimonio neto + Pasivo
  select coalesce(max(f.amount) filter (where f.code = 'ACT'), 0), coalesce(max(f.amount) filter (where f.code = 'PNP'), 0)
    into v_a, v_b
  from erp.financial_statement(p_company, p_year, 'balance') f;
  code := 'balance_sheet'; sort := 30; status := case when v_a = v_b then 'ok' else 'fail' end;
  expected := v_a; actual := v_b; detail := null;
  title := 'Activo = Patrimonio neto + Pasivo'; title_en := 'Assets = Equity + Liabilities';
  return next;

  -- 4) Tras el cierre, la 129 recibe exactamente el resultado de la PyG
  code := 'result_129'; sort := 40; title := 'La regularización lleva a la 129 el resultado de la PyG';
  title_en := 'The closing of the P&L takes the P&L result to account 129'; detail := null;
  if v_close.id is null or v_close.closing_pl_entry_id is null then
    status := 'n/a'; expected := null; actual := null;
  else
    select coalesce(max(f.amount) filter (where f.code = 'PD'), 0) into v_a from erp.financial_statement(p_company, p_year, 'pyg') f;
    select coalesce(sum(l.credit - l.debit), 0) into v_b
    from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
    where l.entry_id = v_close.closing_pl_entry_id and g.account_no like '129%';
    status := case when v_a = v_b then 'ok' else 'fail' end; expected := v_a; actual := v_b;
  end if;
  return next;

  -- 5) Apertura del año siguiente = cierre de este, cuenta a cuenta (cierre + apertura = 0)
  code := 'opening_closing'; sort := 50; title := 'La apertura del año siguiente es el cierre de este, cuenta a cuenta';
  title_en := 'Next year''s opening equals this year''s closing, account by account';
  if v_close.id is null or v_close.closing_entry_id is null or v_close.opening_entry_id is null then
    status := 'n/a'; expected := null; actual := null; detail := null;
  else
    select count(*), coalesce(jsonb_agg(x.account_no order by x.account_no) filter (where x.rn <= 20), '[]') into v_n, v_det
    from (select g.account_no, row_number() over (order by g.account_no) rn
          from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
          where l.entry_id in (v_close.closing_entry_id, v_close.opening_entry_id)
          group by g.account_no having sum(l.debit - l.credit) <> 0) x;
    status := case when v_n = 0 then 'ok' else 'fail' end; expected := 0; actual := v_n; detail := v_det;
  end if;
  return next;

  -- 6) Asiento + contraasiento = cero, cuenta a cuenta
  select count(*), coalesce(jsonb_agg(x.entry_no order by x.entry_no) filter (where x.rn <= 20), '[]') into v_n, v_det
  from (select o.entry_no, row_number() over (order by o.entry_no) rn
        from erp.journal_entries r
        join erp.journal_entries o on o.id = r.reversal_of
        where r.company_id = p_company and r.fiscal_year_id = v_fy.id and r.status = 'posted'
          and exists (select 1 from erp.journal_lines l where l.entry_id in (r.id, o.id)
                      group by l.gl_account_id having sum(l.debit - l.credit) <> 0)) x;
  code := 'reversals_zero'; sort := 60; status := case when v_n = 0 then 'ok' else 'fail' end;
  expected := 0; actual := v_n; detail := v_det;
  title := 'Un asiento y su contraasiento suman cero'; title_en := 'An entry and its reversal add up to zero';
  return next;

  -- 7) La línea del tercero de cada factura = total − retención (recibida: Haber · emitida: Debe)
  select count(*), coalesce(jsonb_agg(x.invoice_no order by x.invoice_no) filter (where x.rn <= 20), '[]') into v_n, v_det
  from (select i.invoice_no, row_number() over (order by i.invoice_no) rn
        from erp.invoices i
        join erp.business_partners bp on bp.id = i.partner_id
        where i.company_id = p_company and i.fiscal_year_id = v_fy.id
          and (select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l
               where l.entry_id = i.entry_id and l.gl_account_id = bp.gl_account_id)
              <> (i.total_amount - i.withholding_amount - i.retention_amount) * case i.invoice_type when 'sale' then 1 else -1 end) x;
  code := 'invoice_partner'; sort := 70; status := case when v_n = 0 then 'ok' else 'fail' end;
  expected := 0; actual := v_n; detail := v_det;
  title := 'En cada factura, el tercero queda por el total menos la retención';
  title_en := 'In every invoice, the partner is posted at total minus withholding';
  return next;

  -- 8) 472 / 477 de los asientos de las facturas = cuotas del libro registro
  --    477: repercutido de las ventas + recargo de equivalencia + autorrepercusión (ISP, adquisición intracomunitaria)
  --    472: soportado deducible de las compras (con prorrata, solo la parte deducible)
  select coalesce(sum(case when g.account_no like '477%' then l.credit - l.debit else 0 end), 0),
         coalesce(sum(case when g.account_no like '472%' then l.debit - l.credit else 0 end), 0)
    into v_a, v_b
  from erp.invoices i
  join erp.journal_lines l on l.entry_id = i.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where i.company_id = p_company and i.fiscal_year_id = v_fy.id;
  select coalesce(sum(case when r.invoice_type = 'sale' then r.tax_amount + coalesce(r.surcharge_amount, 0)
                           when r.rate_category in ('reverse_charge', 'intra_eu_acquisition') then r.tax_amount
                           else 0 end), 0),
         coalesce(sum(case when r.invoice_type = 'purchase' then r.deductible_amount else 0 end), 0)
    into v_c, v_d
  from erp.v_invoice_register r where r.company_id = p_company and r.fiscal_year = p_year;
  code := 'tax_register'; sort := 80;
  status := case when v_a = v_c and v_b = v_d then 'ok' else 'fail' end;
  expected := v_c + v_d; actual := v_a + v_b;
  detail := jsonb_build_object('ledger_477', v_a, 'register_output', v_c, 'ledger_472', v_b, 'register_input', v_d);
  title := 'Las 472 / 477 de las facturas = las cuotas del libro registro';
  title_en := 'Invoice 472 / 477 postings = the VAT register amounts';
  return next;

  -- 9) Variación de la tesorería = EFE directo = EFE indirecto
  v_cf := erp.cash_flow_check(p_company, p_year);
  v_a := (v_cf->>'cash_change')::numeric;
  v_b := (v_cf->'indirect'->>'total')::numeric;
  v_c := (v_cf->'direct'->>'total')::numeric;
  code := 'cash_flow'; sort := 90; status := case when v_a = v_b and v_a = v_c then 'ok' else 'fail' end;
  expected := v_a; actual := v_b; detail := jsonb_build_object('cash_change', v_a, 'indirect', v_b, 'direct', v_c);
  title := 'Variación de la tesorería (57) = EFE directo = EFE indirecto';
  title_en := 'Change in cash (57) = direct cash flow = indirect cash flow';
  return next;

  -- 10) v0.41.0 · Gasto por impuesto en la contabilidad (630) = el de la declaración contabilizada (corriente + diferido)
  --     Con la regularización, la 129 recibe el resultado antes de impuestos menos ese gasto (invariante 4).
  select (r.result->>'tax_expense')::numeric into v_c from erp.corporate_tax_returns r
  where r.fiscal_year_id = v_fy.id and r.status = 'posted';
  code := 'corporate_tax'; sort := 100;
  if v_c is null then
    status := 'n/a'; expected := null; actual := null; detail := null;
  else
    select coalesce(sum(l.debit - l.credit), 0) into v_a
    from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = p_company and l.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted'
      and e.entry_type not in ('closing_pl', 'closing') and g.account_no like '630%';
    status := case when v_a = v_c then 'ok' else 'fail' end; expected := v_c; actual := v_a;
    detail := jsonb_build_object('ledger_630', v_a, 'return_tax_expense', v_c);
  end if;
  title := 'Gasto por impuesto (630) = el de la declaración del Impuesto sobre Sociedades';
  title_en := 'Income tax expense (630) = the corporate income tax return';
  return next;
end $function$
;

-- 0134 · v0.95.0 · la 4309 y las subcuentas de retención no cuentan para numerar al siguiente tercero
CREATE OR REPLACE FUNCTION erp.create_partner(p_company uuid, p_type text, p_name text, p_vat_no text DEFAULT NULL::text, p_territory text DEFAULT NULL::text, p_account_no text DEFAULT NULL::text, p_email text DEFAULT NULL::text)
 RETURNS TABLE(partner_id uuid, account_no text)
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  v_digits     smallint;
  v_territory  text;
  v_prefix     text := erp.partner_control_account(p_type);
  v_no         text;
  v_account    erp.gl_accounts;
  v_partner    uuid;
  v_next       bigint;
begin
  if v_prefix is null then
    raise exception 'Invalid partner type: %', p_type;
  end if;
  if not erp.can_write(p_company) then
    raise exception 'No permission to create partners in this company';
  end if;

  select posting_account_digits, tax_territory into v_digits, v_territory
  from erp.companies where id = p_company;

  -- 1) Subcuenta: la indicada o la siguiente libre
  if p_account_no is not null and btrim(p_account_no) <> '' then
    v_no := regexp_replace(p_account_no, '\s', '', 'g');
    if left(v_no, length(v_prefix)) <> v_prefix then
      raise exception 'Account % must start with % for this partner type', v_no, v_prefix;
    end if;
  else
    select coalesce(max(g.account_no::bigint), (v_prefix || repeat('0', v_digits - length(v_prefix)))::bigint) + 1
      into v_next
    from erp.gl_accounts g
    where g.company_id = p_company and g.account_type = 'posting'
      and g.account_no like v_prefix || '%' and length(g.account_no) = v_digits
      -- 0134: ni las de retención de garantía (5 y 6) ni las pendientes de formalizar (9), que no son de un tercero
      and not (v_digits >= 7 and substr(g.account_no, 4, 1) in ('5', '6', '9')
               and not exists (select 1 from erp.business_partners bp where bp.gl_account_id = g.id));
    v_no := lpad(v_next::text, v_digits, '0');
    if left(v_no, length(v_prefix)) <> v_prefix then
      raise exception 'No free accounts left under %', v_prefix;
    end if;
  end if;

  select * into v_account from erp.gl_accounts g where g.company_id = p_company and g.account_no = v_no;
  if found then
    if v_account.account_type <> 'posting' then
      raise exception 'Account % is a heading account', v_no;
    end if;
    if exists (select 1 from erp.business_partners where gl_account_id = v_account.id) then
      raise exception 'Account % already belongs to another partner', v_no;
    end if;
  else
    insert into erp.gl_accounts (company_id, account_no, name, account_type, template_account, account_category)
    values (p_company, v_no, btrim(p_name), 'posting', '', '')          -- el trigger valida y rellena la cuenta madre
    returning * into v_account;
  end if;

  -- 2) Tercero (por defecto, del mismo territorio que la empresa)
  insert into erp.business_partners (company_id, partner_type, vat_registration_no, name, tax_territory, gl_account_id, email)
  values (p_company, p_type, p_vat_no, p_name, coalesce(p_territory, v_territory), v_account.id, nullif(btrim(p_email), ''))
  returning id into v_partner;

  -- Si la subcuenta ya existía, toma el nombre del tercero
  update erp.gl_accounts set name = btrim(p_name) where id = v_account.id and name <> btrim(p_name);

  return query select v_partner, v_no;
exception
  when unique_violation then
    raise exception 'A % with tax ID % already exists in this company', p_type, erp.normalize_tax_id(p_vat_no);
end $function$
;

-- 0134 · v0.95.0 · la venta con inversión del sujeto pasivo se activa con el primer contrato que la usa
CREATE OR REPLACE FUNCTION erp.setup_taxes(p_company uuid, p_tax_type text DEFAULT NULL::text)
 RETURNS TABLE(tax_code text, account_role text, account_no text, status text)
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  v_type    text;
  v_digits  smallint;
  v_territory text;
  v_tax     text;      -- 'IVA' / 'IGIC' para los nombres
  v_mid     text;      -- 0 = IVA, 1 = IGIC (4.º dígito de la subcuenta)
  t         erp.tax_codes;
  v_suffix  text;
  v_in      uuid;
  v_out     uuid;
  v_status  text;
  v_no      text;
  v_pay     uuid;
  v_rec     uuid;
begin
  if not erp.is_admin(p_company) then
    raise exception 'Only the company admin can configure taxes';
  end if;
  select posting_account_digits, tax_territory into v_digits, v_territory from erp.companies where id = p_company;
  v_type := coalesce(p_tax_type, case v_territory when 'canary_islands' then 'IGIC' else 'VAT' end);
  if v_type not in ('VAT', 'IGIC') then
    raise exception 'Invalid tax type: %', v_type;
  end if;
  v_tax := case v_type when 'VAT' then 'IVA' else 'IGIC' end;
  v_mid := case v_type when 'VAT' then '0' else '1' end;

  -- 1) Un registro por tipo vigente hoy
  for t in
    select * from erp.tax_codes c
    where c.tax_type = v_type and c.valid_from <= current_date
      and (c.valid_to is null or c.valid_to >= current_date)
      and c.rate_category <> 'reverse_charge_sale'   -- 0134
    order by c.rate_pct
  loop
    if exists (select 1 from erp.tax_setup s where s.company_id = p_company and s.tax_code = t.code) then
      tax_code := t.code; account_role := null; account_no := null; status := 'existing';
      return next;
      continue;
    end if;

    v_in := null; v_out := null;
    if t.rate_pct > 0 then
      v_suffix := lpad(case when t.rate_pct = trunc(t.rate_pct) then t.rate_pct::int::text
                            else (t.rate_pct * 10)::int::text end, v_digits - 4, '0');

      v_no := '472' || v_mid || v_suffix;
      v_status := 'linked';
      select e.status, e.account_id into v_status, v_in
      from erp.ensure_tax_account(p_company, v_no,
             v_tax || ' soportado ' || erp.tax_rate_text(t.rate_pct) || '%',
             'Input ' || v_type || ' ' || trim(trailing '.' from trim(trailing '0' from t.rate_pct::text)) || '%',
             v_status) e;
      tax_code := t.code; account_role := 'input'; account_no := v_no; status := v_status;
      return next;

      v_no := '477' || v_mid || v_suffix;
      v_status := 'linked';
      select e.status, e.account_id into v_status, v_out
      from erp.ensure_tax_account(p_company, v_no,
             v_tax || ' repercutido ' || erp.tax_rate_text(t.rate_pct) || '%',
             'Output ' || v_type || ' ' || trim(trailing '.' from trim(trailing '0' from t.rate_pct::text)) || '%',
             v_status) e;
      tax_code := t.code; account_role := 'output'; account_no := v_no; status := v_status;
      return next;
    else
      tax_code := t.code; account_role := null; account_no := null; status := 'no_tax_amount';
      return next;
    end if;

    insert into erp.tax_setup (company_id, tax_code, input_account_id, output_account_id)
    values (p_company, t.code, v_in, v_out);
  end loop;

  -- 2) Cuentas de la liquidación
  if not exists (select 1 from erp.tax_settlement_setup s where s.company_id = p_company and s.tax_type = v_type) then
    v_no := '4750' || lpad(case v_type when 'VAT' then '1' else '2' end, v_digits - 4, '0');
    v_status := 'linked';
    select e.status, e.account_id into v_status, v_pay
    from erp.ensure_tax_account(p_company, v_no,
           case v_type when 'VAT' then 'Hacienda Pública, acreedora por IVA' else 'Hacienda Canaria, acreedora por IGIC' end,
           case v_type when 'VAT' then 'VAT payable' else 'IGIC payable (Canary Tax Agency)' end, v_status) e;
    tax_code := v_type; account_role := 'payable'; account_no := v_no; status := v_status;
    return next;

    v_no := '4700' || lpad(case v_type when 'VAT' then '1' else '2' end, v_digits - 4, '0');
    v_status := 'linked';
    select e.status, e.account_id into v_status, v_rec
    from erp.ensure_tax_account(p_company, v_no,
           case v_type when 'VAT' then 'Hacienda Pública, deudora por IVA' else 'Hacienda Canaria, deudora por IGIC' end,
           case v_type when 'VAT' then 'VAT receivable' else 'IGIC receivable (Canary Tax Agency)' end, v_status) e;
    tax_code := v_type; account_role := 'receivable'; account_no := v_no; status := v_status;
    return next;

    insert into erp.tax_settlement_setup (company_id, tax_type, payable_account_id, receivable_account_id)
    values (p_company, v_type, v_pay, v_rec);
  else
    tax_code := v_type; account_role := 'settlement'; account_no := null; status := 'existing';
    return next;
  end if;
end $function$
;

-- 0134 · v0.95.0 · la venta con inversión del sujeto pasivo: solo informa
CREATE OR REPLACE FUNCTION erp.tax_form_lines(p_company uuid, p_tax_type text, p_from date, p_to date)
 RETURNS TABLE(kind text, rate numeric, base numeric, quota numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with t as (   -- cada línea de impuesto de las facturas del periodo
    select r.*, i.id as inv_id
    from erp.v_invoice_register r join erp.invoices i on i.id = r.invoice_id
    where r.company_id = p_company and r.tax_type = p_tax_type and r.posting_date between p_from and p_to
  ),
  cls as (      -- clase de cada línea de la factura: inversión · servicio · bienes (por su cuenta y su importe)
    select l.invoice_id, l.tax_code,
           case when g.account_no ~ '^2[12]' and l.amount >= 3005.06 then 'inv'
                when g.account_no ~ '^62' then 'serv' else 'cur' end as cl,
           sum(l.amount * l.sign) as amt
    from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id
    where l.company_id = p_company and l.invoice_id in (select inv_id from t)
    group by 1, 2, 3
  ),
  split as (    -- la base de cada clase y su parte de la cuota (la última clase se lleva el redondeo)
    select t.*, c.cl, c.amt,
           case when t.tax_base = 0 then 0 else round(t.tax_amount * c.amt / t.tax_base, 2) end as q,
           case when t.tax_base = 0 then 0 else round(t.deductible_amount * c.amt / t.tax_base, 2) end as dq,
           row_number() over (partition by t.invoice_id, t.tax_code order by c.cl desc) as rn,
           count(*) over (partition by t.invoice_id, t.tax_code) as n,
           sum(case when t.tax_base = 0 then 0 else round(t.tax_amount * c.amt / t.tax_base, 2) end)
             over (partition by t.invoice_id, t.tax_code) as q_sum,
           sum(case when t.tax_base = 0 then 0 else round(t.deductible_amount * c.amt / t.tax_base, 2) end)
             over (partition by t.invoice_id, t.tax_code) as dq_sum
    from t join cls c on c.invoice_id = t.invoice_id and c.tax_code = t.tax_code
  ),
  s as (
    select split.*, q + case when rn = 1 then tax_amount - q_sum else 0 end as quota_c,
                    dq + case when rn = 1 then deductible_amount - dq_sum else 0 end as ded_c
    from split
  )
  -- VENTAS
  select case when t.document_kind = 'credit_memo' then 'out_mod' else 'out_rate' end, t.rate_pct, t.tax_base, t.tax_amount
  from t where t.invoice_type = 'sale'
    and t.rate_category not in ('intra_eu', 'export', 'not_subject', 'exempt', 'retail_surcharge', 'reverse_charge_sale')
  union all
  select case when t.document_kind = 'credit_memo' then 'out_re_mod' else 'out_re' end, c.equivalence_surcharge_pct, t.tax_base, t.surcharge_amount
  from t join erp.tax_codes c on c.code = t.tax_code where t.invoice_type = 'sale' and t.surcharge_amount <> 0
  union all
  select case t.rate_category when 'intra_eu' then 'info_eu' when 'export' then 'info_exp' when 'not_subject' then 'info_ns'
                              when 'exempt' then 'info_exempt' when 'reverse_charge_sale' then 'info_isp' else 'info_re_retail' end, t.rate_pct, t.tax_base, 0
  from t where t.invoice_type = 'sale' and t.rate_category in ('intra_eu', 'export', 'not_subject', 'exempt', 'retail_surcharge', 'reverse_charge_sale')
  union all
  -- entregas de bienes de inversión (venta de un activo: la línea a la cuenta 2x), para el volumen de operaciones
  select 'asset_sale', null, sum(l.amount * l.sign), 0
  from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id join t on t.inv_id = l.invoice_id and t.tax_code = l.tax_code
  where t.invoice_type = 'sale' and g.account_no like '2%'
  group by l.invoice_id, l.tax_code
  union all
  -- COMPRAS: la cuota que DEVENGA la empresa (adquisición intracomunitaria e inversión del sujeto pasivo)
  select case when s.document_kind = 'credit_memo' then 'out_mod'
              when s.rate_category = 'reverse_charge' then 'out_isp'
              when s.cl = 'serv' then 'out_aib_serv' else 'out_aib_goods' end, s.rate_pct, s.amt, s.quota_c
  from s where s.invoice_type = 'purchase' and s.rate_category in ('intra_eu_acquisition', 'reverse_charge')
  union all
  -- COMPRAS: la cuota DEDUCIBLE (tras la prorrata), con su base en la misma proporción
  select case when s.document_kind = 'credit_memo' then 'in_mod'
              when s.rate_category = 'intra_eu_acquisition' then case s.cl when 'inv' then 'in_aib_inv' when 'serv' then 'in_aib_serv' else 'in_aib_cur' end
              else case s.cl when 'inv' then 'in_inv' else 'in_cur' end end,
         s.rate_pct,
         case when s.quota_c = 0 then s.amt else round(s.amt * s.ded_c / s.quota_c, 2) end, s.ded_c
  from s where s.invoice_type = 'purchase' and s.ded_c <> 0
  union all
  -- regularización de la prorrata (4T)
  select 'pro_rata', pr.definitive_pct, null, pr.regularization_amount
  from erp.pro_rata pr join erp.journal_entries je on je.id = pr.entry_id
  where pr.company_id = p_company and pr.tax_type = p_tax_type and je.posting_date between p_from and p_to;
$function$
;

-- 0134 · v0.95.0 · la venta con inversión del sujeto pasivo, en la información y en el volumen de operaciones (casilla sin comprobar)
CREATE OR REPLACE FUNCTION erp.tax_form_boxes(p_company uuid, p_year integer, p_quarter integer DEFAULT NULL::integer)
 RETURNS TABLE(sort integer, form text, section text, box text, concept text, concept_en text, kind text, amount numeric)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
#variable_conflict use_column
declare
  v_type text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  v_from date; v_to date; v_form text; v_annual boolean := p_quarter is null;
  v_n int := 0;
  r record; v_slot int; v_dev numeric; v_ded numeric; v_res numeric; v_carry numeric; v_applied numeric; v_set erp.tax_settlements;
  v_x numeric; v_y numeric; v_l jsonb; v_out jsonb := '[]';
begin
  if v_type is null then return; end if;
  if p_quarter is not null and p_quarter not between 1 and 4 then raise exception 'Invalid quarter: %', p_quarter; end if;
  v_from := erp.quarter_start(p_year, coalesce(p_quarter, 1));
  v_to := erp.quarter_end(p_year, coalesce(p_quarter, 4));
  v_form := case when v_type = 'VAT' then case when v_annual then '390' else '303' end else case when v_annual then '425' else '420' end end;
  -- las líneas clasificadas, una vez (las sumas de cada casilla se hacen sobre ellas)
  v_l := coalesce((select jsonb_agg(to_jsonb(x)) from erp.tax_form_lines(p_company, v_type, v_from, v_to) x), '[]');

  if v_form in ('303', '390') then
    -- ===================== IVA devengado =====================
    for r in select * from (values
        (0::numeric,  '150', '151', '152', '700', '701'),
        (4::numeric,  '01',  '02',  '03',  '01',  '02'),
        (10::numeric, '04',  '05',  '06',  '03',  '04'),
        (21::numeric, '07',  '08',  '09',  '05',  '06')) as x(rate, b303, t303, q303, b390, q390) loop
      select coalesce(sum(l.base), 0), coalesce(sum(l.quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as l(kind text, rate numeric, base numeric, quota numeric) where l.kind = 'out_rate' and l.rate = r.rate;
      if r.rate = 0 and v_x = 0 then continue; end if;
      v_n := v_n + 1;
      if v_form = '303' then
        v_out := v_out || jsonb_build_array(erp.tf_row(v_n * 10, 'devengado', r.b303, 'Régimen general al ' || erp.pct_text(r.rate, 'es') || ' %: base imponible', 'General regime at ' || erp.pct_text(r.rate, 'en') || ' %: tax base', 'base', v_x), erp.tf_row(v_n * 10 + 1, 'devengado', r.t303, 'Tipo', 'Rate', 'rate', r.rate), erp.tf_row(v_n * 10 + 2, 'devengado', r.q303, 'Cuota', 'Tax', 'quota', v_y));
      else
        v_out := v_out || jsonb_build_array(erp.tf_row(v_n * 10, 'devengado', r.b390, 'Régimen ordinario al ' || erp.pct_text(r.rate, 'es') || ' %: base imponible', 'Ordinary regime at ' || erp.pct_text(r.rate, 'en') || ' %: tax base', 'base', v_x), erp.tf_row(v_n * 10 + 2, 'devengado', r.q390, 'Cuota', 'Tax', 'quota', v_y));
      end if;
    end loop;
    -- adquisiciones intracomunitarias e inversión del sujeto pasivo
    if v_form = '303' then
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind in ('out_aib_goods', 'out_aib_serv');
      v_out := v_out || jsonb_build_array(erp.tf_row(100, 'devengado', '10', 'Adquisiciones intracomunitarias de bienes y servicios: base', 'Intra-EU acquisitions of goods and services: base', 'base', v_x), erp.tf_row(101, 'devengado', '11', 'Adquisiciones intracomunitarias: cuota', 'Intra-EU acquisitions: tax', 'quota', v_y));
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_isp';
      v_out := v_out || jsonb_build_array(erp.tf_row(102, 'devengado', '12', 'Otras operaciones con inversión del sujeto pasivo: base', 'Other reverse-charge operations: base', 'base', v_x), erp.tf_row(103, 'devengado', '13', 'Inversión del sujeto pasivo: cuota', 'Reverse charge: tax', 'quota', v_y));
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_mod';
      v_out := v_out || jsonb_build_array(erp.tf_row(104, 'devengado', '14', 'Modificación de bases y cuotas (rectificativas): base', 'Modified bases and taxes (credit memos): base', 'base', v_x), erp.tf_row(105, 'devengado', '15', 'Modificación de bases y cuotas: cuota', 'Modified bases and taxes: tax', 'quota', v_y));
    else
      for r in select * from (values (4::numeric, '21', '22', '545', '546'), (10::numeric, '23', '24', '547', '548'), (21::numeric, '25', '26', '551', '552'))
                              as x(rate, bg, qg, bs, qs) loop
        select coalesce(sum(base) filter (where kind = 'out_aib_goods'), 0), coalesce(sum(quota) filter (where kind = 'out_aib_goods'), 0)
          into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where rate = r.rate;
        if v_x <> 0 or v_y <> 0 then
          v_out := v_out || jsonb_build_array(erp.tf_row(110 + r.rate::int, 'devengado', r.bg, 'Adquisiciones intracomunitarias de bienes al ' || erp.pct_text(r.rate, 'es') || ' %: base', 'Intra-EU acquisitions of goods at ' || erp.pct_text(r.rate, 'en') || ' %: base', 'base', v_x), erp.tf_row(110 + r.rate::int, 'devengado', r.qg, 'Cuota', 'Tax', 'quota', v_y));
        end if;
        select coalesce(sum(base) filter (where kind = 'out_aib_serv'), 0), coalesce(sum(quota) filter (where kind = 'out_aib_serv'), 0)
          into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where rate = r.rate;
        if v_x <> 0 or v_y <> 0 then
          v_out := v_out || jsonb_build_array(erp.tf_row(140 + r.rate::int, 'devengado', r.bs, 'Adquisiciones intracomunitarias de servicios al ' || erp.pct_text(r.rate, 'es') || ' %: base', 'Intra-EU acquisitions of services at ' || erp.pct_text(r.rate, 'en') || ' %: base', 'base', v_x), erp.tf_row(140 + r.rate::int, 'devengado', r.qs, 'Cuota', 'Tax', 'quota', v_y));
        end if;
      end loop;
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_isp';
      v_out := v_out || jsonb_build_array(erp.tf_row(170, 'devengado', '27', 'Otros supuestos de inversión del sujeto pasivo: base', 'Other reverse-charge cases: base', 'base', v_x), erp.tf_row(171, 'devengado', '28', 'Cuota', 'Tax', 'quota', v_y));
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_mod';
      v_out := v_out || jsonb_build_array(erp.tf_row(172, 'devengado', '29', 'Modificación de bases y cuotas: base', 'Modified bases and taxes: base', 'base', v_x), erp.tf_row(173, 'devengado', '30', 'Cuota', 'Tax', 'quota', v_y));
    end if;
    -- recargo de equivalencia
    for r in select * from (values (0.5::numeric, '168', '170', '35', '36'), (1.4::numeric, '19', '21', '599', '600'),
                                   (5.2::numeric, '22', '24', '601', '602'), (1.75::numeric, '156', '158', '41', '42')) as x(rate, b303, q303, b390, q390) loop
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_re' and rate = r.rate;
      if v_x = 0 and v_y = 0 then continue; end if;
      v_out := v_out || jsonb_build_array(erp.tf_row(200 + (r.rate * 10)::int, 'devengado', case v_form when '303' then r.b303 else r.b390 end,
                                 'Recargo de equivalencia al ' || erp.pct_text(r.rate, 'es') || ' %: base', 'Equivalence surcharge at ' || erp.pct_text(r.rate, 'en') || ' %: base', 'base', v_x), erp.tf_row(201 + (r.rate * 10)::int, 'devengado', case v_form when '303' then r.q303 else r.q390 end, 'Cuota', 'Tax', 'quota', v_y));
    end loop;
    select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_re_mod';
    if v_x <> 0 or v_y <> 0 then
      v_out := v_out || jsonb_build_array(erp.tf_row(290, 'devengado', case v_form when '303' then '25' else '43' end, 'Modificación de recargo de equivalencia: base', 'Modified equivalence surcharge: base', 'base', v_x), erp.tf_row(291, 'devengado', case v_form when '303' then '26' else '44' end, 'Cuota', 'Tax', 'quota', v_y));
    end if;
    select coalesce(sum(quota), 0) into v_dev from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind in ('out_rate', 'out_mod', 'out_aib_goods', 'out_aib_serv', 'out_isp', 'out_re', 'out_re_mod');
    v_out := v_out || jsonb_build_array(erp.tf_row(299, 'devengado', case v_form when '303' then '27' else '47' end, 'Total cuota devengada', 'Total output tax', 'amount', v_dev));

    -- ===================== IVA deducible =====================
    if v_form = '303' then
      for r in select * from (values (300, 'in_cur', '28', '29', 'Operaciones interiores corrientes', 'Domestic current purchases'),
                                     (302, 'in_inv', '30', '31', 'Operaciones interiores con bienes de inversión', 'Domestic capital goods'),
                                     (304, 'imp_cur', '32', '33', 'Importaciones de bienes corrientes', 'Imports of current goods'),
                                     (306, 'imp_inv', '34', '35', 'Importaciones de bienes de inversión', 'Imports of capital goods'),
                                     (308, 'aib_cur', '36', '37', 'Adquisiciones intracomunitarias de bienes y servicios corrientes', 'Intra-EU acquisitions of current goods and services'),
                                     (310, 'in_aib_inv', '38', '39', 'Adquisiciones intracomunitarias de bienes de inversión', 'Intra-EU acquisitions of capital goods'),
                                     (312, 'in_mod', '40', '41', 'Rectificación de deducciones', 'Corrected deductions')) as x(s, k, b, q, c, ce) loop
        select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric)
        where kind = r.k or (r.k = 'aib_cur' and kind in ('in_aib_cur', 'in_aib_serv'));
        v_out := v_out || jsonb_build_array(erp.tf_row(r.s, 'deducible', r.b, r.c || ': base', r.ce || ': base', 'base', v_x), erp.tf_row(r.s + 1, 'deducible', r.q, r.c || ': cuota deducible', r.ce || ': deductible tax', 'quota', v_y));
      end loop;
      select coalesce(sum(quota), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'pro_rata';
      v_out := v_out || jsonb_build_array(erp.tf_row(344, 'deducible', '44', 'Regularización por la prorrata definitiva', 'Final pro rata adjustment', 'quota', v_x));
    else
      -- 390: por tipo (como el impreso) y los totales
      for r in select * from (values
          ('in_cur',      4::numeric, '190', '191'), ('in_cur', 10, '603', '604'), ('in_cur', 21, '605', '606'),
          ('in_inv',      4, '196', '197'), ('in_inv', 10, '611', '612'), ('in_inv', 21, '613', '614'),
          ('in_aib_cur',  4, '214', '215'), ('in_aib_cur', 10, '627', '628'), ('in_aib_cur', 21, '629', '630'),
          ('in_aib_inv',  4, '220', '221'), ('in_aib_inv', 10, '631', '632'), ('in_aib_inv', 21, '633', '634'),
          ('in_aib_serv', 4, '587', '588'), ('in_aib_serv', 10, '635', '636'), ('in_aib_serv', 21, '637', '638')) as x(k, rate, b, q) loop
        select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = r.k and rate = r.rate;
        if v_x = 0 and v_y = 0 then continue; end if;
        v_out := v_out || jsonb_build_array(erp.tf_row(300 + v_n, 'deducible', r.b, (select case r.k when 'in_cur' then 'Interiores corrientes' when 'in_inv' then 'Interiores, bienes de inversión'
            when 'in_aib_cur' then 'Adquisiciones intracomunitarias de bienes corrientes' when 'in_aib_inv' then 'Adquisiciones intracomunitarias de bienes de inversión'
            else 'Adquisiciones intracomunitarias de servicios' end) || ' al ' || erp.pct_text(r.rate, 'es') || ' %: base',
            (select case r.k when 'in_cur' then 'Domestic current' when 'in_inv' then 'Domestic capital goods' when 'in_aib_cur' then 'Intra-EU current goods'
            when 'in_aib_inv' then 'Intra-EU capital goods' else 'Intra-EU services' end) || ' at ' || erp.pct_text(r.rate, 'en') || ' %: base', 'base', v_x), erp.tf_row(301 + v_n, 'deducible', r.q, 'Cuota deducible', 'Deductible tax', 'quota', v_y));
        v_n := v_n + 2;
      end loop;
      for r in select * from (values (360, 'in_cur', '48', '49', 'Total operaciones interiores corrientes', 'Total domestic current purchases'),
                                     (362, 'in_inv', '50', '51', 'Total operaciones interiores con bienes de inversión', 'Total domestic capital goods'),
                                     (364, 'in_aib_cur', '56', '57', 'Total adquisiciones intracomunitarias de bienes corrientes', 'Total intra-EU current goods'),
                                     (366, 'in_aib_inv', '58', '59', 'Total adquisiciones intracomunitarias de bienes de inversión', 'Total intra-EU capital goods'),
                                     (368, 'in_aib_serv', '597', '598', 'Total adquisiciones intracomunitarias de servicios', 'Total intra-EU services'),
                                     (370, 'in_mod', '639', '62', 'Rectificación de deducciones', 'Corrected deductions')) as x(s, k, b, q, c, ce) loop
        select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = r.k;
        v_out := v_out || jsonb_build_array(erp.tf_row(r.s, 'deducible', r.b, r.c || ': base', r.ce || ': base', 'base', v_x), erp.tf_row(r.s + 1, 'deducible', r.q, 'Cuota deducible', 'Deductible tax', 'quota', v_y));
      end loop;
      select coalesce(sum(quota), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'pro_rata';
      v_out := v_out || jsonb_build_array(erp.tf_row(380, 'deducible', '522', 'Regularización por la prorrata definitiva', 'Final pro rata adjustment', 'quota', v_x));
    end if;
    select coalesce(sum(quota), 0) into v_ded from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind like 'in\_%' or kind = 'pro_rata';
    v_res := v_dev - v_ded;
    v_out := v_out || jsonb_build_array(erp.tf_row(399, 'deducible', case v_form when '303' then '45' else '64' end, 'Total a deducir', 'Total deductible', 'amount', v_ded), erp.tf_row(400, 'resultado', case v_form when '303' then '46' else '65' end, 'Resultado del régimen general', 'General regime result', 'amount', v_res));
  else
    -- ===================== IGIC (420 / 425) =====================
    v_slot := 0;
    for r in select l.rate, sum(l.base) as b, sum(l.quota) as q from jsonb_to_recordset(v_l) as l(kind text, rate numeric, base numeric, quota numeric) where l.kind = 'out_rate' group by l.rate order by l.rate loop
      v_slot := v_slot + 1;
      v_out := v_out || jsonb_build_array(erp.tf_row(v_slot * 10, 'devengado', case when v_slot <= 6 then lpad((v_slot * 3 - 2)::text, 2, '0') else '—' end, 'Régimen general al ' || erp.pct_text(r.rate, 'es') || ' %: base imponible', 'General regime at ' || erp.pct_text(r.rate, 'en') || ' %: tax base', 'base', r.b), erp.tf_row(v_slot * 10 + 1, 'devengado', case when v_slot <= 6 then lpad((v_slot * 3 - 1)::text, 2, '0') else '—' end, 'Tipo', 'Rate', 'rate', r.rate), erp.tf_row(v_slot * 10 + 2, 'devengado', case when v_slot <= 6 then lpad((v_slot * 3)::text, 2, '0') else '—' end, 'Cuota', 'Tax', 'quota', r.q));
    end loop;
    if v_annual then
      select coalesce(sum(base), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_rate';
      v_out := v_out || jsonb_build_array(erp.tf_row(95, 'devengado', '74', 'Total bases imponibles del régimen general', 'Total general regime tax bases', 'base', v_x));
    end if;
    select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind in ('out_isp', 'out_aib_goods', 'out_aib_serv');
    v_out := v_out || jsonb_build_array(erp.tf_row(100, 'devengado', case when v_annual then '75' else '19' end, 'Adquisiciones con inversión del sujeto pasivo: base', 'Reverse-charge acquisitions: base', 'base', v_x), erp.tf_row(101, 'devengado', case when v_annual then '76' else '20' end, 'Cuota', 'Tax', 'quota', v_y));
    select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_mod';
    v_out := v_out || jsonb_build_array(erp.tf_row(102, 'devengado', case when v_annual then '70' else '21' end, 'Modificación de bases y cuotas (rectificativas): base', 'Modified bases and taxes (credit memos): base', 'base', v_x), erp.tf_row(103, 'devengado', case when v_annual then '71' else '22' end, 'Cuota', 'Tax', 'quota', v_y));
    select coalesce(sum(quota), 0) into v_dev from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind in ('out_rate', 'out_mod', 'out_isp', 'out_aib_goods', 'out_aib_serv');
    v_out := v_out || jsonb_build_array(erp.tf_row(199, 'devengado', case when v_annual then '79' else '25' end, 'Total cuotas devengadas', 'Total output tax', 'amount', v_dev));
    for r in select * from (values (300, array['in_cur', 'in_aib_cur', 'in_aib_serv'], '26', '27', '80', '81', 'Adquisiciones interiores de bienes y servicios corrientes', 'Domestic current purchases'),
                                   (302, array['in_inv', 'in_aib_inv'], '28', '29', '82', '83', 'Adquisiciones interiores de bienes de inversión', 'Domestic capital goods'),
                                   (304, array['imp_cur'], '30', '31', '84', '85', 'Importaciones de bienes corrientes', 'Imports of current goods'),
                                   (306, array['imp_inv'], '32', '33', '86', '87', 'Importaciones de bienes de inversión', 'Imports of capital goods'),
                                   (308, array['in_mod'], '34', '35', '88', '89', 'Rectificación de deducciones', 'Corrected deductions')) as x(s, ks, b, q, ba, qa, c, ce) loop
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = any (r.ks);
      v_out := v_out || jsonb_build_array(erp.tf_row(r.s, 'deducible', case when v_annual then r.ba else r.b end, r.c || ': base', r.ce || ': base', 'base', v_x), erp.tf_row(r.s + 1, 'deducible', case when v_annual then r.qa else r.q end, r.c || ': cuota deducible', r.ce || ': deductible tax', 'quota', v_y));
    end loop;
    select coalesce(sum(quota), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'pro_rata';
    v_out := v_out || jsonb_build_array(erp.tf_row(344, 'deducible', case when v_annual then '93' else '39' end, 'Regularización por la prorrata definitiva', 'Final pro rata adjustment', 'quota', v_x));
    select coalesce(sum(quota), 0) into v_ded from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind like 'in\_%' or kind = 'pro_rata';
    v_res := v_dev - v_ded;
    v_out := v_out || jsonb_build_array(erp.tf_row(399, 'deducible', case when v_annual then '94' else '40' end, 'Total cuotas deducibles', 'Total deductible tax', 'amount', v_ded), erp.tf_row(400, 'resultado', case when v_annual then '95' else '41' end, 'Diferencia (devengadas − deducibles)', 'Difference (output − deductible)', 'amount', v_res));
  end if;

  -- ===================== Resultado y compensación =====================
  -- cuotas a compensar de periodos anteriores, como la liquidación (0012)
  select coalesce(sum(case when s.outcome = 'carry_forward' then -s.final_result else 0 end), 0) - coalesce(sum(s.carry_applied), 0)
    into v_carry
  from erp.tax_settlements s
  where s.company_id = p_company and s.tax_type = v_type and s.status = 'posted' and (s.year, s.quarter) < (p_year, coalesce(p_quarter, 1));
  if not v_annual then
    select * into v_set from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type and s.year = p_year
      and s.quarter = p_quarter and s.status = 'posted';
    v_applied := case when v_set.id is not null then v_set.carry_applied else least(greatest(v_res, 0), v_carry) end;
    if v_form = '303' then
      v_out := v_out || jsonb_build_array(erp.tf_row(410, 'resultado', '64', 'Suma de resultados', 'Sum of results', 'amount', v_res), erp.tf_row(411, 'resultado', '65', '% atribuible a la Administración del Estado', '% attributable to the State', 'pct', 100), erp.tf_row(412, 'resultado', '66', 'Atribuible a la Administración del Estado', 'Attributable to the State', 'amount', v_res), erp.tf_row(413, 'resultado', '110', 'Cuotas a compensar pendientes de periodos anteriores', 'Credit pending from previous periods', 'amount', v_carry), erp.tf_row(414, 'resultado', '78', 'Cuotas a compensar aplicadas en este periodo', 'Credit applied in this period', 'amount', v_applied), erp.tf_row(415, 'resultado', '87', 'Cuotas a compensar pendientes para periodos posteriores', 'Credit carried to later periods', 'amount', v_carry - v_applied), erp.tf_row(416, 'resultado', '69', 'Resultado', 'Result', 'amount', v_res - v_applied), erp.tf_row(417, 'resultado', '71', 'Resultado de la liquidación (a ingresar si es positivo; a compensar o devolver si es negativo)', 'Return result (payable if positive; to carry forward or refund if negative)', 'amount', v_res - v_applied));
    else
      v_out := v_out || jsonb_build_array(erp.tf_row(413, 'resultado', '43', 'Cuotas a compensar de periodos anteriores (aplicadas)', 'Credit from previous periods (applied)', 'amount', v_applied), erp.tf_row(416, 'resultado', '45', 'Resultado de la autoliquidación (a ingresar si es positivo; a compensar o devolver si es negativo)', 'Return result (payable if positive; to carry forward or refund if negative)', 'amount', v_res - v_applied));
    end if;
    -- información adicional
    for r in select * from (values ('info_eu', '59', '—', 'Entregas intracomunitarias exentas', 'Exempt intra-EU supplies'),
                                   ('info_exp', '60', '46', 'Exportaciones y operaciones asimiladas', 'Exports and similar operations'),
                                   ('info_isp', '—', '—', 'Ventas con inversión del sujeto pasivo: las declara el cliente (casilla por comprobar)', 'Sales under the reverse charge: declared by the customer (box to be checked)'),   -- 0134
                                   ('info_ns', '120', '47', 'Operaciones no sujetas por reglas de localización', 'Not subject (place-of-supply rules)')) as x(k, b303, b420, c, ce) loop
      select coalesce(sum(base), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = r.k;
      if v_x = 0 or (v_form = '420' and r.b420 = '—' and r.k <> 'info_isp') then continue; end if;
      v_out := v_out || jsonb_build_array(erp.tf_row(500 + v_n, 'informacion', case v_form when '303' then r.b303 else r.b420 end, r.c, r.ce, 'base', v_x));
      v_n := v_n + 1;
    end loop;
  else
    -- resumen anual: compensación del ejercicio anterior, resultado y lo ya liquidado en los trimestres
    v_out := v_out || jsonb_build_array(erp.tf_row(410, 'resultado', case v_form when '390' then '84' else '113' end, 'Suma de resultados', 'Sum of results', 'amount', v_res), erp.tf_row(411, 'resultado', case v_form when '390' then '85' else '114' end, 'Compensación de cuotas del ejercicio anterior', 'Credit from the previous year', 'amount', v_carry), erp.tf_row(412, 'resultado', case v_form when '390' then '86' else '115' end, 'Resultado de la liquidación anual', 'Annual return result', 'amount', v_res - v_carry));
    select coalesce(sum(s.final_result) filter (where s.outcome = 'payable'), 0),
           coalesce(-sum(s.final_result) filter (where s.quarter = 4 and s.outcome = 'carry_forward'), 0),
           coalesce(-sum(s.final_result) filter (where s.quarter = 4 and s.outcome = 'refund'), 0)
      into v_x, v_y, v_applied
    from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type and s.year = p_year and s.status = 'posted';
    v_out := v_out || jsonb_build_array(erp.tf_row(420, 'resultado', case v_form when '390' then '95' else '116' end, 'Total de ingresos de las autoliquidaciones del año', 'Total paid in the year''s returns', 'amount', v_x), erp.tf_row(421, 'resultado', case v_form when '390' then '97' else '118' end, 'A compensar (última autoliquidación)', 'To carry forward (last return)', 'amount', v_y), erp.tf_row(422, 'resultado', case v_form when '390' then '98' else '119' end, 'A devolver (última autoliquidación)', 'To refund (last return)', 'amount', v_applied));
    -- volumen de operaciones
    select coalesce(sum(base) filter (where kind in ('out_rate', 'out_mod')), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric);
    v_out := v_out || jsonb_build_array(erp.tf_row(600, 'volumen', case v_form when '390' then '99' else '120' end, 'Operaciones en régimen general', 'Operations under the general regime', 'base', v_x));
    for r in select * from (values ('info_eu', '103', '—', 'Entregas intracomunitarias exentas', 'Exempt intra-EU supplies'),
                                   ('info_exp', '104', '122', 'Exportaciones y otras operaciones exentas con derecho a deducción', 'Exports and other exempt operations with deduction'),
                                   ('info_exempt', '105', '126', 'Operaciones exentas sin derecho a deducción', 'Exempt operations without deduction'),
                                   ('info_re_retail', '102', '—', 'Operaciones en régimen especial del recargo de equivalencia', 'Operations under the equivalence surcharge regime'),
                                   ('info_isp', '—', '—', 'Ventas con inversión del sujeto pasivo (casilla por comprobar)', 'Sales under the reverse charge (box to be checked)'),   -- 0134
                                   ('info_ns', '110', '—', 'Operaciones no sujetas por reglas de localización', 'Not subject (place-of-supply rules)')) as x(k, b390, b425, c, ce) loop
      select coalesce(sum(base), 0) into v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = r.k;
      if v_y = 0 or (v_form = '425' and r.b425 = '—' and r.k <> 'info_isp') then continue; end if;
      v_out := v_out || jsonb_build_array(erp.tf_row(610 + v_n, 'volumen', case v_form when '390' then r.b390 else r.b425 end, r.c, r.ce, 'base', v_y));
      v_n := v_n + 1; v_x := v_x + v_y;
    end loop;
    select coalesce(sum(base), 0) into v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'asset_sale';
    v_out := v_out || jsonb_build_array(erp.tf_row(690, 'volumen', case v_form when '390' then '107' else '133' end, 'Entregas de bienes de inversión (se restan)', 'Supplies of capital goods (subtracted)', 'base', v_y), erp.tf_row(699, 'volumen', case v_form when '390' then '108' else '134' end, 'Total volumen de operaciones', 'Total turnover', 'base', v_x - v_y));
  end if;

  return query select o.sort, v_form, o.section, o.box, o.concept, o.concept_en, o.kind, o.amount
  from jsonb_to_recordset(v_out) as o(sort int, section text, box text, concept text, concept_en text, kind text, amount numeric)
  order by o.sort, o.box;
end $function$
;

-- 0134 · v0.95.0 · los contratos y las retenciones son del motor (no son asientos a mano)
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
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- 0134 · v0.95.0 · las comprobaciones saben que el avance de los contratos y las retenciones vienen de su módulo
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

-- 0134 · v0.95.0 · las comprobaciones saben que el avance de los contratos y las retenciones vienen de su módulo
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

-- 0134 · v0.95.0 · la 4309 y las 4994 y 4999 de los contratos cuadran con su módulo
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

-- 0134 · v0.95.0 · K3 · la plantilla de constructora
CREATE OR REPLACE FUNCTION erp.sector_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_days int; m jsonb; t jsonb; v_facts erp.business_facts; v_fy erp.fiscal_years;
  v_sales numeric; v_real numeric; v_avg_stock numeric; v_stock_days numeric; v_pmp numeric; v_pmc numeric;
  v_cust0 numeric; v_cust1 numeric; v_tickets int; v_total numeric; v_result numeric; v_ac numeric; v_pc numeric;
  v_purch numeric; v_purch_days numeric; v_open_days int; b jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  -- 0132 · v0.93.0: la plantilla de hotel tiene sus propios indicadores (erp.hotel_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'hotel' then
    return erp.hotel_kpis(p_company, p_year, p_month);
  end if;
  -- 0133 · v0.94.0: y la de tienda online (erp.online_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'online' then
    return erp.online_kpis(p_company, p_year, p_month);
  end if;
  -- 0134 · v0.95.0: y la de constructora (erp.construction_kpis)
  if (select bf.template from erp.business_facts bf where bf.company_id = p_company and bf.year = p_year and bf.month = p_month) = 'construction' then
    return erp.construction_kpis(p_company, p_year, p_month);
  end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date;
  m := erp.goods_margin(p_company, p_year, p_month); t := m->'totals';
  select * into v_facts from erp.business_facts where company_id = p_company and year = p_year and month = p_month;
  v_sales := (t->>'sales')::numeric; v_real := (t->>'real_cost')::numeric;
  -- días de stock: existencias medias del mes / coste real × días del mes
  v_avg_stock := case when (m->>'counted')::boolean then round(((t->>'initial')::numeric + (t->>'final')::numeric) / 2, 2) end;
  v_stock_days := case when v_real > 0 then v_avg_stock / v_real * v_days end;
  -- periodo medio de pago: el plazo de cada familia, ponderado por sus compras
  select sum((x->>'purchases')::numeric), sum((x->>'purchases')::numeric * (x->>'payment_days')::numeric)
    into v_purch, v_purch_days from jsonb_array_elements(m->'families') x;
  v_pmp := case when v_purch > 0 then v_purch_days / v_purch end;
  -- periodo medio de cobro: saldo medio de clientes / ventas con impuesto × días (en una tienda, casi siempre 0)
  select coalesce(sum(l.debit - l.credit) filter (where j.posting_date < v_from), 0), coalesce(sum(l.debit - l.credit), 0)
    into v_cust0, v_cust1
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.fiscal_year_id = v_fy.id and j.entry_type in ('normal', 'opening')
    and j.posting_date <= v_to and g.account_no ~ '^43[0-6]';
  select coalesce(sum(d.tickets), 0), coalesce(sum(d.total), 0), count(*) into v_tickets, v_total, v_open_days
  from erp.daily_sales d where d.company_id = p_company and d.sale_date between v_from and v_to;
  v_pmc := case when v_sales > 0 then ((v_cust0 + v_cust1) / 2) / (v_sales + coalesce((select sum(d.total_tax) from erp.daily_sales d
             where d.company_id = p_company and d.sale_date between v_from and v_to), 0)) * v_days end;
  -- resultado del mes: ingresos (7) − gastos (6), sin el cierre del ejercicio
  select coalesce(sum(l.credit - l.debit), 0) into v_result
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to
    and g.account_no ~ '^[67]';
  -- fondo de maniobra a fin de mes: activo corriente − pasivo corriente (el Balance de siempre)
  if v_fy.id is not null then
    select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance', v_to) f;
    v_ac := coalesce((b->>'AC')::numeric, 0); v_pc := coalesce((b->>'PC')::numeric, 0);
  end if;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_days, 'template', coalesce(v_facts.template, 'retail'),
    'counted', (m->>'counted')::boolean,
    'facts', jsonb_build_object('surface_m2', v_facts.surface_m2, 'staff', v_facts.staff, 'tickets', v_tickets,
                                'open_days', v_open_days, 'sales_with_tax', v_total),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'gross_margin', 'unit', 'pct', 'value', t->'margin_pct',
        'parts', jsonb_build_object('margin', t->'margin', 'sales', v_sales, 'target', t->'target_margin_pct')),
      jsonb_build_object('code', 'shrink', 'unit', 'pct', 'value', t->'shrink_pct',
        'parts', jsonb_build_object('known', t->'known_shrink', 'unknown', t->'unknown_shrink', 'sales', v_sales,
          'known_pct', case when v_sales > 0 then round((t->>'known_shrink')::numeric / v_sales * 100, 2) end,
          'unknown_pct', case when v_sales > 0 and (m->>'counted')::boolean then round((t->>'unknown_shrink')::numeric / v_sales * 100, 2) end)),
      jsonb_build_object('code', 'stock_days', 'unit', 'days', 'value', round(v_stock_days, 2),
        'parts', jsonb_build_object('avg_stock', v_avg_stock, 'real_cost', v_real, 'days', v_days)),
      jsonb_build_object('code', 'payment_period', 'unit', 'days', 'value', round(v_pmp, 2),
        'parts', jsonb_build_object('purchases', v_purch)),
      jsonb_build_object('code', 'collection_period', 'unit', 'days', 'value', round(coalesce(v_pmc, 0), 2),
        'parts', jsonb_build_object('customers', round((v_cust0 + v_cust1) / 2, 2))),
      jsonb_build_object('code', 'cash_cycle', 'unit', 'days',
        'value', case when v_stock_days is not null and v_pmp is not null then round(v_stock_days + coalesce(v_pmc, 0) - v_pmp, 2) end,
        'parts', jsonb_build_object('stock_days', round(v_stock_days, 2), 'collection_period', round(coalesce(v_pmc, 0), 2),
                                    'payment_period', round(v_pmp, 2))),
      jsonb_build_object('code', 'sales_m2', 'unit', 'eur', 'value', case when v_facts.surface_m2 > 0 then round(v_sales / v_facts.surface_m2, 2) end,
        'parts', jsonb_build_object('sales', v_sales, 'surface_m2', v_facts.surface_m2)),
      jsonb_build_object('code', 'avg_ticket', 'unit', 'eur', 'value', case when v_tickets > 0 then round(v_total / v_tickets, 2) end,
        'parts', jsonb_build_object('sales_with_tax', v_total, 'tickets', v_tickets)),
      jsonb_build_object('code', 'net_margin', 'unit', 'pct', 'value', case when v_sales > 0 then round(v_result / v_sales * 100, 2) end,
        'parts', jsonb_build_object('result', v_result, 'sales', v_sales)),
      jsonb_build_object('code', 'working_capital', 'unit', 'eur', 'value', v_ac - v_pc,
        'parts', jsonb_build_object('current_assets', v_ac, 'current_liabilities', v_pc))));
end $function$
;

-- 0134 · v0.95.0 · K3 · la plantilla «construction» en los datos del negocio
CREATE OR REPLACE FUNCTION erp.save_business_facts(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := nullif(btrim(p->>'year'), '')::int;
  v_month int := nullif(btrim(p->>'month'), '')::int;
  v_surface numeric := nullif(btrim(p->>'surface_m2'), '')::numeric;
  v_staff numeric := nullif(btrim(p->>'staff'), '')::numeric;
  v_rooms int := nullif(btrim(p->>'rooms'), '')::int;
  v_template text := coalesce(nullif(btrim(p->>'template'), ''), 'retail');
  v_n int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null then raise exception 'Choose the year'; end if;
  if v_month is not null and v_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  if v_surface is not null and v_surface <= 0 then raise exception 'The sales area must be greater than zero'; end if;
  if v_staff is not null and v_staff < 0 then raise exception 'The staff cannot be negative'; end if;
  if v_rooms is not null and v_rooms <= 0 then raise exception 'The hotel needs at least one room'; end if;
  if v_template not in ('retail', 'hotel', 'online', 'construction') then raise exception 'Unknown sector template: %', v_template; end if;
  if v_template = 'hotel' and v_rooms is null then raise exception 'Write the number of rooms of the hotel'; end if;
  insert into erp.business_facts (company_id, year, month, surface_m2, staff, template, rooms, available_nights, occupied_nights)
  select v_company, v_year, m, v_surface, v_staff, v_template, v_rooms,
         nullif(btrim(p->>'available_nights'), '')::int, nullif(btrim(p->>'occupied_nights'), '')::int
  from generate_series(coalesce(v_month, 1), coalesce(v_month, 12)) m
  on conflict (company_id, year, month) do update set surface_m2 = excluded.surface_m2, staff = excluded.staff, template = excluded.template,
    rooms = excluded.rooms, available_nights = excluded.available_nights, occupied_nights = excluded.occupied_nights;
  get diagnostics v_n = row_count;
  return jsonb_build_object('months', v_n);
end $function$
;

-- ---------------------------------------------------------------------
-- 7) El caso «Construcciones Jable Oscuro, S. L. (ficticio)»: una constructora, Gran Canaria, año 2026
-- ---------------------------------------------------------------------
--   Obra A: nave industrial para una empresa. Precio 1.200.000, coste previsto 1.000.000. Certifica 70.000 al mes desde marzo.
--   Obra B: vivienda para un particular. Precio 300.000, coste previsto 270.000, revisado en septiembre a 320.000: perderá 20.000.
--   A 31-12: obra A, avance 60 %, 4309 de 20.000; obra B, avance 81,25 %, facturado de más 1.250 y provisión de 3.750.
--   Año: ingresos 963.750, costes de obra 860.000, provisión neta 3.750, estructura 96.500. Resultado 3.500.
--   Decisiones de este caso (no las daba el diseño): en la obra A, el coste es 40 % subcontrata, 30 % materiales y 30 % personal;
--   en la B, 50 % materiales y 50 % personal. Garantía de doce meses en las dos obras. Se paga a proveedores a 30 días.
--   En «hasta el cierre», el avance de diciembre y el IGIC del 4.º trimestre los haces tú.
insert into erp.cases (key, sort, title, title_en, description, description_en, tax_territory, legal_form, year, company_name) values
('jable_oscuro', 70, 'Construcciones Jable Oscuro, S. L. (ficticio) · una constructora por dentro',
 'Construcciones Jable Oscuro, S. L. (fictitious) · a construction company from the inside',
 'Constructora en Gran Canaria (IGIC), año 2026, con dos obras que duran más de un año. El ingreso no es lo que se factura: es lo que se avanza. Una obra va bien; la otra se tuerce en septiembre y se come casi todo el beneficio del año. También verás las retenciones de garantía: dinero ganado que tarda años en entrar.',
 'A construction company in Gran Canaria (IGIC), year 2026, with two jobs that last more than a year. Income is not what is invoiced: it is the progress made. One job goes well; the other goes wrong in September and eats almost all the profit of the year. You will also see guarantee retentions: money earned that takes years to arrive.',
 'canary_islands', 'sl', 2026, 'Construcciones Jable Oscuro, S. L. (ficticio)')
on conflict (key) do update set sort = excluded.sort, title = excluded.title, title_en = excluded.title_en, description = excluded.description,
  description_en = excluded.description_en, tax_territory = excluded.tax_territory, legal_form = excluded.legal_form, year = excluded.year,
  company_name = excluded.company_name;

delete from erp.case_steps where case_key = 'jable_oscuro';
insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('jable_oscuro', 1, 'year', '1 de enero', '1 January', 'Balance de apertura', 'Opening balance sheet',
 '213 y 572 a 281, 100 y 113 · 500.000', 'La empresa tiene maquinaria y 260.000 en el banco. Los va a necesitar: en una obra se paga antes de cobrar.',
 'The company has machinery and 260,000 in the bank. It will need them: on a job you pay before you collect.', 'entries', null),
('jable_oscuro', 2, 'year', 'Marzo y junio', 'March and June', 'Los dos contratos', 'The two contracts',
 'Sin asiento', 'Cada obra es un contrato con su precio y su coste previsto, y un departamento con sus propias cuentas de gasto. La nave: 1.200.000 de precio y 1.000.000 de coste. La vivienda: 300.000 y 270.000.',
 'Each job is a contract with its price and its estimated cost, and a department with its own expense accounts. The warehouse: 1,200,000 price and 1,000,000 cost. The house: 300,000 and 270,000.', 'contracts', null),
('jable_oscuro', 3, 'year', 'Cada mes', 'Every month', 'Materiales de cada obra', 'Materials of each job',
 '601x y 472 a 400', 'Van a gasto cuando se gastan, a la cuenta de su obra. No hay existencias de obra en curso: el avance ya las recoge.',
 'They are an expense when used, in the account of their job. There is no work-in-progress stock: progress already includes it.', 'invoices', null),
('jable_oscuro', 4, 'year', 'Fin de mes', 'Month end', 'La subcontrata y su retención', 'The subcontractor and its retention',
 '607 y 472 a 400, 4006 y 477 · 40 % de la nave', 'La subcontrata hace el 40 % de la nave. Factura sin IGIC: lo declara la constructora (inversión del sujeto pasivo). De cada factura se le retiene el 5 % hasta que acaba la garantía.',
 'The subcontractor does 40 % of the warehouse. It invoices without IGIC: the construction company declares it (reverse charge). 5 % of each invoice is retained until the guarantee ends.', 'invoices', null),
('jable_oscuro', 5, 'year', 'Fin de mes', 'Month end', 'La nómina, repartida por obra', 'Payroll, split by job',
 '640x y 642x a 4751, 476 y 465', 'El personal de cada obra va a la cuenta de su obra. El de la oficina, 5.000 al mes, es estructura: no es de ninguna.',
 'The staff of each job goes to the account of that job. The office staff, 5,000 a month, is overhead: it belongs to none.', 'entries', null),
('jable_oscuro', 6, 'year', 'Cada mes', 'Every month', 'Alquiler y amortización', 'Rent and depreciation',
 '621 y 472 a 410 y 4751 · 681 a 281', 'La oficina cuesta 1.000 al mes y la maquinaria pierde 2.000 al mes. También son estructura.',
 'The office costs 1,000 a month and the machinery loses 2,000 a month. They are overhead too.', 'entries', null),
('jable_oscuro', 7, 'year', 'Desde marzo', 'From March', 'El aval de la nave', 'The performance bond of the warehouse',
 '626 a 572 · 50 al mes', 'El cliente pide un aval de 60.000 por si la obra no se termina bien. El banco cobra un 1 % al año. El aval no es una deuda: se explica en la memoria.',
 'The customer asks for a 60,000 bond in case the job is not finished properly. The bank charges 1 % a year. The bond is not a debt: it is explained in the notes.', 'entries', null),
('jable_oscuro', 8, 'year', 'Último día del mes', 'Last day of the month', 'La certificación de la nave', 'The certification of the warehouse',
 '430 y 4306 a 4309 · 70.000', 'Se factura al cliente lo pactado: 70.000. Como es una empresa y es una obra, la factura va sin IGIC (inversión del sujeto pasivo). El cliente retiene 3.500. Fíjate: la factura no es el ingreso.',
 'The agreed amount is invoiced: 70,000. As it is a company and a construction job, the invoice carries no IGIC (reverse charge). The customer retains 3,500. Note: the invoice is not the income.', 'contracts', null),
('jable_oscuro', 9, 'year', 'Desde junio', 'From June', 'La certificación de la vivienda', 'The certification of the house',
 '430 y 4306 a 4309 y 477 · 35.000 + 2.450', 'El cliente es un particular: 35.000 más el 7 % de IGIC. Retiene el 5 % de la base (1.750). El IGIC se declara entero, aunque la retención se cobre años después.',
 'The customer is a private person: 35,000 plus 7 % IGIC. It retains 5 % of the base (1,750). The IGIC is declared in full, even if the retention is collected years later.', 'contracts', null),
('jable_oscuro', 10, 'year', 'Fin de mes', 'Month end', 'El ingreso, por lo que se avanza', 'Income, by progress',
 '4309 o 4999 a 705', 'En marzo la nave ha gastado 40.000 de 1.000.000: el 4 %. El ingreso es el 4 % del precio, 48.000. Se han certificado 70.000: los 22.000 de más se deben al cliente en obra (4999).',
 'In March the warehouse has spent 40,000 of 1,000,000: 4 %. Income is 4 % of the price, 48,000. 70,000 was certified: the extra 22,000 is owed to the customer as work (4999).', 'contracts', null),
('jable_oscuro', 11, 'year', '15 de septiembre', '15 September', 'La vivienda va a costar más', 'The house will cost more',
 'Sin asiento', 'Aparece roca al excavar. El coste previsto sube de 270.000 a 320.000 y el precio es 300.000: se van a perder 20.000. El contrato guarda las dos previsiones.',
 'Rock appears when digging. The estimated cost goes from 270,000 to 320,000 and the price is 300,000: 20,000 will be lost. The contract keeps both estimates.', 'contracts', null),
('jable_oscuro', 12, 'year', '30 de septiembre', '30 September', 'La pérdida, entera y ya', 'The loss, in full and now',
 '6954 a 4994 · 11.250', 'De los 20.000 de pérdida, 8.750 ya están en los resultados. Los 11.250 que faltan se provisionan ahora, sin esperar al final de la obra. De octubre a diciembre la provisión baja 2.500 cada mes.',
 'Of the 20,000 loss, 8,750 is already in the results. The remaining 11,250 is provided for now, without waiting for the end of the job. From October to December the provision goes down 2,500 a month.', 'contracts', null),
('jable_oscuro', 13, 'year', 'A 60 días', 'At 60 days', 'Cobrar las certificaciones', 'Collecting the certifications',
 '572 a 430 · 66.500 y 35.700', 'La primera certificación de la nave es de marzo y se cobra a final de mayo. Y llega sin la retención: 66.500 de 70.000.',
 'The first certification of the warehouse is from March and is collected at the end of May. And it arrives without the retention: 66,500 of 70,000.', 'payments', null),
('jable_oscuro', 14, 'year', 'A 30 días', 'At 30 days', 'Pagar a proveedores y a la subcontrata', 'Paying suppliers and the subcontractor',
 '400 a 572', 'Se paga a 30 días y se cobra a 60: la diferencia la pone la constructora.',
 'It pays at 30 days and collects at 60: the construction company funds the difference.', 'payments', null),
('jable_oscuro', 15, 'year', 'Cada trimestre', 'Every quarter', 'Liquidación del IGIC', 'IGIC settlement',
 '477 a 472 y 4700', 'La nave no lleva IGIC en sus facturas, pero sus materiales sí. Por eso casi siempre sale a favor de la empresa.',
 'The warehouse carries no IGIC in its invoices, but its materials do. That is why it is almost always in the company''s favour.', 'settlement', null),
('jable_oscuro', 16, 'closing', '31 de diciembre', '31 December', 'El avance de diciembre', 'The progress of December',
 '4309 y 4994 a 705 y 79544', 'El último cálculo del año. En «hasta el cierre» lo haces tú, desde «Contratos». La nave gana 120.000 y la vivienda pierde 20.000. Con la estructura (96.500), el año se queda en 3.500.',
 'The last calculation of the year. In «until closing» you do it, from «Contracts». The warehouse earns 120,000 and the house loses 20,000. After the overhead (96,500), the year is left with 3,500.', 'contracts', null);

-- Los datos fijos del caso (interna)
create or replace function erp.construction_case_data()
returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'cost_a', '[0, 0, 40000, 60000, 70000, 70000, 60000, 30000, 70000, 70000, 70000, 60000]'::jsonb,   -- la obra A, mes a mes
    'cost_b', '[0, 0, 0, 0, 0, 30000, 40000, 30000, 40000, 40000, 40000, 40000]'::jsonb,              -- la obra B
    'cert_a', 70000, 'cert_b', 35000, 'sub_pct', 40, 'mat_pct', 30, 'mat_pct_b', 50, 'retention', 5,
    'revised_b', 320000, 'revised_on', '2026-09-15', 'office', 5000, 'rent', 1000, 'depreciation', 2000, 'bond', 60000, 'bond_pct', 1);
$$;
revoke all on function erp.construction_case_data() from public, anon, authenticated;

-- Un mes del caso
create or replace function erp.construction_case_month(e uuid, m int, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  k jsonb := erp.construction_case_data(); v_from date := make_date(2026, m, 1); v_to date; v_fy uuid; v_mk int; r record; f uuid;
  v_a numeric; v_b numeric; a erp.contracts; b erp.contracts; sup uuid; sub uuid; landlord uuid; v_due numeric; v_lines jsonb;
  s_a numeric; s_b numeric; s_o numeric; v_ss numeric; v_g numeric; v_irpf numeric; v_ssw numeric; v_ss_prev numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_to := (v_from + interval '1 month')::date - 1;
  select id into v_fy from erp.fiscal_years where company_id = e and year = 2026;
  select * into a from erp.contracts where company_id = e and code = 'OBRAA';
  select * into b from erp.contracts where company_id = e and code = 'OBRAB';
  select id into sup      from erp.business_partners where company_id = e and vat_registration_no = 'B38241022';
  select id into sub      from erp.business_partners where company_id = e and vat_registration_no = 'B38241030';
  select id into landlord from erp.business_partners where company_id = e and vat_registration_no = 'B38241048';
  v_a := (k->'cost_a'->>(m - 1))::numeric; v_b := (k->'cost_b'->>(m - 1))::numeric;
  select coalesce(max(entry_no), 0) into v_mk from erp.journal_entries where fiscal_year_id = v_fy;

  -- 6. El alquiler de la oficina, el día 1
  f := erp.case_invoice(e, 'purchase', landlord, v_from, 'ALQ-' || to_char(v_from, 'MM'), 'Alquiler de la oficina',
         jsonb_build_array(jsonb_build_object('account_no', '62100001', 'amount', k->'rent', 'tax_code', 'IGIC7')), 'IRPF19');
  perform erp.case_payment(e, 'payment', landlord, v_from, f);
  v_mk := erp.retail_case_mark(e, 6, v_mk);
  -- 3. Los materiales, el día 5: una factura con una línea por obra
  if v_a > 0 then
    v_lines := jsonb_build_array(jsonb_build_object('account_no', '60100001', 'tax_code', 'IGIC7', 'amount', v_a * (k->>'mat_pct')::numeric / 100, 'description', 'Materiales de la nave'));
    if v_b > 0 then
      v_lines := v_lines || jsonb_build_object('account_no', '60100002', 'tax_code', 'IGIC7', 'amount', v_b * (k->>'mat_pct_b')::numeric / 100, 'description', 'Materiales de la vivienda');
    end if;
    perform erp.case_invoice(e, 'purchase', sup, v_from + 4, 'MAT-' || to_char(v_from, 'MM'), 'Materiales de obra', v_lines);
    v_mk := erp.retail_case_mark(e, 3, v_mk);
  end if;
  -- 13 y 14. Lo que vence este mes: certificaciones (60 días) y proveedores (30 días)
  for r in select i.id, i.invoice_type, i.partner_id, i.due_date from erp.invoices i where i.company_id = e and i.due_date between v_from and v_to
             and i.partner_id in (a.partner_id, b.partner_id, sup, sub)
             and not exists (select 1 from erp.payment_applications x where x.invoice_id = i.id and x.unapplied_on is null) order by i.due_date, i.invoice_no loop
    perform erp.case_payment(e, case r.invoice_type when 'sale' then 'collection' else 'payment' end, r.partner_id, r.due_date, r.id);
    v_mk := erp.retail_case_mark(e, case r.invoice_type when 'sale' then 13 else 14 end, v_mk);
  end loop;
  -- 15. El 20 del mes siguiente al trimestre: modelos 420 (si sale a ingresar), 111 y 115
  if m in (4, 7, 10) then
    v_due := erp.case_balance(e, '4750', v_from + 19);
    if v_due > 0 then
      perform erp.case_entry(e, v_from + 19, 'Pago del modelo 420 · ' || (m / 3) || 'T', jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
    end if;
    for r in select g.account_no, erp.case_balance(e, g.account_no, v_from + 19) as due from erp.gl_accounts g
             where g.company_id = e and g.account_type = 'posting' and g.account_no like '4751%' order by g.account_no loop
      if r.due > 0 then
        perform erp.case_entry(e, v_from + 19, 'Pago del modelo ' || case when r.account_no = '47510001' then '111' else '115' end || ' · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array(r.account_no, r.due, 0), jsonb_build_array('57200001', 0, r.due)));
      end if;
    end loop;
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
  -- 11. El 15 de septiembre, la vivienda va a costar más
  if m = 9 then perform erp.contract_revise(b.id, (k->>'revised_b')::numeric, (k->>'revised_on')::date); end if;

  -- 4. La subcontrata de la nave: sin IGIC en su factura (lo declara la constructora) y con el 5 % retenido
  if v_a > 0 then
    perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice', 'partner_id', sub, 'invoice_date', v_to,
      'external_document_no', 'SUB-' || to_char(v_to, 'MM'), 'description', 'Trabajos de la subcontrata · nave', 'contract_id', a.id, 'retention_pct', k->'retention',
      'lines', jsonb_build_array(jsonb_build_object('account_no', '60700001', 'tax_code', 'IGIC7_ISP', 'amount', v_a * (k->>'sub_pct')::numeric / 100))));
    v_mk := erp.retail_case_mark(e, 4, v_mk);
  end if;
  -- 5. La nómina, por obra (el coste incluye la Seguridad Social de la empresa: el 24 % del total)
  s_a := v_a * (100 - (k->>'sub_pct')::numeric - (k->>'mat_pct')::numeric) / 100; s_b := v_b * (100 - (k->>'mat_pct_b')::numeric) / 100; s_o := (k->>'office')::numeric;
  v_ss := round(s_a * 0.24, 2) + round(s_b * 0.24, 2) + round(s_o * 0.24, 2); v_g := s_a + s_b + s_o - v_ss; v_irpf := round(v_g * 0.15, 2); v_ssw := round(v_g * 0.0635, 2);
  v_ss_prev := erp.case_balance(e, '476', v_to);
  select jsonb_agg(q.l) into v_lines from (values
    (s_a, jsonb_build_array('64000001', s_a - round(s_a * 0.24, 2), 0)), (s_b, jsonb_build_array('64000002', s_b - round(s_b * 0.24, 2), 0)), (s_o, jsonb_build_array('64000003', s_o - round(s_o * 0.24, 2), 0)),
    (s_a, jsonb_build_array('64200001', round(s_a * 0.24, 2), 0)), (s_b, jsonb_build_array('64200002', round(s_b * 0.24, 2), 0)), (s_o, jsonb_build_array('64200003', round(s_o * 0.24, 2), 0))) q(v, l) where q.v > 0;
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' (asiento resumen)', v_lines || jsonb_build_array(jsonb_build_array('4751', 0, v_irpf),
    jsonb_build_array('47600001', 0, v_ss + v_ssw), jsonb_build_array('46500001', 0, v_g - v_irpf - v_ssw)));
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_g - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_g - v_irpf - v_ssw)));
  if v_ss_prev > 0 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_ss_prev, 0), jsonb_build_array('57200001', 0, v_ss_prev)));
  end if;
  v_mk := erp.retail_case_mark(e, 5, v_mk);
  -- 6. La amortización de la maquinaria
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('68100001', k->'depreciation', 0), jsonb_build_array('28130001', 0, k->'depreciation')));
  v_mk := erp.retail_case_mark(e, 6, v_mk);
  -- 7. La comisión del aval: 60.000 al 1 % anual
  if m >= 3 then
    v_due := round((k->>'bond')::numeric * (k->>'bond_pct')::numeric / 100 / 12, 2);
    perform erp.case_entry(e, v_to, 'Comisión del aval de la nave (' || to_char(v_to, 'MM/YYYY') || ')', jsonb_build_array(jsonb_build_array('62600001', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
    v_mk := erp.retail_case_mark(e, 7, v_mk);
  end if;
  -- 8 y 9. Las certificaciones del mes
  if v_a > 0 then
    perform erp.contract_certify(jsonb_build_object('contract_id', a.id, 'date', v_to, 'amount', k->'cert_a'));
    v_mk := erp.retail_case_mark(e, 8, v_mk);
  end if;
  if v_b > 0 then
    perform erp.contract_certify(jsonb_build_object('contract_id', b.id, 'date', v_to, 'amount', k->'cert_b'));
    v_mk := erp.retail_case_mark(e, 9, v_mk);
  end if;
  -- 10, 12 y 16. El ingreso por el avance del mes (en «hasta el cierre», el de diciembre lo haces tú)
  if v_a > 0 and (m < 12 or p_mode = 'full') then
    perform erp.contract_month_end(e, 2026, m);
    v_mk := erp.retail_case_mark(e, case m when 12 then 16 when 9 then 12 else 10 end, v_mk);
  end if;
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- y el IGIC del 4.º trimestre
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $$;
revoke all on function erp.construction_case_month(uuid, int, text) from public, anon, authenticated;

-- El cargador (lo llama erp.load_case): la preparación, la apertura y enero. Febrero a diciembre, con erp.case_continue.
create or replace function erp.construction_case_jable(e uuid, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare k jsonb := erp.construction_case_data(); c text; v_entry uuid; v_a uuid; v_b uuid; v uuid;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  -- La nómina va como asiento resumen y la amortización como asiento del mes: modo guiado
  update erp.companies set control_mode = 'guided' where id = e;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);

  -- Los terceros (todos ficticios)
  select partner_id into v_a from erp.create_partner(e, 'customer', 'Almacenes Ficticios del Sureste SL', 'B38241014');
  select partner_id into v_b from erp.create_partner(e, 'customer', 'Particular de la vivienda (ficticio)', '87654321X');
  update erp.business_partners set payment_days = 60 where id in (v_a, v_b);
  select partner_id into v from erp.create_partner(e, 'vendor', 'Materiales Ficticios de Obra SL', 'B38241022');
  update erp.business_partners set payment_days = 30 where id = v;
  select partner_id into v from erp.create_partner(e, 'vendor', 'Estructuras Ficticias del Norte SL', 'B38241030');
  update erp.business_partners set payment_days = 30 where id = v;
  perform erp.create_partner(e, 'creditor', 'Oficinas Ficticias del Puerto SL', 'B38241048');

  -- 2. Los dos contratos, con su departamento y sus cuentas de gasto
  perform erp.save_contract(jsonb_build_object('company_id', e, 'code', 'OBRAA', 'name', 'Nave industrial', 'name_en', 'Industrial warehouse', 'partner_id', v_a,
    'price', 1200000, 'estimated_cost', 1000000, 'start_date', '2026-03-01', 'end_date', '2027-06-30', 'tax_code', 'IGIC_ISP_V', 'retention_pct', k->'retention',
    'warranty_months', 12, 'certification_amount', k->'cert_a', 'cost_accounts', '["601", "607", "640", "642"]'::jsonb));
  perform erp.save_contract(jsonb_build_object('company_id', e, 'code', 'OBRAB', 'name', 'Vivienda unifamiliar', 'name_en', 'Single-family house', 'partner_id', v_b,
    'price', 300000, 'estimated_cost', 270000, 'start_date', '2026-06-01', 'end_date', '2027-03-31', 'tax_code', 'IGIC7', 'retention_pct', k->'retention',
    'warranty_months', 12, 'certification_amount', k->'cert_b', 'cost_accounts', '["601", "640", "642"]'::jsonb));

  foreach c in array array['57200001:Banco', '21300001:Maquinaria de obra', '28130001:Amortización acumulada de maquinaria', '10000001:Capital social', '11300001:Reservas voluntarias',
    '64000003:Sueldos y salarios · Oficina', '64200003:Seguridad Social a cargo de la empresa · Oficina', '62100001:Alquiler de la oficina', '62600001:Comisión del aval',
    '68100001:Amortización del inmovilizado material', '46500001:Remuneraciones pendientes de pago', '47600001:Organismos de la Seguridad Social, acreedores'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  perform erp.save_department(jsonb_build_object('company_id', e, 'code', 'ESTR', 'name', 'Estructura', 'name_en', 'Overhead', 'kind', 'undistributed', 'sort', 90));
  foreach c in array array['64000003', '64200003', '62100001', '62600001', '68100001'] loop
    perform erp.assign_account_department(jsonb_build_object('company_id', e, 'account_no', c, 'department', 'ESTR'));
  end loop;
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'template', 'construction'));

  -- 1. El balance de apertura (01-01-2026)
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select v_entry, e, x.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x.acc), x.d, x.c
  from (values (1, '21300001', 240000::numeric, 0::numeric), (2, '28130001', 0, 48000), (3, '57200001', 260000, 0),
               (4, '10000001', 0, 150000), (5, '11300001', 0, 302000)) x(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  perform erp.retail_case_mark(e, 1, 0);

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.construction_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'jable_oscuro', p_mode, 2)
  on conflict (company_id) do update set case_key = excluded.case_key, next_month = 2, mode = excluded.mode, updated_at = now();
end $$;
revoke all on function erp.construction_case_jable(uuid, text) from public, anon;
grant execute on function erp.construction_case_jable(uuid, text) to authenticated;

-- 0134 · load_case: la constructora tiene su cargador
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
end $function$
;

-- 0134 · case_continue: la constructora también se carga por meses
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
    else raise exception 'Case % does not load by months', l.case_key; end if;
    l.next_month := l.next_month + 1; i := i + 1;
  end loop;
  update erp.case_loads set next_month = l.next_month, updated_at = now() where company_id = p_company;
  return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
    'left', greatest(l.last_month - l.next_month + 1, 0), 'done', l.next_month > l.last_month,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
end $function$
;
