-- =====================================================================
-- 0133 · v0.94.0 · CASO 3 DE 5: una tienda online (ADR 0105)
-- ---------------------------------------------------------------------
-- Diseño v0.94.0 (21-12-2026). Cuatro piezas que sirven a cualquier empresa, no solo a la tienda online:
--   E1 · Comisión fija por operación en la caja diaria (erp.post_daily_sales): además del %, un importe por cada operación.
--        Sirve a una pasarela de pago y a los terminales de una tienda física. Las líneas admiten también el envío cobrado
--        (en la base, con el tipo de lo vendido), el número de pedidos y la misma familia con dos tipos (interior y
--        exportación).
--   E2 · Liquidaciones de intermediarios de cobro (erp.payment_intermediaries, erp.post_settlement): un marketplace o una
--        plataforma de reparto cobra al cliente y, cada cierto tiempo, ingresa el neto. La venta va por su importe bruto a la
--        subcuenta deudora del intermediario (4400x); la liquidación la salda con la comisión (623), los reembolsos y el
--        banco. Si no cuadra, da error.
--   E3 · Devoluciones esperadas (erp.return_policies, erp.returns_month_end, erp.post_return): a fin de mes, el pasivo por
--        reembolso (4999, contra la 708) y el derecho a recuperar la mercancía (300x, contra la 610) se llevan a su objetivo.
--        La devolución real es una rectificativa con su impuesto contra el pasivo, y la mercancía que se puede volver a
--        vender entra en el almacén contra el derecho.
--   E4 · Ficha del sector, plantilla de tienda online (erp.online_kpis, desde erp.sector_kpis), con la contribución por
--        pedido y por canal. El margen por canal es la cuenta por departamentos de la v0.93.0 (erp.departmental_pl).
-- Criterios del diseño, todos PENDIENTES DE VALIDAR por Diosvely (ADR 0105): IGIC de los cosméticos al 7 %; ventas a la
-- Península y a la UE como exportación exenta; pasivo en la 4999 (¿o 438?); derecho a recuperar en una subcuenta de la 300;
-- comisión de la pasarela a la 626 sin impuesto; comisión del marketplace a la 623 y su IGIC; aduanas a la 623.
-- El caso «Malpaís Cosmética, S. L. (ficticio)»: cosmética de aloe, Tenerife, año 2026 (erp.online_case_malpais).
-- También (Control): AF-138, el depósito de una estancia devenga el IGIC al cobrarlo, con su factura de anticipo (ADR 0069).
-- Pruebas: fase 117 (nueva) y fase 116 (AF-138). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
-- E2 · Quien cobra por la empresa: un marketplace, una plataforma de reparto…
create table if not exists erp.payment_intermediaries (
  id                    uuid primary key default gen_random_uuid(),
  company_id            uuid not null references erp.companies (id) on delete cascade,
  code                  text not null check (code ~ '^[0-9A-Z]{1,8}$'),
  name                  text not null check (length(btrim(name)) between 1 and 60),
  kind                  text not null default 'marketplace' check (kind in ('marketplace', 'delivery', 'other')),
  commission_pct        numeric(6, 3) not null default 0 check (commission_pct >= 0 and commission_pct < 100),   -- orientativo
  partner_id            uuid not null references erp.business_partners (id) on delete cascade,
  account_id            uuid not null references erp.gl_accounts (id) on delete cascade,   -- 4400x: lo que ha cobrado y nos debe
  commission_account_id uuid not null references erp.gl_accounts (id) on delete cascade,   -- 623x
  created_at            timestamptz not null default now(),
  unique (company_id, code)
);
comment on table erp.payment_intermediaries is 'Those who collect for the company (marketplace, delivery platform…): receivable subaccount (4400x) and commission account (623)';

create table if not exists erp.settlements (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies (id) on delete cascade,
  intermediary_id  uuid not null references erp.payment_intermediaries (id) on delete cascade,
  settlement_date  date not null,
  gross            numeric(15, 2) not null check (gross > 0),          -- lo que cobró a los clientes
  commission       numeric(15, 2) not null default 0 check (commission >= 0),
  refunds          numeric(15, 2) not null default 0 check (refunds >= 0),
  net              numeric(15, 2) not null check (net >= 0),           -- lo que ingresa en el banco
  entry_id         uuid not null references erp.journal_entries (id) on delete cascade,
  created_by       uuid default auth.uid(),
  created_at       timestamptz not null default now(),
  check (net = gross - commission - refunds)
);
comment on table erp.settlements is 'Settlements of a payment intermediary: collected, commission, refunds and net to the bank (one entry each)';

-- E1 y E2 · La caja diaria: comisión fija por operación y lo que cobra un intermediario
alter table erp.daily_sales add column if not exists card_fee_fixed numeric(8, 4) not null default 0 check (card_fee_fixed >= 0);
alter table erp.daily_sales add column if not exists card_operations int check (card_operations >= 0);
alter table erp.daily_sales add column if not exists intermediary numeric(15, 2) not null default 0 check (intermediary >= 0);
comment on column erp.daily_sales.card_fee_fixed is 'Fixed fee per card operation, on top of the percentage';
comment on column erp.daily_sales.intermediary is 'Collected by a payment intermediary (marketplace…): it goes to 4400x until it is settled';
do $$ declare c text; begin
  select conname into c from pg_constraint where conrelid = 'erp.daily_sales'::regclass and contype = 'c'
    and pg_get_constraintdef(oid) like '%cash + card%' and pg_get_constraintdef(oid) not like '%intermediary%';
  if c is not null then
    execute format('alter table erp.daily_sales drop constraint %I', c);
    alter table erp.daily_sales add constraint daily_sales_collected_check check (cash + card + intermediary = total);
  end if;
end $$;

create table if not exists erp.daily_sales_intermediaries (
  daily_sales_id  uuid not null references erp.daily_sales (id) on delete cascade,
  company_id      uuid not null references erp.companies (id) on delete cascade,
  intermediary_id uuid not null references erp.payment_intermediaries (id) on delete cascade,
  amount          numeric(15, 2) not null check (amount > 0),
  primary key (daily_sales_id, intermediary_id)
);
comment on table erp.daily_sales_intermediaries is 'Sales of a day collected by each payment intermediary (with tax)';

-- La misma familia puede vender con dos tipos el mismo día (en Canarias y como exportación); el envío, aparte del producto
alter table erp.daily_sales_lines add column if not exists orders int check (orders >= 0);
alter table erp.daily_sales_lines add column if not exists shipping numeric(15, 2) not null default 0 check (shipping >= 0);
do $$ begin
  if (select count(*) from pg_attribute a join pg_constraint k on k.conrelid = a.attrelid and a.attnum = any (k.conkey)
      where k.conrelid = 'erp.daily_sales_lines'::regclass and k.contype = 'p') = 2 then
    alter table erp.daily_sales_lines drop constraint daily_sales_lines_pkey;
    alter table erp.daily_sales_lines add primary key (daily_sales_id, family_id, tax_code);
  end if;
end $$;
alter table erp.goods_families add column if not exists shipping_account_id uuid references erp.gl_accounts (id) on delete set null;
comment on column erp.goods_families.shipping_account_id is 'Account of the shipping charged to customers (705x), created the first time it is used';

-- E3 · La política de devoluciones de cada canal (familia), con fecha: la tasa puede cambiar (Black Friday)
create table if not exists erp.return_policies (
  id                   uuid primary key default gen_random_uuid(),
  company_id           uuid not null references erp.companies (id) on delete cascade,
  family_id            uuid not null references erp.goods_families (id) on delete cascade,
  valid_from           date not null,
  return_rate          numeric(5, 2) not null check (return_rate >= 0 and return_rate <= 100),   -- % de lo vendido que volverá
  cost_pct             numeric(5, 2) not null check (cost_pct >= 0 and cost_pct <= 100),         -- coste, en % del precio
  resale_pct           numeric(5, 2) not null check (resale_pct >= 0 and resale_pct <= 100),     -- % que se puede volver a vender
  liability_account_id uuid not null references erp.gl_accounts (id) on delete cascade,          -- 4999x
  returns_account_id   uuid not null references erp.gl_accounts (id) on delete cascade,          -- 708x
  right_account_id     uuid not null references erp.gl_accounts (id) on delete cascade,          -- 300x
  created_at           timestamptz not null default now(),
  unique (family_id, valid_from)
);
comment on table erp.return_policies is 'Expected returns by channel (family) from a date: rate, cost and resalable share, with its accounts (4999, 708, 300x)';

create table if not exists erp.sales_returns (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid not null references erp.companies (id) on delete cascade,
  family_id       uuid not null references erp.goods_families (id) on delete cascade,
  return_date     date not null,
  base            numeric(15, 2) not null check (base > 0),
  tax             numeric(15, 2) not null default 0,
  total           numeric(15, 2) not null,
  goods_cost      numeric(15, 2) not null default 0 check (goods_cost >= 0),   -- la mercancía que se puede volver a vender, al coste
  parcels         int check (parcels >= 0),
  intermediary_id uuid references erp.payment_intermediaries (id) on delete cascade,   -- null: la empresa devuelve el dinero por el banco
  settlement_id   uuid references erp.settlements (id) on delete set null,             -- la liquidación que lo descontó
  invoice_id      uuid references erp.invoices (id) on delete cascade,                 -- la rectificativa
  entry_id        uuid not null references erp.journal_entries (id) on delete cascade,
  stock_entry_id  uuid references erp.journal_entries (id) on delete cascade,
  created_by      uuid default auth.uid(),
  created_at      timestamptz not null default now()
);
comment on table erp.sales_returns is 'Actual returns: credit note against the refund liability, refund and goods back in stock';

create table if not exists erp.return_months (
  company_id       uuid not null references erp.companies (id) on delete cascade,
  family_id        uuid not null references erp.goods_families (id) on delete cascade,
  year             int not null,
  month            int not null check (month between 1 and 12),
  sales            numeric(15, 2) not null,
  return_rate      numeric(5, 2) not null,
  expected         numeric(15, 2) not null,   -- objetivo del pasivo
  opening          numeric(15, 2) not null,
  actual           numeric(15, 2) not null,
  adjustment       numeric(15, 2) not null,   -- a la 708
  right_target     numeric(15, 2) not null,
  right_opening    numeric(15, 2) not null,
  right_used       numeric(15, 2) not null,
  right_adjustment numeric(15, 2) not null,   -- a la 610
  entry_ids        uuid[] not null default '{}',
  updated_at       timestamptz not null default now(),
  primary key (family_id, year, month)
);
comment on table erp.return_months is 'Month-end adjustment of the refund liability (708/4999) and of the right to recover goods (300x/610) by channel';

-- E4 · La plantilla de tienda online
do $$ declare c text; begin
  select conname into c from pg_constraint where conrelid = 'erp.business_facts'::regclass and contype = 'c'
    and pg_get_constraintdef(oid) like '%template%' and pg_get_constraintdef(oid) not like '%online%';
  if c is not null then
    execute format('alter table erp.business_facts drop constraint %I', c);
    alter table erp.business_facts add constraint business_facts_template_check check (template in ('retail', 'hotel', 'online'));
  end if;
end $$;

-- AF-138 · La factura de anticipo del depósito de una estancia
alter table erp.stays add column if not exists deposit_invoice_id uuid references erp.invoices (id) on delete cascade;
comment on column erp.stays.deposit_invoice_id is 'Advance invoice of the deposit (438 + IGIC when it is collected). Null: opening deposit, or registered before v0.94.0';

create index if not exists payment_intermediaries_partner_idx on erp.payment_intermediaries (partner_id);
create index if not exists payment_intermediaries_account_idx on erp.payment_intermediaries (account_id);
create index if not exists payment_intermediaries_commission_idx on erp.payment_intermediaries (commission_account_id);
create index if not exists settlements_company_idx on erp.settlements (company_id, settlement_date);
create index if not exists settlements_intermediary_idx on erp.settlements (intermediary_id);
create index if not exists settlements_entry_idx on erp.settlements (entry_id);
create index if not exists daily_sales_intermediaries_company_idx on erp.daily_sales_intermediaries (company_id);
create index if not exists daily_sales_intermediaries_int_idx on erp.daily_sales_intermediaries (intermediary_id);
create index if not exists daily_sales_lines_tax_idx on erp.daily_sales_lines (tax_code);
create index if not exists goods_families_shipping_idx on erp.goods_families (shipping_account_id);
create index if not exists return_policies_company_idx on erp.return_policies (company_id);
create index if not exists return_policies_liability_idx on erp.return_policies (liability_account_id);
create index if not exists return_policies_returns_idx on erp.return_policies (returns_account_id);
create index if not exists return_policies_right_idx on erp.return_policies (right_account_id);
create index if not exists sales_returns_company_idx on erp.sales_returns (company_id, return_date);
create index if not exists sales_returns_family_idx on erp.sales_returns (family_id, return_date);
create index if not exists sales_returns_intermediary_idx on erp.sales_returns (intermediary_id);
create index if not exists sales_returns_settlement_idx on erp.sales_returns (settlement_id);
create index if not exists sales_returns_invoice_idx on erp.sales_returns (invoice_id);
create index if not exists sales_returns_entry_idx on erp.sales_returns (entry_id);
create index if not exists sales_returns_stock_entry_idx on erp.sales_returns (stock_entry_id);
create index if not exists return_months_company_idx on erp.return_months (company_id, year, month);
create index if not exists stays_deposit_invoice_idx on erp.stays (deposit_invoice_id);

do $$ declare t text; begin
  foreach t in array array['payment_intermediaries', 'settlements', 'daily_sales_intermediaries', 'return_policies',
                           'sales_returns', 'return_months'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) El cálculo (funciones puras; Vitest comprueba lo mismo en src/online.js)
-- ---------------------------------------------------------------------
-- Comisión de una pasarela o de un terminal: % sobre lo cobrado + un importe fijo por operación
create or replace function erp.gateway_fee(p_card numeric, p_pct numeric, p_fixed numeric, p_operations int)
returns numeric language sql immutable as $$ select round(p_card * p_pct / 100, 2) + round(p_fixed * p_operations, 2) $$;
-- El ajuste de fin de mes: lo que hay que llevar a la cuenta para que quede en su objetivo
--   objetivo − (apertura − lo usado en el mes). Vale para el pasivo (708) y para el derecho a recuperar (610).
create or replace function erp.return_adjustment(p_target numeric, p_opening numeric, p_used numeric)
returns numeric language sql immutable as $$ select p_target - (p_opening - p_used) $$;
-- La mercancía que se espera recuperar y volver a vender, al coste
create or replace function erp.return_goods_cost(p_returns numeric, p_cost_pct numeric, p_resale_pct numeric)
returns numeric language sql immutable as $$ select round(p_returns * p_cost_pct / 100 * p_resale_pct / 100, 2) $$;
-- Lo que deja cada pedido
create or replace function erp.contribution_per_order(p_contribution numeric, p_orders numeric)
returns numeric language sql immutable as $$ select case when p_orders > 0 then round(p_contribution / p_orders, 2) end $$;
revoke all on function erp.gateway_fee(numeric, numeric, numeric, int), erp.return_adjustment(numeric, numeric, numeric),
  erp.return_goods_cost(numeric, numeric, numeric), erp.contribution_per_order(numeric, numeric) from public, anon;
grant execute on function erp.gateway_fee(numeric, numeric, numeric, int), erp.return_adjustment(numeric, numeric, numeric),
  erp.return_goods_cost(numeric, numeric, numeric), erp.contribution_per_order(numeric, numeric) to authenticated;

-- Una cuenta nueva de un canal va al departamento de sus ventas, si lo tiene (interna)
create or replace function erp.assign_like_sales(p_family uuid, p_account uuid)
returns void language sql security definer set search_path = erp, public as $$
  insert into erp.account_departments (company_id, gl_account_id, department_id)
  select f.company_id, p_account, ad.department_id from erp.goods_families f
  join erp.account_departments ad on ad.company_id = f.company_id and ad.gl_account_id = f.sales_account_id
  where f.id = p_family on conflict do nothing;
$$;
revoke all on function erp.assign_like_sales(uuid, uuid) from public, anon, authenticated;

-- El tercero de los tiques y de los pedidos sin factura completa (interna)
create or replace function erp.cash_customer(p_company uuid)
returns uuid language plpgsql security definer set search_path = erp, public as $$
declare v uuid;
begin
  select id into v from erp.business_partners where company_id = p_company and partner_type = 'customer' and name = 'Clientes de contado (tiques)';
  if v is null then select partner_id into v from erp.create_partner(p_company, 'customer', 'Clientes de contado (tiques)'); end if;
  return v;
end $$;
revoke all on function erp.cash_customer(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) E2 · Intermediarios de cobro y sus liquidaciones
-- ---------------------------------------------------------------------
-- Alta: { company_id, code, name, vat_no, kind (marketplace · delivery · other), commission_pct, commission_account_no }
create or replace function erp.save_intermediary(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_name text := btrim(p->>'name');
  v_kind text := coalesce(nullif(btrim(p->>'kind'), ''), 'marketplace');
  v_pct numeric := coalesce(nullif(btrim(p->>'commission_pct'), '')::numeric, 0);
  v erp.payment_intermediaries; v_partner uuid; v_acc uuid; v_com uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Intermediary code: up to 8 letters or digits'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the intermediary'; end if;
  if v_kind not in ('marketplace', 'delivery', 'other') then raise exception 'Invalid kind of intermediary: %', v_kind; end if;
  if v_pct < 0 or v_pct >= 100 then raise exception 'The commission is a percentage from 0 to 99.999'; end if;
  select * into v from erp.payment_intermediaries where company_id = v_company and code = v_code;
  if v.id is not null then
    update erp.payment_intermediaries set name = v_name, kind = v_kind, commission_pct = v_pct where id = v.id;
    return jsonb_build_object('id', v.id, 'code', v_code, 'account_no', (select account_no from erp.gl_accounts where id = v.account_id));
  end if;
  select partner_id into v_partner from erp.create_partner(v_company, 'debtor', v_name, nullif(btrim(p->>'vat_no'), ''));
  select gl_account_id into v_acc from erp.business_partners where id = v_partner;
  v_com := erp.retail_account(v_company, p->>'commission_account_no', '623', left('Comisiones · ' || v_name, 60));
  insert into erp.payment_intermediaries (company_id, code, name, kind, commission_pct, partner_id, account_id, commission_account_id)
  values (v_company, v_code, v_name, v_kind, v_pct, v_partner, v_acc, v_com) returning * into v;
  return jsonb_build_object('id', v.id, 'code', v_code, 'account_no', (select account_no from erp.gl_accounts where id = v_acc));
end $$;

-- Una liquidación: { company_id, intermediary (código), date, gross, commission, refunds, net, bank_account_no }
--   Asiento: 572 D neto · 623 D comisión · 430 D reembolsos (lo que el intermediario devolvió a los clientes) / 4400x H cobros.
--   Error si cobros − comisión − reembolsos no da el neto, si liquida más de lo que ha cobrado o si los reembolsos no son
--   los de las devoluciones ya registradas.
create or replace function erp.post_settlement(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(btrim(p->>'date'), '')::date;
  v_gross numeric := round(nullif(btrim(p->>'gross'), '')::numeric, 2);
  v_com numeric := round(coalesce(nullif(btrim(p->>'commission'), '')::numeric, 0), 2);
  v_ref numeric := round(coalesce(nullif(btrim(p->>'refunds'), '')::numeric, 0), 2);
  v_net numeric := round(nullif(btrim(p->>'net'), '')::numeric, 2);
  i erp.payment_intermediaries; v_fy erp.fiscal_years; v_pend numeric; v_pref numeric; v_bank uuid;
  v_entry uuid; v_id uuid; v_no int; v_n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register settlements in this company'; end if;
  select * into i from erp.payment_intermediaries where company_id = v_company and code = upper(btrim(p->>'intermediary'));
  if i.id is null then raise exception 'Choose the intermediary of the settlement'; end if;
  if v_date is null then raise exception 'Choose the date of the settlement'; end if;
  if v_gross is null or v_gross <= 0 then raise exception 'Write what the intermediary collected'; end if;
  if v_com < 0 or v_ref < 0 then raise exception 'The commission and the refunds cannot be negative'; end if;
  if v_net is null then raise exception 'Write the net amount that reaches the bank'; end if;
  if v_net <> v_gross - v_com - v_ref then
    raise exception 'The settlement does not add up: % − % − % = %, not %', v_gross, v_com, v_ref, v_gross - v_com - v_ref, v_net;
  end if;
  if v_net < 0 then raise exception 'The net of the settlement cannot be negative'; end if;
  v_fy := erp.open_year_of(v_company, v_date);
  perform pg_advisory_xact_lock(hashtext('settlements/' || v_company));
  -- lo que ha cobrado y no ha liquidado (a la fecha y, si hay liquidaciones posteriores, también después)
  v_pend := least(erp.account_balance_in_year(i.account_id, v_fy.id, v_date), erp.account_balance_in_year(i.account_id, v_fy.id, v_fy.ending_date));
  if v_gross > v_pend then
    raise exception 'The settlement does not add up: % has collected % and not yet settled, not %', i.name, v_pend, v_gross;
  end if;
  select coalesce(sum(r.total), 0) into v_pref from erp.sales_returns r
  where r.intermediary_id = i.id and r.settlement_id is null and r.return_date <= v_date;
  if v_ref <> v_pref then
    raise exception 'The settlement does not add up: the returns registered and not yet settled are %, not %', v_pref, v_ref;
  end if;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_date, 'Liquidación de ' || i.name, 'LIQ-' || i.code || '-' || to_char(v_date, 'YYYYMMDD')) returning id into v_entry;
  if v_net > 0 then
    v_bank := erp.retail_account(v_company, erp.bank_account_of(v_company, p->>'bank_account_no'), '572', 'Banco');
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, v_bank, v_net, 0, 'Neto que llega al banco');
  end if;
  if v_com > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, i.commission_account_id, v_com, 0, 'Comisión que retiene');
  end if;
  if v_ref > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    select v_entry, v_company, v_n, bp.gl_account_id, v_ref, 0, bp.id, 'Reembolsos que ya hizo a los clientes'
    from erp.business_partners bp where bp.id = erp.cash_customer(v_company);
  end if;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n + 1, i.account_id, 0, v_gross, i.partner_id, 'Ventas que cobró por la empresa');
  v_no := erp.post_entry(v_entry);
  insert into erp.settlements (company_id, intermediary_id, settlement_date, gross, commission, refunds, net, entry_id)
  values (v_company, i.id, v_date, v_gross, v_com, v_ref, v_net, v_entry) returning id into v_id;
  update erp.sales_returns set settlement_id = v_id where intermediary_id = i.id and settlement_id is null and return_date <= v_date;
  return jsonb_build_object('id', v_id, 'entry_no', v_no, 'gross', v_gross, 'commission', v_com, 'refunds', v_ref, 'net', v_net,
    'pending', v_pend - v_gross);
end $$;

-- Las liquidaciones de un mes y lo que queda por liquidar de cada intermediario
create or replace function erp.settlements_month(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_from date; v_to date; v_fy uuid;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select id into v_fy from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date;
  return jsonb_build_object('year', p_year, 'month', p_month,
    'intermediaries', coalesce((select jsonb_agg(jsonb_build_object('code', i.code, 'name', i.name, 'kind', i.kind, 'commission_pct', i.commission_pct,
        'account_no', g.account_no, 'commission_account_no', c.account_no,
        'collected', (select coalesce(sum(di.amount), 0) from erp.daily_sales_intermediaries di join erp.daily_sales d on d.id = di.daily_sales_id
                      where di.intermediary_id = i.id and d.sale_date between v_from and v_to),
        'pending', erp.account_balance_in_year(i.account_id, v_fy, v_to),
        'pending_refunds', (select coalesce(sum(r.total), 0) from erp.sales_returns r left join erp.settlements s on s.id = r.settlement_id
                      where r.intermediary_id = i.id and r.return_date <= v_to and (s.id is null or s.settlement_date > v_to)))
        order by i.code)
      from erp.payment_intermediaries i join erp.gl_accounts g on g.id = i.account_id join erp.gl_accounts c on c.id = i.commission_account_id
      where i.company_id = p_company), '[]'::jsonb),
    'settlements', coalesce((select jsonb_agg(jsonb_build_object('date', s.settlement_date, 'code', i.code, 'name', i.name, 'gross', s.gross,
        'commission', s.commission, 'refunds', s.refunds, 'net', s.net, 'entry_no', j.entry_no,
        'lines', (select jsonb_agg(jsonb_build_object('account_no', g.account_no, 'name', g.name, 'name_en', g.name_en, 'description', l.description,
                    'debit', l.debit, 'credit', l.credit) order by l.line_no)
                  from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = s.entry_id)) order by s.settlement_date, i.code)
      from erp.settlements s join erp.payment_intermediaries i on i.id = s.intermediary_id join erp.journal_entries j on j.id = s.entry_id
      where s.company_id = p_company and s.settlement_date between v_from and v_to), '[]'::jsonb),
    'totals', (select jsonb_build_object('count', count(*), 'gross', coalesce(sum(s.gross), 0), 'commission', coalesce(sum(s.commission), 0),
        'refunds', coalesce(sum(s.refunds), 0), 'net', coalesce(sum(s.net), 0))
      from erp.settlements s where s.company_id = p_company and s.settlement_date between v_from and v_to));
end $$;

-- ---------------------------------------------------------------------
-- 4) E3 · Devoluciones esperadas y devoluciones reales
-- ---------------------------------------------------------------------
-- La política de un canal: { company_id, family, valid_from, return_rate, cost_pct (opcional: 100 − margen objetivo),
--   resale_pct, liability_account_no (4999…), returns_account_no (708…), right_account_no (300…) }
create or replace function erp.save_return_policy(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_from date := nullif(btrim(p->>'valid_from'), '')::date;
  v_rate numeric := nullif(btrim(p->>'return_rate'), '')::numeric;
  v_cost numeric := nullif(btrim(p->>'cost_pct'), '')::numeric;
  v_resale numeric := nullif(btrim(p->>'resale_pct'), '')::numeric;
  f erp.goods_families; o erp.return_policies; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  f := erp.goods_family(v_company, p->>'family');
  if f.id is null then raise exception 'Unknown family: %', p->>'family'; end if;
  if v_from is null then raise exception 'Choose the date from which the policy applies'; end if;
  if v_rate is null or v_rate < 0 or v_rate > 100 then raise exception 'The return rate is a percentage from 0 to 100'; end if;
  v_cost := coalesce(v_cost, 100 - f.target_margin);
  if v_cost < 0 or v_cost > 100 then raise exception 'The cost is a percentage of the price from 0 to 100'; end if;
  if v_resale is null or v_resale < 0 or v_resale > 100 then raise exception 'The resalable share is a percentage from 0 to 100'; end if;
  select * into o from erp.return_policies where family_id = f.id order by valid_from limit 1;   -- las cuentas del canal no cambian
  if o.id is null then
    o.liability_account_id := erp.retail_account(v_company, p->>'liability_account_no', '4999', left('Pasivo por reembolso · ' || f.name, 60));
    o.returns_account_id := erp.retail_account(v_company, p->>'returns_account_no', '708', left('Devoluciones de ventas · ' || f.name, 60));
    o.right_account_id := erp.retail_account(v_company, p->>'right_account_no', '300', left('Derecho a recuperar mercancía · ' || f.name, 60));
    perform erp.assign_like_sales(f.id, o.returns_account_id);
  end if;
  insert into erp.return_policies (company_id, family_id, valid_from, return_rate, cost_pct, resale_pct, liability_account_id, returns_account_id, right_account_id)
  values (v_company, f.id, v_from, round(v_rate, 2), round(v_cost, 2), round(v_resale, 2), o.liability_account_id, o.returns_account_id, o.right_account_id)
  on conflict (family_id, valid_from) do update set return_rate = excluded.return_rate, cost_pct = excluded.cost_pct, resale_pct = excluded.resale_pct
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'family', f.code, 'valid_from', v_from, 'return_rate', round(v_rate, 2));
end $$;

-- La política vigente de un canal en una fecha (interna)
create or replace function erp.return_policy_at(p_family uuid, p_date date)
returns erp.return_policies language sql stable security definer set search_path = erp, public as $$
  select r.* from erp.return_policies r where r.family_id = p_family and r.valid_from <= p_date order by r.valid_from desc limit 1;
$$;
revoke all on function erp.return_policy_at(uuid, date) from public, anon, authenticated;

-- Una devolución: { company_id, family, date, lines: [{ tax_code, base }], intermediary (código; vacío: se devuelve por el banco),
--   goods_cost (opcional: según la política), parcels, bank_account_no }
--   Rectificativa: 4999 D base · 477 D impuesto / 572 H (o 430 H, si el dinero lo devuelve el intermediario).
--   Mercancía que se puede volver a vender: 300x D / 300x derecho a recuperar H, al coste.
create or replace function erp.post_return(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(btrim(p->>'date'), '')::date;
  v_goods numeric := round(nullif(btrim(p->>'goods_cost'), '')::numeric, 2);
  v_parcels int := nullif(btrim(p->>'parcels'), '')::int;
  f erp.goods_families; pol erp.return_policies; i erp.payment_intermediaries; v_fy erp.fiscal_years; c erp.business_partners;
  v_tt text; v_base numeric := 0; v_tax numeric := 0; v_sold numeric; v_prev numeric; v_open numeric; x record; v_missing text;
  v_entry uuid; v_stock uuid; v_inv uuid; v_id uuid; v_no int; v_stock_no int; v_seq int; v_inv_no text; v_n int := 1;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register returns in this company'; end if;
  f := erp.goods_family(v_company, p->>'family');
  if f.id is null then raise exception 'Unknown family: %', p->>'family'; end if;
  if v_date is null then raise exception 'Choose the date of the return'; end if;
  pol := erp.return_policy_at(f.id, v_date);
  if pol.id is null then raise exception 'Write the return policy of % first', f.name; end if;
  if nullif(btrim(p->>'intermediary'), '') is not null then
    select * into i from erp.payment_intermediaries where company_id = v_company and code = upper(btrim(p->>'intermediary'));
    if i.id is null then raise exception 'Unknown intermediary: %', p->>'intermediary'; end if;
  end if;
  if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write what is returned'; end if;
  if exists (select 1 from jsonb_array_elements(p->'lines') l where nullif(btrim(l->>'base'), '') is null or (l->>'base')::numeric <= 0) then
    raise exception 'What is returned must be greater than zero';
  end if;
  if v_parcels < 0 then raise exception 'The parcels cannot be negative'; end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  select string_agg(distinct coalesce(l->>'tax_code', '—'), ', ') into v_missing from jsonb_array_elements(p->'lines') l
  where not exists (select 1 from erp.tax_codes t where t.code = upper(btrim(l->>'tax_code')) and t.tax_type = v_tt
                    and (t.rate_pct = 0 or exists (select 1 from erp.tax_setup s where s.company_id = v_company and s.tax_code = t.code and s.output_account_id is not null)));
  if v_missing is not null then raise exception 'Unknown % rate: %', v_tt, v_missing; end if;
  v_fy := erp.open_year_of(v_company, v_date);
  perform pg_advisory_xact_lock(hashtext('returns/' || v_company));
  select sum(q.base), sum(round(q.base * t.rate_pct / 100, 2)) into v_base, v_tax
  from (select upper(btrim(l->>'tax_code')) as tax_code, sum(round((l->>'base')::numeric, 2)) as base from jsonb_array_elements(p->'lines') l group by 1) q
  join erp.tax_codes t on t.code = q.tax_code;
  -- no puede volver más de lo vendido: lo vendido en el canal más lo que se esperaba al abrir (ventas anteriores)
  select coalesce(sum(l.base), 0) into v_sold from erp.daily_sales_lines l join erp.daily_sales d on d.id = l.daily_sales_id
  where l.family_id = f.id and d.sale_date <= v_date;
  select coalesce(sum(l.credit - l.debit), 0) into v_open from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  where l.gl_account_id = pol.liability_account_id and j.status = 'posted' and j.entry_type = 'opening'
    and j.posting_date = (select min(fy.starting_date) from erp.fiscal_years fy where fy.company_id = v_company);
  select coalesce(sum(r.base), 0) into v_prev from erp.sales_returns r where r.family_id = f.id;
  if v_base > v_sold + v_open - v_prev then
    raise exception 'You cannot return more than what was sold: % is left to return in %', greatest(v_sold + v_open - v_prev, 0), f.name;
  end if;
  v_goods := coalesce(v_goods, erp.return_goods_cost(v_base, pol.cost_pct, pol.resale_pct));
  if v_goods < 0 or v_goods > v_base then raise exception 'The cost of the goods goes from zero to what is returned'; end if;
  select * into c from erp.business_partners where id = erp.cash_customer(v_company);

  -- 1. La rectificativa, contra el pasivo por reembolso
  perform pg_advisory_xact_lock(hashtext('invoice/' || v_company || '/R/' || v_fy.year));
  select coalesce(max(split_part(iv.invoice_no, '-', 3)::int), 0) + 1 into v_seq from erp.invoices iv
  where iv.company_id = v_company and iv.invoice_type = 'sale' and iv.invoice_no like 'R-' || v_fy.year || '-%';
  v_inv_no := 'R-' || v_fy.year || '-' || lpad(v_seq::text, 4, '0');
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_date, 'Devolución de clientes · ' || f.name, v_inv_no) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, 1, pol.liability_account_id, v_base, 0, c.id, 'Se usa el pasivo por reembolso');
  for x in select q.tax_code, q.base, round(q.base * t.rate_pct / 100, 2) as tax, s.output_account_id
           from (select upper(btrim(l->>'tax_code')) as tax_code, sum(round((l->>'base')::numeric, 2)) as base from jsonb_array_elements(p->'lines') l group by 1) q
           join erp.tax_codes t on t.code = q.tax_code left join erp.tax_setup s on s.company_id = v_company and s.tax_code = q.tax_code order by q.tax_code loop
    if x.tax > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, tax_code, tax_base, description)
      values (v_entry, v_company, v_n, x.output_account_id, x.tax, 0, c.id, x.tax_code, -x.base, 'Impuesto que se devuelve');
    end if;
  end loop;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n + 1, case when i.id is null then erp.retail_account(v_company, erp.bank_account_of(v_company, p->>'bank_account_no'), '572', 'Banco')
            else c.gl_account_id end, 0, v_base + v_tax, case when i.id is not null then c.id end,
          case when i.id is null then 'Reembolso al cliente' else 'Lo devuelve ' || i.name || ' y lo descuenta en su liquidación' end);
  v_no := erp.post_entry(v_entry);
  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, partner_id, invoice_date, posting_date,
                            description, corrected_reference, total_base, total_tax, total_amount, entry_id, due_date)
  values (v_company, v_fy.id, 'sale', 'credit_memo', v_inv_no, c.id, v_date, v_date, 'Devolución de clientes · ' || f.name,
          'Pedidos de los resúmenes de ventas', -v_base, -v_tax, -(v_base + v_tax), v_entry, v_date) returning id into v_inv;
  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign)
  select v_inv, v_company, row_number() over (order by l.o), pol.liability_account_id, 'Devolución · ' || f.name, round((l.v->>'base')::numeric, 2),
         upper(btrim(l.v->>'tax_code')), -1 from jsonb_array_elements(p->'lines') with ordinality l(v, o);
  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, deductible, deductible_amount)
  select v_inv, v_company, q.tax_code, -q.base, -round(q.base * t.rate_pct / 100, 2), true, 0
  from (select upper(btrim(l->>'tax_code')) as tax_code, sum(round((l->>'base')::numeric, 2)) as base from jsonb_array_elements(p->'lines') l group by 1) q
  join erp.tax_codes t on t.code = q.tax_code;
  perform set_config('erp.invoice_engine', 'off', true);

  -- 2. La mercancía que se puede volver a vender entra en el almacén contra el derecho a recuperar
  if v_goods > 0 then
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_company, v_fy.id, v_date, 'Vuelve al almacén la mercancía vendible · ' || f.name, v_inv_no) returning id into v_stock;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
      (v_stock, v_company, 1, f.stock_account_id, v_goods, 0, 'Mercancía devuelta, al coste'),
      (v_stock, v_company, 2, pol.right_account_id, 0, v_goods, 'Se usa el derecho a recuperar');
    v_stock_no := erp.post_entry(v_stock);
  end if;
  insert into erp.sales_returns (company_id, family_id, return_date, base, tax, total, goods_cost, parcels, intermediary_id, invoice_id, entry_id, stock_entry_id)
  values (v_company, f.id, v_date, v_base, v_tax, v_base + v_tax, v_goods, v_parcels, i.id, v_inv, v_entry, v_stock) returning id into v_id;
  return jsonb_build_object('id', v_id, 'invoice_no', v_inv_no, 'entry_no', v_no, 'stock_entry_no', v_stock_no, 'base', v_base, 'tax', v_tax,
    'total', v_base + v_tax, 'goods_cost', v_goods, 'refunded_by', case when i.id is null then 'bank' else i.code end);
end $$;

-- Las cifras de un canal en un mes, antes o después del ajuste (interna): objetivo, apertura, usado y ajuste, del pasivo y del
-- derecho. «Apertura» = lo que había antes del mes; «ajuste» = todo lo que lleva el mes a su objetivo.
create or replace function erp.return_figures(p_company uuid, p_year int, p_month int)
returns table (family_id uuid, code text, name text, name_en text, sort int, policy_id uuid, return_rate numeric, cost_pct numeric, resale_pct numeric,
               sales numeric, expected numeric, opening numeric, actual numeric, adjustment numeric, posted numeric,
               right_target numeric, right_opening numeric, right_used numeric, right_adjustment numeric, right_posted numeric)
language sql stable security definer set search_path = erp, public as $$
  with d as (select make_date(p_year, p_month, 1) as d1, (make_date(p_year, p_month, 1) + interval '1 month')::date - 1 as d2),
  fy as (select f.id from erp.fiscal_years f, d where f.company_id = p_company and d.d2 between f.starting_date and f.ending_date),
  b as (
    select f.id, f.code, f.name, f.name_en, f.sort, r.id as pid, r.return_rate, r.cost_pct, r.resale_pct,
      (select coalesce(sum(l.base), 0) from erp.daily_sales_lines l join erp.daily_sales s on s.id = l.daily_sales_id
       where l.family_id = f.id and s.sale_date between d.d1 and d.d2) as sales,
      (select coalesce(sum(s.base), 0) from erp.sales_returns s where s.family_id = f.id and s.return_date between d.d1 and d.d2) as actual,
      (select coalesce(sum(s.goods_cost), 0) from erp.sales_returns s where s.family_id = f.id and s.return_date between d.d1 and d.d2) as used,
      -erp.account_balance_in_year(r.liability_account_id, fy.id, d.d2) as bal,
      erp.account_balance_in_year(r.right_account_id, fy.id, d.d2) as rbal,
      coalesce(m.adjustment, 0) as posted, coalesce(m.right_adjustment, 0) as rposted
    from erp.goods_families f cross join d cross join fy
    cross join lateral erp.return_policy_at(f.id, d.d2) r
    left join erp.return_months m on m.family_id = f.id and m.year = p_year and m.month = p_month
    where f.company_id = p_company and r.id is not null),
  e as (select b.*, round(b.sales * b.return_rate / 100, 2) as expected, b.bal + b.actual - b.posted as opening, b.rbal + b.used - b.rposted as ropening from b),
  g as (select e.*, erp.return_goods_cost(e.expected, e.cost_pct, e.resale_pct) as rtarget from e)
  select g.id, g.code, g.name, g.name_en, g.sort, g.pid, g.return_rate, g.cost_pct, g.resale_pct, g.sales, g.expected, g.opening, g.actual,
         erp.return_adjustment(g.expected, g.opening, g.actual), g.posted, g.rtarget, g.ropening, g.used,
         erp.return_adjustment(g.rtarget, g.ropening, g.used), g.rposted
  from g;
$$;
revoke all on function erp.return_figures(uuid, int, int) from public, anon, authenticated;

-- Fin de mes: el pasivo por reembolso (708 / 4999) y el derecho a recuperar (300x / 610) quedan en su objetivo. Se puede repetir
-- en el último mes ajustado (si llega otra devolución): solo contabiliza la diferencia.
create or replace function erp.returns_month_end(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_to date; v_fy erp.fiscal_years; x record; pol erp.return_policies; v_entry uuid; v_no int; v_n int := 0; v_d numeric; v_r numeric;
  v_var uuid; v_adj numeric := 0; v_radj numeric := 0; v_ch int := 0;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register returns in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  v_fy := erp.open_year_of(p_company, v_to);
  if (select status from erp.accounting_periods where fiscal_year_id = v_fy.id and v_to between starting_date and ending_date) <> 'open' then
    raise exception 'The month %/% is closed: reopen it first', lpad(p_month::text, 2, '0'), p_year;
  end if;
  perform pg_advisory_xact_lock(hashtext('returns/' || p_company));
  if exists (select 1 from erp.return_months m where m.company_id = p_company and (m.year, m.month) > (p_year, p_month)) then
    raise exception 'A later month already has its returns adjusted';
  end if;
  if not exists (select 1 from erp.return_figures(p_company, p_year, p_month)) then raise exception 'Write the return policy of a channel first'; end if;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (p_company, v_fy.id, v_to, 'Devoluciones esperadas de ' || lpad(p_month::text, 2, '0') || '/' || p_year,
          'DEV-' || p_year || '-' || lpad(p_month::text, 2, '0')) returning id into v_entry;
  for x in select * from erp.return_figures(p_company, p_year, p_month) order by sort, code loop
    select * into pol from erp.return_policies where id = x.policy_id;
    select variation_account_id into v_var from erp.goods_families where id = x.family_id;
    v_d := x.adjustment - x.posted; v_r := x.right_adjustment - x.right_posted;
    if v_d <> 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, pol.returns_account_id, greatest(v_d, 0), greatest(-v_d, 0), 'Lo que se espera que vuelva no es ingreso · ' || x.name),
        (v_entry, p_company, v_n + 2, pol.liability_account_id, greatest(-v_d, 0), greatest(v_d, 0), 'Pasivo por reembolso · ' || x.name);
      v_n := v_n + 2;
    end if;
    if v_r <> 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, pol.right_account_id, greatest(v_r, 0), greatest(-v_r, 0), 'Derecho a recuperar mercancía · ' || x.name),
        (v_entry, p_company, v_n + 2, v_var, greatest(-v_r, 0), greatest(v_r, 0), 'Menos coste: esa mercancía volverá · ' || x.name);
      v_n := v_n + 2;
    end if;
    insert into erp.return_months (company_id, family_id, year, month, sales, return_rate, expected, opening, actual, adjustment,
                                   right_target, right_opening, right_used, right_adjustment, entry_ids)
    values (p_company, x.family_id, p_year, p_month, x.sales, x.return_rate, x.expected, x.opening, x.actual, x.adjustment,
            x.right_target, x.right_opening, x.right_used, x.right_adjustment, case when v_d <> 0 or v_r <> 0 then array[v_entry] else '{}' end)
    on conflict (family_id, year, month) do update set sales = excluded.sales, return_rate = excluded.return_rate, expected = excluded.expected,
      opening = excluded.opening, actual = excluded.actual, adjustment = excluded.adjustment, right_target = excluded.right_target,
      right_opening = excluded.right_opening, right_used = excluded.right_used, right_adjustment = excluded.right_adjustment,
      entry_ids = erp.return_months.entry_ids || excluded.entry_ids, updated_at = now();
    v_adj := v_adj + x.adjustment; v_radj := v_radj + x.right_adjustment; v_ch := v_ch + 1;
  end loop;
  if v_n = 0 then
    delete from erp.journal_entries where id = v_entry;
  else
    v_no := erp.post_entry(v_entry);
  end if;
  return jsonb_build_object('channels', v_ch, 'adjustment', v_adj, 'right_adjustment', v_radj, 'entry_no', v_no);
end $$;

-- Las devoluciones de un mes: cada canal con lo esperado, lo real y el ajuste, y la lista de devoluciones
create or replace function erp.returns_month(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_from date; v_to date; v_ch jsonb; v_tot jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select coalesce(jsonb_agg(to_jsonb(x) - 'family_id' - 'policy_id' order by x.sort, x.code), '[]'::jsonb),
         jsonb_build_object('sales', coalesce(sum(x.sales), 0), 'expected', coalesce(sum(x.expected), 0), 'opening', coalesce(sum(x.opening), 0),
           'actual', coalesce(sum(x.actual), 0), 'adjustment', coalesce(sum(x.adjustment), 0), 'right_target', coalesce(sum(x.right_target), 0),
           'right_opening', coalesce(sum(x.right_opening), 0), 'right_used', coalesce(sum(x.right_used), 0),
           'right_adjustment', coalesce(sum(x.right_adjustment), 0), 'to_post', coalesce(sum(abs(x.adjustment - x.posted) + abs(x.right_adjustment - x.right_posted)), 0))
    into v_ch, v_tot from erp.return_figures(p_company, p_year, p_month) x;
  return jsonb_build_object('year', p_year, 'month', p_month, 'channels', v_ch, 'totals', v_tot,
    'done', exists (select 1 from erp.return_months m where m.company_id = p_company and m.year = p_year and m.month = p_month),
    'families', coalesce((select jsonb_agg(jsonb_build_object('code', f.code, 'name', f.name, 'name_en', f.name_en, 'tax_code', f.tax_code,
        'cost_pct', 100 - f.target_margin) order by f.sort, f.code) from erp.goods_families f where f.company_id = p_company), '[]'::jsonb),
    'intermediaries', coalesce((select jsonb_agg(jsonb_build_object('code', i.code, 'name', i.name) order by i.code)
        from erp.payment_intermediaries i where i.company_id = p_company), '[]'::jsonb),
    'policies', coalesce((select jsonb_agg(jsonb_build_object('family', f.code, 'name', f.name, 'name_en', f.name_en, 'valid_from', r.valid_from,
        'return_rate', r.return_rate, 'cost_pct', r.cost_pct, 'resale_pct', r.resale_pct) order by f.sort, f.code, r.valid_from)
        from erp.return_policies r join erp.goods_families f on f.id = r.family_id where r.company_id = p_company), '[]'::jsonb),
    'returns', coalesce((select jsonb_agg(jsonb_build_object('date', r.return_date, 'family', f.code, 'name', f.name, 'name_en', f.name_en, 'base', r.base,
        'tax', r.tax, 'total', r.total, 'goods_cost', r.goods_cost, 'parcels', r.parcels, 'refunded_by', i.name, 'settled', r.settlement_id is not null,
        'invoice_no', iv.invoice_no, 'entry_no', j.entry_no) order by r.return_date, f.sort, iv.invoice_no)
        from erp.sales_returns r join erp.goods_families f on f.id = r.family_id join erp.journal_entries j on j.id = r.entry_id
        left join erp.invoices iv on iv.id = r.invoice_id left join erp.payment_intermediaries i on i.id = r.intermediary_id
        where r.company_id = p_company and r.return_date between v_from and v_to), '[]'::jsonb));
end $$;

revoke all on function erp.save_intermediary(jsonb), erp.post_settlement(jsonb), erp.settlements_month(uuid, int, int),
  erp.save_return_policy(jsonb), erp.post_return(jsonb), erp.returns_month_end(uuid, int, int), erp.returns_month(uuid, int, int) from public, anon;
grant execute on function erp.save_intermediary(jsonb), erp.post_settlement(jsonb), erp.settlements_month(uuid, int, int),
  erp.save_return_policy(jsonb), erp.post_return(jsonb), erp.returns_month_end(uuid, int, int), erp.returns_month(uuid, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 5) E4 · Ficha del sector, plantilla de tienda online
-- ---------------------------------------------------------------------
-- Los canales son los departamentos que venden y llevan la cuenta de ventas de una familia: su contribución es el resultado del
-- departamento en erp.departmental_pl, y sus pedidos, los de la caja diaria.
create or replace function erp.online_kpis(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_from date; v_to date; d jsonb; v_ch jsonb; v_orders numeric; v_product numeric; v_shipping numeric; v_expected numeric; v_actual numeric;
  v_ship_cost numeric; v_comm numeric; v_contrib numeric; v_net numeric; v_result numeric; v_com_acc text[];
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  d := erp.departmental_pl(p_company, p_year, p_month);
  with s as (
    select ad.department_id, sum(l.orders) as orders, sum(l.base) as product, sum(l.shipping) as shipping
    from erp.daily_sales_lines l join erp.daily_sales ds on ds.id = l.daily_sales_id join erp.goods_families f on f.id = l.family_id
    left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = f.sales_account_id
    where ds.company_id = p_company and ds.sale_date between v_from and v_to group by ad.department_id),
  c as (
    select dp.code, dp.name, dp.name_en, dp.sort, coalesce(s.orders, 0) as orders, (x->>'revenue')::numeric as revenue, (x->>'result')::numeric as contribution
    from erp.departments dp join jsonb_array_elements(d->'departments') x on x->>'code' = dp.code left join s on s.department_id = dp.id
    where dp.company_id = p_company and dp.kind = 'operating' and exists (select 1 from erp.goods_families f join erp.account_departments ad
      on ad.gl_account_id = f.sales_account_id where f.company_id = p_company and ad.department_id = dp.id))
  select (select coalesce(sum(orders), 0) from s), (select coalesce(sum(product), 0) from s), (select coalesce(sum(shipping), 0) from s),
         (select coalesce(sum(contribution), 0) from c),
         (select coalesce(jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en, 'orders', c.orders, 'revenue', c.revenue,
            'contribution', c.contribution, 'per_order', erp.contribution_per_order(c.contribution, c.orders)) order by c.sort, c.code), '[]'::jsonb) from c)
    into v_orders, v_product, v_shipping, v_contrib, v_ch;
  select coalesce(sum(x.expected), 0), coalesce(sum(x.actual), 0) into v_expected, v_actual from erp.return_figures(p_company, p_year, p_month) x;
  select coalesce(array_agg(g.account_no), '{}') into v_com_acc from erp.payment_intermediaries i join erp.gl_accounts g on g.id = i.commission_account_id
  where i.company_id = p_company;
  -- envío y aduanas (624 y 623 que no sea la comisión de un intermediario) y comisiones (626 y la 623 de los intermediarios), solo
  -- en los departamentos que venden
  select coalesce(sum((l->>'cost')::numeric) filter (where l->>'account_no' ~ '^624' or (l->>'account_no' ~ '^623' and l->>'account_no' <> all (v_com_acc))), 0),
         coalesce(sum((l->>'cost')::numeric) filter (where l->>'account_no' ~ '^626' or l->>'account_no' = any (v_com_acc)), 0)
    into v_ship_cost, v_comm from jsonb_array_elements(d->'departments') x, jsonb_array_elements(x->'lines') l where x->>'kind' = 'operating';
  v_net := (d#>>'{totals,operating_revenue}')::numeric; v_result := (d#>>'{totals,result}')::numeric;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_to - v_from + 1, 'template', 'online', 'counted', true,
    'facts', jsonb_build_object('orders', v_orders, 'product', v_product, 'shipping', v_shipping, 'net_revenue', v_net, 'result', v_result, 'channels', v_ch),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'orders', 'unit', 'count', 'value', v_orders, 'parts', jsonb_build_object('days', v_to - v_from + 1), 'channels', v_ch),
      jsonb_build_object('code', 'avg_order', 'unit', 'eur', 'value', case when v_orders > 0 then round((v_product + v_shipping) / v_orders, 2) end,
        'parts', jsonb_build_object('product', v_product, 'shipping', v_shipping, 'orders', v_orders)),
      jsonb_build_object('code', 'return_expected', 'unit', 'pct', 'value', case when v_product > 0 then round(v_expected / v_product * 100, 2) end,
        'parts', jsonb_build_object('expected', v_expected, 'product', v_product)),
      jsonb_build_object('code', 'return_actual', 'unit', 'pct', 'value', case when v_product > 0 then round(v_actual / v_product * 100, 2) end,
        'parts', jsonb_build_object('actual', v_actual, 'product', v_product)),
      jsonb_build_object('code', 'shipping_per_order', 'unit', 'eur', 'value', case when v_orders > 0 then round(v_ship_cost / v_orders, 2) end,
        'parts', jsonb_build_object('shipping_cost', v_ship_cost, 'orders', v_orders)),
      jsonb_build_object('code', 'contribution_per_order', 'unit', 'eur', 'value', erp.contribution_per_order(v_contrib, v_orders),
        'parts', jsonb_build_object('contribution', v_contrib, 'orders', v_orders), 'channels', v_ch),
      jsonb_build_object('code', 'online_fees', 'unit', 'pct', 'value', case when v_product > 0 then round(v_comm / v_product * 100, 2) end,
        'parts', jsonb_build_object('fees', v_comm, 'product', v_product)),
      jsonb_build_object('code', 'result_on_revenue', 'unit', 'pct', 'value', case when v_net > 0 then round(v_result / v_net * 100, 2) end,
        'parts', jsonb_build_object('result', v_result, 'net_revenue', v_net))));
end $$;
revoke all on function erp.online_kpis(uuid, int, int) from public, anon;
grant execute on function erp.online_kpis(uuid, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 6) Funciones de antes que cambian (copia de la vigente con el cambio marcado «0133»)
-- ---------------------------------------------------------------------
-- 0133 · v0.94.0 · la caja del día: comisión fija por operación, envío cobrado, pedidos e intermediarios de cobro
CREATE OR REPLACE FUNCTION erp.post_daily_sales(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := nullif(btrim(p->>'date'), '')::date;
  v_tickets int := nullif(btrim(p->>'tickets'), '')::int;
  v_cash    numeric := round(coalesce(nullif(btrim(p->>'cash'), '')::numeric, 0), 2);
  v_card    numeric := round(coalesce(nullif(btrim(p->>'card'), '')::numeric, 0), 2);
  v_pct     numeric := coalesce(nullif(btrim(p->>'card_fee_pct'), '')::numeric, 0);
  v_fixed   numeric := coalesce(nullif(btrim(p->>'card_fee_fixed'), '')::numeric, 0);   -- 0133 · E1: importe por operación
  v_ops     int := nullif(btrim(p->>'card_operations'), '')::int;
  v_interm  numeric := 0;   -- 0133 · E2: lo que cobra un intermediario
  v_counted numeric;
  v_fy      erp.fiscal_years;
  v_cash_acc uuid; v_bank_acc uuid; v_partner uuid;
  v_base numeric; v_tax numeric; v_total numeric; v_fee numeric; v_diff numeric;
  v_entry uuid; v_inv uuid; v_id uuid; v_no int; v_n int := 0;
  x record; v_missing text; v_tt text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register sales in this company'; end if;
  if v_date is null then raise exception 'Choose the date of the cash register'; end if;
  if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write the sales of at least one family'; end if;
  -- 0133: sin número de tiques, la suma de los pedidos de las líneas
  v_tickets := coalesce(v_tickets, (select sum(nullif(btrim(l->>'orders'), '')::int) from jsonb_array_elements(p->'lines') l));
  if v_tickets is null or v_tickets <= 0 then raise exception 'Write the number of tickets of the day'; end if;
  if v_cash < 0 or v_card < 0 then raise exception 'Cash and card cannot be negative'; end if;
  if v_pct < 0 or v_pct >= 10 then raise exception 'The card fee is a percentage from 0 to 9.999'; end if;
  if v_fixed < 0 or v_fixed >= 10 then raise exception 'The fixed fee per operation goes from 0 to 9.99 euros'; end if;
  v_ops := coalesce(v_ops, case when v_card > 0 then v_tickets else 0 end);
  if v_ops < 0 or v_ops > v_tickets then raise exception 'The card operations go from zero to the tickets of the day'; end if;
  v_counted := round(coalesce(nullif(btrim(p->>'cash_counted'), '')::numeric, v_cash), 2);
  if v_counted < 0 then raise exception 'The cash counted cannot be negative'; end if;
  select * into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  perform pg_advisory_xact_lock(hashtext('daily_sales/' || v_company));
  if exists (select 1 from erp.daily_sales d where d.company_id = v_company and d.sale_date = v_date) then
    raise exception 'The cash register of % is already posted: one per day', to_char(v_date, 'DD/MM/YYYY');
  end if;

  -- Las líneas: familia, base y tipo
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  create temp table if not exists tmp_daily_lines (family_id uuid, account_id uuid, base numeric, tax_code text,
    shipping numeric, orders int) on commit drop;
  delete from tmp_daily_lines;
  for x in select l, f.* from jsonb_array_elements(p->'lines') l
           left join erp.goods_families f on f.company_id = v_company and (f.code = upper(btrim(l->>'family')) or f.id::text = btrim(l->>'family')) loop
    if x.id is null then raise exception 'Unknown family: %', x.l->>'family'; end if;
    if exists (select 1 from tmp_daily_lines t where t.family_id = x.id
               and t.tax_code = coalesce(upper(nullif(btrim(x.l->>'tax_code'), '')), x.tax_code)) then raise exception 'Family % appears twice', x.code; end if;
    if nullif(btrim(x.l->>'base'), '') is null or (x.l->>'base')::numeric < 0 then
      raise exception 'Write the sales of family % (without tax)', x.code;
    end if;
    if coalesce(nullif(btrim(x.l->>'shipping'), '')::numeric, 0) < 0 or coalesce(nullif(btrim(x.l->>'orders'), '')::int, 0) < 0 then
      raise exception 'The shipping and the orders of family % cannot be negative', x.code;
    end if;
    insert into tmp_daily_lines values (x.id, x.sales_account_id, round((x.l->>'base')::numeric, 2),
                                         coalesce(upper(nullif(btrim(x.l->>'tax_code'), '')), x.tax_code),
                                         round(coalesce(nullif(btrim(x.l->>'shipping'), '')::numeric, 0), 2), nullif(btrim(x.l->>'orders'), '')::int);
  end loop;
  select string_agg(distinct t.tax_code, ', ') into v_missing from tmp_daily_lines t
  where not exists (select 1 from erp.tax_codes c where c.code = t.tax_code and c.tax_type = v_tt);
  if v_missing is not null then raise exception 'Unknown % rate: %', v_tt, v_missing; end if;
  select string_agg(distinct t.tax_code, ', ') into v_missing from tmp_daily_lines t join erp.tax_codes c on c.code = t.tax_code
  where c.rate_pct > 0 and not exists (select 1 from erp.tax_setup s where s.company_id = v_company and s.tax_code = t.tax_code
                                                                     and s.output_account_id is not null);
  if v_missing is not null then raise exception 'Set up the taxes first: rate % has no output tax account (477)', v_missing; end if;

  -- El impuesto, por tipo (sobre la suma de bases de ese tipo, al céntimo)
  -- 0133: el envío cobrado va en la base, con el tipo de lo vendido
  select coalesce(sum(t.base + t.shipping), 0) into v_base from tmp_daily_lines t;
  select coalesce(sum(round(s.base * c.rate_pct / 100, 2)), 0) into v_tax
  from (select tax_code, sum(base + shipping) as base from tmp_daily_lines group by tax_code) s join erp.tax_codes c on c.code = s.tax_code;
  v_total := v_base + v_tax;
  if v_total <= 0 then raise exception 'The day has no sales'; end if;
  -- 0133 · E2: lo que cobra cada intermediario (marketplace, plataforma…)
  if jsonb_typeof(p->'intermediaries') = 'array' then
    select string_agg(coalesce(q->>'code', '—'), ', ') into v_missing from jsonb_array_elements(p->'intermediaries') q
    where not exists (select 1 from erp.payment_intermediaries i where i.company_id = v_company and i.code = upper(btrim(q->>'code')));
    if v_missing is not null then raise exception 'Unknown intermediary: %', v_missing; end if;
    if exists (select 1 from jsonb_array_elements(p->'intermediaries') q where coalesce(nullif(btrim(q->>'amount'), '')::numeric, 0) < 0) then
      raise exception 'What an intermediary collects cannot be negative';
    end if;
    select coalesce(sum(round(coalesce(nullif(btrim(q->>'amount'), '')::numeric, 0), 2)), 0) into v_interm from jsonb_array_elements(p->'intermediaries') q;
  end if;
  if v_cash + v_card + v_interm <> v_total then
    if v_interm > 0 then
      raise exception 'Cash (%) + card (%) + intermediaries (%) must be the total with tax: %', v_cash, v_card, v_interm, v_total;
    end if;
    raise exception 'Cash (%) + card (%) must be the total with tax: %', v_cash, v_card, v_total;
  end if;
  v_fee := erp.gateway_fee(v_card, v_pct, v_fixed, v_ops);   -- 0133 · E1: % + importe por operación
  if v_fee > v_card then raise exception 'The card fee (%) is more than what was collected by card (%)', v_fee, v_card; end if;
  v_diff := v_counted - v_cash;

  -- Las cuentas
  v_cash_acc := erp.retail_account(v_company, coalesce(nullif(btrim(p->>'cash_account_no'), ''),
    (select g.account_no from erp.gl_accounts g where g.company_id = v_company and g.account_type = 'posting' and g.account_no like '570%' order by g.account_no limit 1)),
    '570', 'Caja');
  v_bank_acc := erp.retail_account(v_company, coalesce(nullif(btrim(p->>'bank_account_no'), ''),
    (select g.account_no from erp.gl_accounts g where g.company_id = v_company and g.account_type = 'posting' and g.account_no like '572%' order by g.account_no limit 1)),
    '572', 'Banco');
  select id into v_partner from erp.business_partners where company_id = v_company and partner_type = 'customer'
    and name = 'Clientes de contado (tiques)';
  if v_partner is null then
    select partner_id into v_partner from erp.create_partner(v_company, 'customer', 'Clientes de contado (tiques)');
  end if;

  -- El asiento resumen del día
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_date, 'Caja del día ' || to_char(v_date, 'DD/MM/YYYY') || ' · ' || v_tickets || ' tiques',
          'T-' || to_char(v_date, 'YYYY-MMDD'))
  returning id into v_entry;
  if v_counted > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, v_cash_acc, v_counted, 0, 'Efectivo contado');
  end if;
  if v_card - v_fee > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, v_bank_acc, v_card - v_fee, 0, 'Tarjeta, menos la comisión');
  end if;
  if v_fee > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '626', 'Comisiones del terminal de pago'), v_fee, 0,
            'Comisión del terminal de pago');
  end if;
  -- 0133 · E2: la venta va por su importe bruto a la deuda del intermediario (4400x), hasta su liquidación
  if v_interm > 0 then
    for x in select i.account_id, i.partner_id, i.name, sum(round((q->>'amount')::numeric, 2)) as amount
             from jsonb_array_elements(p->'intermediaries') q join erp.payment_intermediaries i on i.company_id = v_company and i.code = upper(btrim(q->>'code'))
             group by i.id having sum(round((q->>'amount')::numeric, 2)) > 0 order by min(i.code) loop
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
      values (v_entry, v_company, v_n, x.account_id, x.amount, 0, x.partner_id, 'Lo cobra ' || x.name);
    end loop;
  end if;
  if v_diff < 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '678', 'Gastos excepcionales (descuadres de caja)'), -v_diff, 0,
            'Descuadre de caja: falta dinero');
  end if;
  for x in select t.account_id, sum(t.base) as base from tmp_daily_lines t group by t.account_id having sum(t.base) > 0
           order by (select g.account_no from erp.gl_accounts g where g.id = t.account_id) loop
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    values (v_entry, v_company, v_n, x.account_id, 0, x.base, v_partner, 'Ventas del día');
  end loop;
  for x in select f.id as family_id, f.name, f.shipping_account_id, sum(t.shipping) as shipping from tmp_daily_lines t
           join erp.goods_families f on f.id = t.family_id group by f.id having sum(t.shipping) > 0 order by f.sort, f.code loop
    if x.shipping_account_id is null then   -- 0133: la cuenta del envío cobrado de esta familia, la primera vez
      x.shipping_account_id := erp.retail_account(v_company, null, '705', left('Envío cobrado · ' || x.name, 60));
      update erp.goods_families set shipping_account_id = x.shipping_account_id where id = x.family_id;
      perform erp.assign_like_sales(x.family_id, x.shipping_account_id);
    end if;
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    values (v_entry, v_company, v_n, x.shipping_account_id, 0, x.shipping, v_partner, 'Envío cobrado a los clientes');
  end loop;
  for x in select s.tax_code, s.base, round(s.base * c.rate_pct / 100, 2) as tax, st.output_account_id
           from (select tax_code, sum(base + shipping) as base from tmp_daily_lines group by tax_code) s
           join erp.tax_codes c on c.code = s.tax_code
           join erp.tax_setup st on st.company_id = v_company and st.tax_code = s.tax_code
           where round(s.base * c.rate_pct / 100, 2) > 0 order by s.tax_code loop
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, tax_code, tax_base, description)
    values (v_entry, v_company, v_n, x.output_account_id, 0, x.tax, v_partner, x.tax_code, x.base, 'Impuesto repercutido de los tiques');
  end loop;
  if v_diff > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '778', 'Ingresos excepcionales (descuadres de caja)'), 0, v_diff,
            'Descuadre de caja: sobra dinero');
  end if;
  v_no := erp.post_entry(v_entry);

  -- El resumen de tiques en el libro registro de facturas expedidas
  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, partner_id, invoice_date,
                            posting_date, description, total_base, total_tax, total_amount, entry_id, due_date)
  values (v_company, v_fy.id, 'sale', 'daily_summary', 'T-' || to_char(v_date, 'YYYY-MMDD'), v_partner, v_date, v_date,
          'Resumen de ' || v_tickets || ' tiques del ' || to_char(v_date, 'DD/MM/YYYY'), v_base, v_tax, v_total, v_entry, v_date)
  returning id into v_inv;
  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign)
  select v_inv, v_company, row_number() over (order by q.o, f.sort, f.code, t.tax_code), case q.o when 1 then t.account_id else f.shipping_account_id end,
         case q.o when 1 then f.name else 'Envío · ' || f.name end, q.amount, t.tax_code, 1
  from tmp_daily_lines t join erp.goods_families f on f.id = t.family_id
  cross join lateral (values (1, t.base), (2, t.shipping)) q(o, amount) where q.amount > 0;
  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, deductible, deductible_amount)
  select v_inv, v_company, s.tax_code, s.base, round(s.base * c.rate_pct / 100, 2), true, 0
  from (select tax_code, sum(base + shipping) as base from tmp_daily_lines group by tax_code) s join erp.tax_codes c on c.code = s.tax_code
  where s.base > 0;
  perform set_config('erp.invoice_engine', 'off', true);

  insert into erp.daily_sales (company_id, sale_date, tickets, total_base, total_tax, total, cash, card, card_fee_pct, card_fee,
                               cash_counted, cash_difference, entry_id, invoice_id, card_fee_fixed, card_operations, intermediary)
  values (v_company, v_date, v_tickets, v_base, v_tax, v_total, v_cash, v_card, v_pct, v_fee, v_counted, v_diff, v_entry, v_inv, v_fixed, v_ops, v_interm)
  returning id into v_id;
  insert into erp.daily_sales_lines (daily_sales_id, company_id, family_id, base, tax_code, shipping, orders)
  select v_id, v_company, t.family_id, t.base, t.tax_code, t.shipping, t.orders from tmp_daily_lines t;
  if v_interm > 0 then
    insert into erp.daily_sales_intermediaries (daily_sales_id, company_id, intermediary_id, amount)
    select v_id, v_company, i.id, sum(round((q->>'amount')::numeric, 2)) from jsonb_array_elements(p->'intermediaries') q
    join erp.payment_intermediaries i on i.company_id = v_company and i.code = upper(btrim(q->>'code'))
    group by i.id having sum(round((q->>'amount')::numeric, 2)) > 0;
  end if;

  return jsonb_build_object('id', v_id, 'entry_no', v_no, 'base', v_base, 'tax', v_tax, 'total', v_total,
    'cash', v_cash, 'cash_counted', v_counted, 'cash_difference', v_diff, 'card', v_card, 'card_fee', v_fee, 'card_net', v_card - v_fee,
    'intermediary', v_interm, 'tickets', v_tickets);
end $function$
;

-- 0133 · v0.94.0 · la caja del mes: lo que cobran los intermediarios, el envío y los pedidos
CREATE OR REPLACE FUNCTION erp.daily_sales_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  return jsonb_build_object('year', p_year, 'month', p_month,
    'families', coalesce((select jsonb_agg(jsonb_build_object('code', f.code, 'name', f.name, 'name_en', f.name_en,
                  'tax_code', f.tax_code, 'target_margin', f.target_margin, 'payment_days', f.payment_days) order by f.sort, f.code)
                  from erp.goods_families f where f.company_id = p_company), '[]'::jsonb),
    'days', coalesce((select jsonb_agg(jsonb_build_object('date', d.sale_date, 'tickets', d.tickets, 'base', d.total_base,
                  'tax', d.total_tax, 'total', d.total, 'cash', d.cash, 'card', d.card, 'card_fee', d.card_fee,
                  'card_net', d.card - d.card_fee, 'intermediary', d.intermediary, 'cash_counted', d.cash_counted, 'cash_difference', d.cash_difference,
                  'entry_no', j.entry_no) order by d.sale_date)
                  from erp.daily_sales d join erp.journal_entries j on j.id = d.entry_id
                  where d.company_id = p_company and d.sale_date between v_from and v_to), '[]'::jsonb),
    'intermediaries', coalesce((select jsonb_agg(jsonb_build_object('code', i.code, 'name', i.name) order by i.code)   -- 0133
                  from erp.payment_intermediaries i where i.company_id = p_company), '[]'::jsonb),
    'totals', (select jsonb_build_object('days', count(*), 'tickets', coalesce(sum(d.tickets), 0), 'base', coalesce(sum(d.total_base), 0),
                  'tax', coalesce(sum(d.total_tax), 0), 'total', coalesce(sum(d.total), 0), 'cash', coalesce(sum(d.cash), 0),
                  'card', coalesce(sum(d.card), 0), 'card_fee', coalesce(sum(d.card_fee), 0),
                  'card_net', coalesce(sum(d.card - d.card_fee), 0), 'intermediary', coalesce(sum(d.intermediary), 0), 'cash_counted', coalesce(sum(d.cash_counted), 0),
                  'shortage', coalesce(-sum(d.cash_difference) filter (where d.cash_difference < 0), 0),
                  'surplus', coalesce(sum(d.cash_difference) filter (where d.cash_difference > 0), 0),
                  'avg_ticket', case when sum(d.tickets) > 0 then round(sum(d.total) / sum(d.tickets), 2) end)
               from erp.daily_sales d where d.company_id = p_company and d.sale_date between v_from and v_to),
    'by_family', coalesce((select jsonb_agg(jsonb_build_object('code', f.code, 'name', f.name, 'name_en', f.name_en, 'base', s.base,
                  'shipping', s.shipping, 'orders', s.orders)
                  order by f.sort, f.code)
                  from (select l.family_id, sum(l.base) as base, sum(l.shipping) as shipping, sum(l.orders) as orders from erp.daily_sales_lines l join erp.daily_sales d on d.id = l.daily_sales_id
                        where d.company_id = p_company and d.sale_date between v_from and v_to group by l.family_id) s
                  join erp.goods_families f on f.id = s.family_id), '[]'::jsonb),
    'by_tax', coalesce((select jsonb_agg(jsonb_build_object('tax_code', t.tax_code, 'rate', c.rate_pct, 'base', t.base, 'tax', t.tax)
                  order by c.rate_pct)
                  from (select x.tax_code, sum(x.tax_base) as base, sum(x.tax_amount) as tax from erp.invoice_tax_lines x
                        join erp.daily_sales d on d.invoice_id = x.invoice_id
                        where d.company_id = p_company and d.sale_date between v_from and v_to group by x.tax_code) t
                  join erp.tax_codes c on c.code = t.tax_code), '[]'::jsonb));
end $function$
;

-- 0133 · E4 · la plantilla de tienda online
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

-- 0133 · E4 · la plantilla «online» en los datos del negocio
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
  if v_template not in ('retail', 'hotel', 'online') then raise exception 'Unknown sector template: %', v_template; end if;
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

-- 0133 · las liquidaciones y las devoluciones son del motor (no son asientos a mano)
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
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- 0133 · las comprobaciones reconocen las devoluciones (4999, 300x) y los depósitos descontados en la factura (438)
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
                       or exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))) as module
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

-- 0133 · las comprobaciones saben de qué módulo es cada asiento (devoluciones, recuentos y liquidaciones)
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

-- 0133 · las comprobaciones saben de qué módulo es cada asiento (devoluciones, recuentos y liquidaciones)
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

-- 0133 · el modelo 347 no cuenta las devoluciones de los resúmenes de ventas
CREATE OR REPLACE FUNCTION erp.form_347(p_company uuid, p_year integer)
 RETURNS TABLE(partner_id uuid, partner_name text, vat_registration_no text, op_key text, q1 numeric, q2 numeric, q3 numeric, q4 numeric, total numeric, missing_vat_no boolean)
 LANGUAGE sql
 STABLE
AS $function$
  with x as (
    select i.partner_id, case i.invoice_type when 'purchase' then 'A' else 'B' end as op_key,
           extract(quarter from i.posting_date)::int as q,
           -- importe total de la operación: base + impuesto repercutido + recargo (en la ISP el proveedor no repercute)
           sum(t.tax_base + case when c.rate_category in ('reverse_charge', 'intra_eu_acquisition') then 0 else t.tax_amount end
               + t.surcharge_amount) as amount
    from erp.invoices i
    join erp.invoice_tax_lines t on t.invoice_id = i.id
    join erp.tax_codes c on c.code = t.tax_code
    join erp.business_partners bp on bp.id = i.partner_id
    where i.company_id = p_company and i.posting_date between make_date(p_year, 1, 1) and make_date(p_year, 12, 31)
      and i.withholding_amount = 0                                   -- con retención: van en el 190 / 180
      and i.document_kind <> 'daily_summary'                         -- 0132 · AF-134: los resúmenes de tiques no son operaciones con un tercero identificado
      and not exists (select 1 from erp.sales_returns sr where sr.invoice_id = i.id)   -- 0133: ni las devoluciones de esos resúmenes
      and bp.tax_territory in ('mainland', 'canary_islands', 'ceuta_melilla')
      and c.rate_category not in ('intra_eu', 'intra_eu_acquisition', 'export')
    group by 1, 2, 3
  )
  select x.partner_id, bp.name, bp.vat_registration_no, x.op_key,
         coalesce(sum(x.amount) filter (where x.q = 1), 0), coalesce(sum(x.amount) filter (where x.q = 2), 0),
         coalesce(sum(x.amount) filter (where x.q = 3), 0), coalesce(sum(x.amount) filter (where x.q = 4), 0),
         sum(x.amount), bp.vat_registration_no is null or btrim(bp.vat_registration_no) = ''
  from x join erp.business_partners bp on bp.id = x.partner_id
  group by x.partner_id, bp.name, bp.vat_registration_no, x.op_key
  having abs(sum(x.amount)) > 3005.06                                -- «superior a 3.005,06 €» (art. 33.1)
  order by x.op_key desc, bp.name;
$function$
;

-- 0133 · AF-138 · un depósito retenido por no presentarse deja de estar pendiente
CREATE OR REPLACE FUNCTION erp.advance_pending(p_invoice uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select i.total_base
       - coalesce((select sum(il.amount) from erp.invoice_lines il where il.advance_invoice_id = i.id), 0)
       - coalesce((select sum(il.amount) from erp.invoice_lines il join erp.invoices c on c.id = il.invoice_id
                   where c.corrected_invoice_id = i.id and c.document_kind = 'credit_memo'), 0)
       -- 0133 · AF-138: el depósito que se queda el hotel por un no-show ya no se descuenta de nada
       - coalesce((select sum(st.deposit) from erp.stays st where st.deposit_invoice_id = i.id and st.status = 'no_show'), 0)
  from erp.invoices i where i.id = p_invoice;
$function$
;

-- 0133 · AF-138 · la factura de salida descuenta también los depósitos de la apertura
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
begin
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
    -- v0.35.0: la venta de un inmovilizado se factura a su cuenta (20x / 21x / 22x); la baja la hace el módulo
    if v_type = 'sale' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) <> '7' and left(a.account_no, 2) not in ('20', '21', '22')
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

-- 0133 · AF-138 · el depósito de la reserva devenga el IGIC al cobrarlo: factura de anticipo (438 + 477) y su cobro
CREATE OR REPLACE FUNCTION erp.save_stay(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_in date := nullif(btrim(p->>'check_in'), '')::date;
  v_out date := nullif(btrim(p->>'check_out'), '')::date;
  v_rooms int := coalesce(nullif(btrim(p->>'rooms'), '')::int, 1);
  v_price numeric := round(nullif(btrim(p->>'price'), '')::numeric, 2);
  v_dep numeric := round(coalesce(nullif(btrim(p->>'deposit'), '')::numeric, 0), 2);
  v_dep_date date := nullif(btrim(p->>'deposit_date'), '')::date;
  v_seg text := coalesce(nullif(btrim(p->>'segment'), ''), 'direct');
  v_code text := nullif(btrim(p->>'code'), '');
  v_tax text := upper(nullif(btrim(p->>'tax_code'), ''));
  v_bundle erp.bundles; v_partner erp.business_partners; v_fy erp.fiscal_years; v_tt text;
  v_entry uuid; v_id uuid; v_no int; v_dep_inv uuid; v_dep_total numeric := v_dep; v_dep_acc uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register stays in this company'; end if;
  if v_in is null or v_out is null then raise exception 'Write the check-in and check-out dates'; end if;
  if v_out <= v_in then raise exception 'Check-out must be after check-in (at least one night)'; end if;
  if v_rooms <= 0 then raise exception 'The stay needs at least one room'; end if;
  if v_price is null or v_price <= 0 then raise exception 'Write the price per room and night (without tax)'; end if;
  if v_seg not in ('tour_operator', 'direct', 'online_agency', 'other') then raise exception 'Invalid segment: %', v_seg; end if;
  select * into v_bundle from erp.bundles where company_id = v_company
    and (code = upper(btrim(p->>'bundle')) or id::text = btrim(p->>'bundle'));
  if v_bundle.id is null then raise exception 'Choose the board of the stay (a bundle)'; end if;
  select * into v_partner from erp.business_partners where id = nullif(p->>'partner_id', '')::uuid and company_id = v_company;
  if v_partner.id is null or v_partner.partner_type not in ('customer', 'both') then raise exception 'Choose the customer of the stay'; end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  v_tax := coalesce(v_tax, case v_tt when 'IGIC' then 'IGIC7' else 'IVA10' end);
  if not exists (select 1 from erp.tax_codes t where t.code = v_tax and t.tax_type = v_tt) then raise exception 'Choose a % rate', v_tt; end if;
  if v_dep < 0 then raise exception 'The deposit cannot be negative'; end if;
  if v_dep >= v_rooms * (v_out - v_in) * v_price then raise exception 'The deposit must be less than the stay'; end if;
  if v_dep_date is not null and v_dep_date > v_in then raise exception 'The deposit is collected before check-in'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || v_company));
  if v_code is null then
    select 'E-' || lpad((count(*) + 1)::text, 4, '0') into v_code from erp.stays where company_id = v_company;
  end if;
  if exists (select 1 from erp.stays where company_id = v_company and code = v_code) then raise exception 'Stay % already exists', v_code; end if;
  if v_dep > 0 and v_dep_date is not null then
    -- 0133 · AF-138: el cobro anticipado devenga el IGIC (como en el ADR 0069): factura de anticipo, 438 + 477, y su cobro
    v_fy := erp.open_year_of(v_company, v_dep_date);
    v_dep_acc := erp.adjust_account(v_company, '438', 'Anticipos de clientes');
    select x.invoice_id, x.entry_no into v_dep_inv, v_no from erp.post_invoice(jsonb_build_object('company_id', v_company, 'invoice_type', 'sale',
      'document_kind', 'invoice', 'is_advance', true, 'partner_id', v_partner.id, 'invoice_date', v_dep_date,
      'description', 'Depósito de la reserva ' || v_code || ' · ' || v_partner.name,
      'lines', jsonb_build_array(jsonb_build_object('account_no',
        (select g.account_no from erp.gl_accounts g where g.id = v_dep_acc),
        'amount', v_dep, 'tax_code', v_tax, 'description', 'Depósito de la reserva (anticipo)')))) x;
    select iv.entry_id, iv.total_amount into v_entry, v_dep_total from erp.invoices iv where iv.id = v_dep_inv;
    perform erp.post_payment(jsonb_build_object('company_id', v_company, 'payment_type', 'collection', 'partner_id', v_partner.id,
      'payment_date', v_dep_date, 'cash_account_no', erp.bank_account_of(v_company, p->>'bank_account_no'),
      'applications', jsonb_build_array(jsonb_build_object('invoice_id', v_dep_inv, 'amount', v_dep_total))));
  end if;
  insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, rooms, price, tax_code, deposit,
                         deposit_date, deposit_entry_id, deposit_invoice_id, note)
  values (v_company, v_code, v_seg, v_bundle.id, v_partner.id, v_in, v_out, v_rooms, v_price, v_tax, v_dep, v_dep_date, v_entry, v_dep_inv,
          nullif(btrim(p->>'note'), ''))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code, 'nights', v_rooms * (v_out - v_in), 'amount', v_rooms * (v_out - v_in) * v_price,
    'deposit', v_dep, 'deposit_collected', case when v_dep_inv is null then 0 else v_dep_total end, 'entry_no', v_no);
end $function$
;

-- 0133 · AF-138 · la factura de salida descuenta el depósito (con su IGIC ya declarado)
CREATE OR REPLACE FUNCTION erp.stay_checkout(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_ids uuid[]; v_company uuid; v_partner uuid; v_tax text; v_date date; v_collect boolean := coalesce((p->>'collect')::boolean, true);
  s record; a record; b record; x jsonb; v_lines jsonb := '[]'::jsonb; v_inv uuid; v_inv_no text; v_total numeric; v_dep numeric;
  v_entry uuid; v_pay uuid; v_fy erp.fiscal_years; v_partner_acc uuid; v_dep_acc uuid; v_desc text;
  v_codes text; v_old numeric;
begin
  v_ids := case when jsonb_typeof(p->'stay_ids') = 'array' then (select array_agg(value::uuid) from jsonb_array_elements_text(p->'stay_ids'))
                else array[nullif(p->>'stay_id', '')::uuid] end;
  if v_ids is null or array_length(v_ids, 1) is null or v_ids[1] is null then raise exception 'Choose the stay to invoice'; end if;
  select min(company_id::text)::uuid into v_company from erp.stays where id = any (v_ids);
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to invoice stays in this company'; end if;
  if (select count(distinct company_id) from erp.stays where id = any (v_ids)) > 1
     or (select count(distinct partner_id) from erp.stays where id = any (v_ids)) > 1
     or (select count(distinct tax_code) from erp.stays where id = any (v_ids)) > 1 then
    raise exception 'One invoice: the stays must be of the same customer and tax rate';
  end if;
  if (select count(*) from erp.stays where id = any (v_ids)) <> array_length(v_ids, 1) then raise exception 'Unknown stay'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || v_company));
  for s in select * from erp.stays where id = any (v_ids) loop
    if s.status = 'invoiced' then raise exception 'Stay % is already invoiced', s.code; end if;
    if s.status = 'no_show' then raise exception 'Stay % was a no-show: there is nothing to invoice', s.code; end if;
    if s.status = 'cancelled' then raise exception 'Stay % is cancelled', s.code; end if;
  end loop;
  select partner_id, tax_code, max(check_out), string_agg(code, ', ' order by code) into v_partner, v_tax, v_date, v_codes
  from erp.stays where id = any (v_ids) group by partner_id, tax_code;
  v_date := coalesce(nullif(btrim(p->>'date'), '')::date, v_date);
  if exists (select 1 from erp.stays where id = any (v_ids) and v_date < check_out - 1) then
    raise exception 'The check-out invoice goes from the last night on: % has nights after %', v_codes, to_char(v_date, 'DD/MM/YYYY');
  end if;
  v_fy := erp.open_year_of(v_company, v_date);

  -- 1. Se revierte lo devengado en meses anteriores (la factura lleva la estancia entera)
  for a in select ac.* from erp.stay_accruals ac where ac.stay_id = any (v_ids) and ac.reversal_entry_id is null order by ac.year, ac.month loop
    perform erp.adjust_reverse(a.entry_id, v_date, 'Salida facturada: se revierte el devengo');
    update erp.stay_accruals set reversal_entry_id = (select reversed_by from erp.journal_entries where id = a.entry_id) where id = a.id;
  end loop;

  -- 2. Las líneas: una por parte de cada paquete, sobre el total de ese paquete (un solo redondeo)
  for b in select st.bundle_id, sum(st.rooms * (st.check_out - st.check_in)) as nights, sum(st.rooms * (st.check_out - st.check_in) * st.price) as amount
           from erp.stays st where st.id = any (v_ids) group by st.bundle_id order by 1 loop
    for x in select * from jsonb_array_elements(erp.bundle_split(b.bundle_id, b.amount)) loop
      if (x->>'amount')::numeric <> 0 then
        v_lines := v_lines || jsonb_build_object('account_no', x->>'account_no', 'amount', (x->>'amount')::numeric, 'tax_code', v_tax,
          'description', (x->>'name') || ' · ' || b.nights || ' noches');
      end if;
    end loop;
  end loop;
  -- 0133 · AF-138: los depósitos se descuentan en la factura, con su IGIC ya declarado al cobrarlos: el que tiene su factura de
  -- anticipo la señala; el de la apertura (cobrado el año anterior) va directo contra la 438
  v_dep_acc := erp.adjust_account(v_company, '438', 'Anticipos de clientes');
  for s in select * from erp.stays st where st.id = any (v_ids) and st.deposit > 0 and (st.deposit_invoice_id is not null or st.deposit_entry_id is null) order by st.code loop
    v_lines := v_lines || (jsonb_build_object('account_no', (select g.account_no from erp.gl_accounts g where g.id = v_dep_acc), 'amount', s.deposit,
      'tax_code', v_tax, 'description', 'Depósito de la reserva ' || s.code || ', ya facturado')
      || case when s.deposit_invoice_id is null then '{}'::jsonb else jsonb_build_object('advance_invoice_id', s.deposit_invoice_id) end);
  end loop;
  v_desc := 'Estancia ' || v_codes;
  perform set_config('erp.stay_engine', 'on', true);
  select invoice_id, invoice_no into v_inv, v_inv_no from erp.post_invoice(jsonb_build_object('company_id', v_company, 'invoice_type', 'sale',
    'document_kind', 'invoice', 'partner_id', v_partner, 'invoice_date', v_date, 'description', v_desc, 'lines', v_lines));
  perform set_config('erp.stay_engine', 'off', true);
  select total_amount into v_total from erp.invoices where id = v_inv;

  -- 3. Los depósitos registrados antes de la v0.94.0 (sin factura de anticipo) se aplican como cobro: 438 D / 430 H
  select coalesce(sum(deposit), 0), coalesce(sum(deposit) filter (where deposit_invoice_id is null and deposit_entry_id is not null), 0)
    into v_dep, v_old from erp.stays where id = any (v_ids);
  if v_old > v_total then raise exception 'The deposits (%) are more than the invoice (%)', v_old, v_total; end if;
  if v_old > 0 then
    select gl_account_id into v_partner_acc from erp.business_partners where id = v_partner;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_company, v_fy.id, v_date, 'Depósito aplicado en la factura ' || v_inv_no, v_inv_no) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
      (v_entry, v_company, 1, v_dep_acc, v_old, 0, v_partner, 'Depósito de la reserva'),
      (v_entry, v_company, 2, v_partner_acc, 0, v_old, v_partner, 'Se descuenta de la factura ' || v_inv_no);
    perform erp.post_entry(v_entry);
    insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
    values (v_company, 'collection', v_partner, v_date, v_dep_acc, v_old, 'Depósito aplicado (438)', v_entry) returning id into v_pay;
    insert into erp.payment_applications (payment_id, invoice_id, company_id, amount) values (v_pay, v_inv, v_company, v_old);
  end if;

  -- 4. Lo que falta se cobra al salir (el turoperador paga a su plazo)
  if v_collect and v_total - v_old > 0 then
    perform erp.post_payment(jsonb_build_object('company_id', v_company, 'payment_type', 'collection', 'partner_id', v_partner,
      'payment_date', v_date, 'cash_account_no', erp.bank_account_of(v_company, p->>'bank_account_no'),
      'applications', jsonb_build_array(jsonb_build_object('invoice_id', v_inv, 'amount', v_total - v_old))));
  end if;
  update erp.stays set status = 'invoiced', invoice_id = v_inv, applied_payment_id = v_pay where id = any (v_ids);
  return jsonb_build_object('invoice_id', v_inv, 'invoice_no', v_inv_no, 'total', v_total, 'deposit', v_dep,
    'collected', case when v_collect then v_total - v_old else 0 end, 'lines', v_lines);
end $function$
;

-- ---------------------------------------------------------------------
-- 7) El caso «Malpaís Cosmética, S. L. (ficticio)»: una tienda online de cosmética de aloe, Tenerife, año 2026
-- ---------------------------------------------------------------------
--   Enero exacto (§3.1 del diseño): 3.000 pedidos a 40 € (coste 16): 2.000 por la web y 1.000 por el marketplace. Fuera de
--   Canarias, la web cobra 6 € de envío. Devoluciones esperadas del 8 % (web) y del 12 % (marketplace); reales, 6.000 y 4.000.
--   Contribución 22.288,88 (web) y 4.260,00 (marketplace); por pedido, 11,14 y 4,26. Comunes 15.300. Resultado 11.248,88.
--   Febrero a diciembre (§3.3): los pedidos de enero, salvo noviembre (Black Friday: web ×2 y marketplace ×3, sin cobrar el
--   envío y con el 20 % de devoluciones esperadas en el marketplace). Las devoluciones reales de cada mes son las que se
--   esperaban el mes anterior; el almacén no varía. Noviembre: resultado 32.332,96.
--   Reparto de los pedidos por días: en grupos enteros, para que la comisión de cada día (1,4 % + 0,25 €) salga al céntimo.
--   En «hasta el cierre», las devoluciones esperadas de diciembre y el IGIC del 4.º trimestre los haces tú.
insert into erp.cases (key, sort, title, title_en, description, description_en, tax_territory, legal_form, year, company_name) values
('malpais_cosmetica', 60, 'Malpaís Cosmética, S. L. (ficticio) · una tienda online por dentro',
 'Malpaís Cosmética, S. L. (fictitious) · an online store from the inside',
 'Tienda online de cosmética de aloe en Tenerife (IGIC), año 2026. Vende 3.000 pedidos al mes por dos canales: su web y un marketplace. Vender es fácil; quedarse con el dinero, no: hay que restar devoluciones, comisiones, envíos y publicidad. Lo que importa es lo que deja cada pedido. Enero sale exacto; de febrero a diciembre, el mismo mes con las devoluciones del anterior. En noviembre llega el Black Friday: el doble de pedidos en la web, el triple en el marketplace y menos margen en cada uno. En «hasta el cierre», las devoluciones esperadas de diciembre y el IGIC del 4.º trimestre los haces tú.',
 'An online store of aloe cosmetics in Tenerife (IGIC), year 2026. It sells 3,000 orders a month through two channels: its website and a marketplace. Selling is easy; keeping the money is not: returns, fees, shipping and advertising must be taken off. What matters is what each order leaves. January is exact; February to December repeat the month with the returns of the previous one. In November Black Friday arrives: twice the orders on the website, three times on the marketplace and less margin on each. In «until closing», you post the expected returns of December and the 4th quarter IGIC.',
 'canary_islands', 'sl', 2026, 'Malpaís Cosmética, S. L. (ficticio)')
on conflict (key) do update set sort = excluded.sort, title = excluded.title, title_en = excluded.title_en, description = excluded.description,
  description_en = excluded.description_en, tax_territory = excluded.tax_territory, legal_form = excluded.legal_form, year = excluded.year,
  company_name = excluded.company_name;

delete from erp.case_steps where case_key = 'malpais_cosmetica';
insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('malpais_cosmetica', 1, 'year', '1 de enero', '1 January', 'Balance de apertura', 'Opening balance sheet',
 '206, 215, 30x y 572 a 28x, 400, 4999, 100 y 113 · 140.700', 'La tienda ya vende. Tiene 18.000 de productos en el almacén y 60.000 en el banco. También debe a sus clientes 9.000: las devoluciones que espera de las ventas de diciembre (4999). Y espera recuperar 2.700 de mercancía.',
 'The store is already selling. It has 18,000 of products in stock and 60,000 in the bank. It also owes its customers 9,000: the returns it expects from December sales (4999). And it expects to get back 2,700 of goods.', 'entries', null),
('malpais_cosmetica', 2, 'year', 'Antes de vender', 'Before selling', 'Los dos canales y su política de devoluciones', 'The two channels and their return policy',
 'Sin asiento', 'La web y el marketplace son dos departamentos: cada uno con sus ventas, su coste y sus gastos. En la web vuelve el 8 % de lo vendido; en el marketplace, el 12 %. De lo que vuelve, el 75 % se puede volver a vender.',
 'The website and the marketplace are two departments: each with its sales, its cost and its expenses. On the website 8 % of what is sold comes back; on the marketplace, 12 %. Of what comes back, 75 % can be sold again.', 'online_returns', null),
('malpais_cosmetica', 3, 'year', 'Día 2', 'Day 2', 'Compra de productos', 'Purchase of products',
 '600x y 472 a 400 · enero 45.000 + IGIC', 'Cada producto cuesta 16 €. Se compra lo que se vende, menos lo que ha vuelto y se puede vender otra vez. Se paga a 30 días.',
 'Each product costs €16. What is sold is bought, less what has come back and can be sold again. It is paid at 30 days.', 'invoices', null),
('malpais_cosmetica', 4, 'year', 'Cada día', 'Every day', 'Los pedidos del día', 'The orders of the day',
 '572, 626 y 4400 a 700, 705 y 477', 'Un asiento por día con las ventas de los dos canales. La pasarela cobra los pedidos de la web y se queda el 1,4 % más 0,25 € por pedido (626). El marketplace cobra los suyos: es una deuda con la tienda (4400) por el importe entero. En Canarias, IGIC del 7 %; fuera, exportación sin IGIC.',
 'One entry a day with the sales of both channels. The payment gateway collects the website orders and keeps 1.4 % plus €0.25 per order (626). The marketplace collects its own: it is a debt to the store (4400) for the full amount. In the Canary Islands, 7 % IGIC; outside, exports without IGIC.', 'retail_cash', null),
('malpais_cosmetica', 5, 'year', 'Días 10 y 25', 'Days 10 and 25', 'Llegan devoluciones', 'Returns arrive',
 '4999 y 477 a 572 o 430 · 300 a 300', 'En enero vuelven 6.000 de la web y 4.000 del marketplace. No tocan los ingresos: usan el pasivo que ya se había apuntado (4999). Es una rectificativa, con su IGIC si lo llevaba. Lo que se puede volver a vender (3.000 al coste) entra en el almacén.',
 'In January 6,000 come back from the website and 4,000 from the marketplace. They do not touch income: they use the liability already recorded (4999). It is a credit note, with its IGIC if it had any. What can be sold again (3,000 at cost) goes back into stock.', 'online_returns', null),
('malpais_cosmetica', 6, 'year', 'Día 15 y fin de mes', 'Day 15 and month end', 'El marketplace liquida', 'The marketplace settles',
 '572, 623 y 430 a 4400 · 15.280 + 15.280', 'Cada quincena ingresa el neto: lo que cobró (20.280), menos su comisión del 15 % (3.000) y los reembolsos que ya hizo (2.000). Al banco llegan 15.280, pero la venta fue de 20.280.',
 'Every fortnight it pays the net: what it collected (20,280), less its 15 % fee (3,000) and the refunds it already made (2,000). 15,280 reaches the bank, but the sale was 20,280.', 'online_settlements', null),
('malpais_cosmetica', 7, 'year', 'Fin de mes', 'Month end', 'Envíos y despacho de aduanas', 'Shipping and customs clearance',
 '624, 623 y 472 a 410 · enero 28.550', 'Enviar cuesta 4 € en Canarias y 9 € fuera. Cada devolución, otros 9 €. Cada envío fuera necesita su despacho de aduanas: 1,50 €. En enero, 25.250 de envíos y 3.300 de aduanas.',
 'Shipping costs €4 in the Canary Islands and €9 outside. Each return, another €9. Each parcel sent outside needs its customs clearance: €1.50. In January, 25,250 of shipping and 3,300 of customs.', 'invoices', null),
('malpais_cosmetica', 8, 'year', 'Fin de mes', 'Month end', 'Publicidad de la web', 'Website advertising',
 '627 y 472 a 410 · 9.000', 'La web tiene que buscar a sus clientes: 9.000 al mes. El marketplace ya los tiene, y por eso cobra más comisión.',
 'The website has to find its customers: 9,000 a month. The marketplace already has them, and that is why it charges a higher fee.', 'invoices', null),
('malpais_cosmetica', 9, 'year', 'Día 1 y fin de mes', 'Day 1 and month end', 'Alquiler y programa de la tienda', 'Rent and store software',
 '621, 629 y 472 a 410 y 4751', 'El almacén cuesta 2.000 al mes (con una retención del 19 %) y el programa de la tienda, 500. Son gastos comunes: no son de ningún canal.',
 'The warehouse costs 2,000 a month (with 19 % withholding) and the store software, 500. They are common costs: they belong to no channel.', 'invoices', null),
('malpais_cosmetica', 10, 'year', 'Fin de mes', 'Month end', 'La nómina, en un asiento resumen', 'Payroll as a summary entry',
 '640 y 642 a 4751, 476 y 465 · 12.000', 'El equipo cuesta 12.000 al mes con la Seguridad Social de la empresa. También es un gasto común.',
 'The team costs 12,000 a month with the employer social security. It is also a common cost.', 'entries', null),
('malpais_cosmetica', 11, 'year', 'Fin de mes', 'Month end', 'Amortización', 'Depreciation',
 '680 y 681 a 280 y 281 · 800', 'La tienda online (la aplicación) pierde 500 al mes y las instalaciones del almacén, 300.',
 'The online store (the application) loses 500 a month and the warehouse fittings, 300.', 'entries', null),
('malpais_cosmetica', 12, 'year', 'A 30 días', 'At 30 days', 'Pago al proveedor', 'Paying the supplier',
 '400 a 572', 'La tienda cobra la web al momento, el marketplace cada quincena y paga a 30 días.',
 'The store collects the website at once, the marketplace every fortnight, and pays at 30 days.', 'payments', null),
('malpais_cosmetica', 13, 'year', 'Fin de mes', 'Month end', 'Recuento del almacén', 'Stock count',
 '610x a 300x · enero 3.000', 'Se cuenta lo que queda: 18.000, como siempre. Como entraron 3.000 de devoluciones, el almacén tenía 21.000 en los libros: la diferencia es coste de lo vendido (610).',
 'What is left is counted: 18,000, as always. As 3,000 of returns came in, the books said 21,000: the difference is cost of sales (610).', 'retail_count', null),
('malpais_cosmetica', 14, 'year', 'Fin de mes', 'Month end', 'Las devoluciones que se esperan', 'The returns that are expected',
 '708 a 4999 · 12.200 · 300 a 610 · 3.660', 'De lo vendido en enero volverán 11.200 (6.400 + 4.800). Eso no es ingreso. El pasivo tenía 9.000 y se usaron 10.000, así que hay que apuntar 12.200 (708). La mercancía que volverá es un activo: 3.360 al coste.',
 'Of what was sold in January 11,200 will come back (6,400 + 4,800). That is not income. The liability had 9,000 and 10,000 was used, so 12,200 must be recorded (708). The goods that will come back are an asset: 3,360 at cost.', 'online_returns', null),
('malpais_cosmetica', 15, 'year', 'Cada trimestre', 'Every quarter', 'Liquidación del IGIC', 'IGIC settlement',
 '477 a 472 y 4700', 'Quien exporta casi no repercute IGIC, pero sí lo paga en sus compras. Por eso el resultado sale a su favor: queda pendiente de compensar o de devolver (4700).',
 'An exporter charges almost no IGIC, but pays it on its purchases. That is why the result is in its favour: it is left to offset or to be refunded (4700).', 'settlement', null),
('malpais_cosmetica', 16, 'year', 'Noviembre', 'November', 'El Black Friday', 'Black Friday',
 '708 a 4999 · 36.800', 'El doble de pedidos en la web, el triple en el marketplace y el envío lo paga la tienda. Cada pedido de la web deja 9,78 en vez de 11,31; cada uno del marketplace, 2,84 en vez de 4,36. Se gana más, pero en diciembre vuelven 36.800 de ventas.',
 'Twice the orders on the website, three times on the marketplace, and the store pays the shipping. Each website order leaves 9.78 instead of 11.31; each marketplace one, 2.84 instead of 4.36. It earns more, but in December 36,800 of sales come back.', 'retail_sector', null),
('malpais_cosmetica', 17, 'closing', '31 de diciembre', '31 December', 'Las devoluciones esperadas de diciembre', 'The expected returns of December',
 '708 a 4999 · 300 a 610', 'El último ajuste del año. En «hasta el cierre» lo haces tú, desde «Devoluciones». Después, liquida el IGIC del 4.º trimestre.',
 'The last adjustment of the year. In «until closing» you do it, from «Returns». Then settle the IGIC of the 4th quarter.', 'online_returns', null);

-- Los datos fijos del caso (interna)
create or replace function erp.online_case_data()
returns jsonb language sql immutable as $$
  select jsonb_build_object('price', 40, 'cost', 16, 'shipping', 6, 'tax', 'IGIC7', 'export_tax', 'IGIC_EXP',   -- parámetros (pendientes de validar)
    'web', 2000, 'web_canary', 600, 'mkt', 1000, 'mkt_canary', 200, 'web_peak', 2, 'mkt_peak', 3, 'peak_month', 11,
    'web_rate', 8, 'mkt_rate', 12, 'mkt_peak_rate', 20, 'resale', 75, 'web_canary_returns', 25,
    'fee_pct', 1.4, 'fee_fixed', 0.25, 'mkt_fee_pct', 15, 'ship_canary', 4, 'ship_out', 9, 'customs', 1.5,
    'returns', jsonb_build_object('WEB', 6000, 'MKT', 4000),   -- las de enero; después, las esperadas del mes anterior
    'opening', jsonb_build_object('WEB', 5400, 'MKT', 3600),
    'staff', 12000, 'rent', 2000, 'software', 500, 'ads', 9000);
$$;
revoke all on function erp.online_case_data() from public, anon, authenticated;

-- Los pedidos de un día (interna). Se reparten en grupos enteros: en la web, por cada 5 de Canarias al menos uno de fuera, para
-- que el 1,4 % de cada día salga al céntimo; en el marketplace, la mitad en cada quincena (así las dos liquidaciones son iguales).
create or replace function erp.online_case_orders(p_date date, out web_canary int, out web_out int, out mkt_canary int, out mkt_out int)
language plpgsql immutable as $$
declare
  k jsonb := erp.online_case_data(); d int := extract(day from p_date)::int;
  n int := extract(day from (date_trunc('month', p_date) + interval '1 month' - interval '1 day'))::int;
  v_peak boolean := extract(month from p_date) = (k->>'peak_month')::int;
  wc int; wx int; mc int; mx int; hd int; hn int; g int;
begin
  wc := (k->>'web_canary')::int; wx := (k->>'web')::int - wc; mc := (k->>'mkt_canary')::int; mx := (k->>'mkt')::int - mc;
  if v_peak then
    wc := wc * (k->>'web_peak')::int; wx := wx * (k->>'web_peak')::int; mc := mc * (k->>'mkt_peak')::int; mx := mx * (k->>'mkt_peak')::int;
    web_canary := 25 * ((wc / 25) * d / n - (wc / 25) * (d - 1) / n);   -- sin envío cobrado, de 25 en 25
    web_out := wx * d / n - wx * (d - 1) / n;
  else
    g := (wc / 5) * d / n - (wc / 5) * (d - 1) / n;
    web_canary := 5 * g;
    web_out := g + 5 * (((wx - wc / 5) / 5) * d / n - ((wx - wc / 5) / 5) * (d - 1) / n);
  end if;
  hd := case when d <= 15 then d else d - 15 end; hn := case when d <= 15 then 15 else n - 15 end;
  mkt_canary := (mc / 2) * hd / hn - (mc / 2) * (hd - 1) / hn;
  mkt_out := (mx / 2) * hd / hn - (mx / 2) * (hd - 1) / hn;
end $$;
revoke all on function erp.online_case_orders(date) from public, anon, authenticated;

-- Un mes del caso, día a día
create or replace function erp.online_case_month(e uuid, m int, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  k jsonb := erp.online_case_data(); v_from date := make_date(2026, m, 1); v_to date; d date; o record; r record; v_mk int; f uuid;
  v_peak boolean := m = (k->>'peak_month')::int; v_price numeric := (k->>'price')::numeric; v_rate numeric; v_lines jsonb;
  v_ship numeric; v_card numeric; v_int numeric; v_wret numeric; v_mret numeric; v_half numeric; v_can numeric; v_pm int;
  wc int := 0; wx int := 0; mc int := 0; mx int := 0; v_mkt erp.payment_intermediaries; v_fy uuid; v_gross numeric; v_com numeric; v_ref numeric; v_last date;
  supplier uuid; landlord uuid; carrier uuid; ads uuid; soft uuid; v_ss numeric; v_g numeric; v_irpf numeric; v_ssw numeric; v_due numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_to := (v_from + interval '1 month')::date - 1;
  select id into v_fy from erp.fiscal_years where company_id = e and year = 2026;
  select * into v_mkt from erp.payment_intermediaries where company_id = e and code = 'MKT';
  select id into supplier from erp.business_partners where company_id = e and vat_registration_no = 'B38231007';
  select id into landlord from erp.business_partners where company_id = e and vat_registration_no = 'B38231015';
  select id into carrier  from erp.business_partners where company_id = e and vat_registration_no = 'B38231023';
  select id into ads      from erp.business_partners where company_id = e and vat_registration_no = 'B38231031';
  select id into soft     from erp.business_partners where company_id = e and vat_registration_no = 'B38231049';
  select rate_pct / 100 into v_rate from erp.tax_codes where code = k->>'tax';
  select coalesce(max(entry_no), 0) into v_mk from erp.journal_entries where fiscal_year_id = v_fy;
  -- lo que vuelve este mes: lo que se esperaba el mes anterior (en enero, las cifras del diseño)
  v_pm := m - 1;
  if m = 1 then
    v_wret := (k#>>'{returns,WEB}')::numeric; v_mret := (k#>>'{returns,MKT}')::numeric;
  else
    v_wret := (k->>'web')::numeric * v_price * (k->>'web_rate')::numeric / 100 * case when v_pm = (k->>'peak_month')::int then (k->>'web_peak')::int else 1 end;
    v_mret := (k->>'mkt')::numeric * v_price * case when v_pm = (k->>'peak_month')::int then (k->>'mkt_peak_rate')::numeric / 100 * (k->>'mkt_peak')::int
                                                    else (k->>'mkt_rate')::numeric / 100 end;
  end if;
  if v_peak then   -- 16. En noviembre se espera que vuelva el 20 % del marketplace; en diciembre, otra vez el 12 %
    perform erp.save_return_policy(jsonb_build_object('company_id', e, 'family', 'MKT', 'valid_from', v_from, 'return_rate', k->'mkt_peak_rate', 'resale_pct', k->'resale'));
    perform erp.save_return_policy(jsonb_build_object('company_id', e, 'family', 'MKT', 'valid_from', v_to + 1, 'return_rate', k->'mkt_rate', 'resale_pct', k->'resale'));
  end if;

  for d in select g::date from generate_series(v_from, v_to, interval '1 day') g loop
    -- 12. Lo que vence hoy: el proveedor de productos (30 días)
    for r in select i.id, i.total_amount from erp.invoices i where i.company_id = e and i.partner_id = supplier and i.due_date = d
               and not exists (select 1 from erp.payment_applications a where a.invoice_id = i.id and a.unapplied_on is null) order by i.invoice_no loop
      perform erp.case_payment(e, 'payment', supplier, d, r.id);
      v_mk := erp.retail_case_mark(e, 12, v_mk);
    end loop;
    if d = '2026-01-20' then
      select g.account_no into r from erp.business_partners bp join erp.gl_accounts g on g.id = bp.gl_account_id where bp.company_id = e and bp.vat_registration_no = 'B38231056';
      perform erp.case_entry(e, d, 'Pago a proveedores (saldo de apertura)', jsonb_build_array(jsonb_build_array(r.account_no, 45000, 0), jsonb_build_array('57200001', 0, 45000)));
      v_mk := erp.retail_case_mark(e, 12, v_mk);
    end if;
    -- 9. El alquiler del almacén, el día 1
    if extract(day from d) = 1 then
      f := erp.case_invoice(e, 'purchase', landlord, d, 'ALQ-' || to_char(d, 'MM'), 'Alquiler del almacén',
             jsonb_build_array(jsonb_build_object('account_no', '62100001', 'amount', k->'rent', 'tax_code', 'IGIC7')), 'IRPF19');
      perform erp.case_payment(e, 'payment', landlord, d, f);
      v_mk := erp.retail_case_mark(e, 9, v_mk);
    end if;
    -- 3. La compra del mes: lo que se vende, menos lo devuelto que se puede volver a vender (el almacén no varía)
    if extract(day from d) = 2 then
      perform erp.case_invoice(e, 'purchase', supplier, d, 'PRO-' || to_char(d, 'MM'), 'Compra de productos',
        jsonb_build_array(
          jsonb_build_object('account_no', '60000001', 'tax_code', 'IGIC7', 'amount', (k->>'web')::numeric * case when v_peak then (k->>'web_peak')::int else 1 end * (k->>'cost')::numeric
            - erp.return_goods_cost(v_wret, 100 * (k->>'cost')::numeric / v_price, (k->>'resale')::numeric)),
          jsonb_build_object('account_no', '60000002', 'tax_code', 'IGIC7', 'amount', (k->>'mkt')::numeric * case when v_peak then (k->>'mkt_peak')::int else 1 end * (k->>'cost')::numeric
            - erp.return_goods_cost(v_mret, 100 * (k->>'cost')::numeric / v_price, (k->>'resale')::numeric))));
      v_mk := erp.retail_case_mark(e, 3, v_mk);
    end if;
    -- 4. Los pedidos del día: la web con la pasarela (1,4 % + 0,25 €) y el marketplace, que cobra por la tienda
    select * into o from erp.online_case_orders(d);
    wc := wc + o.web_canary; wx := wx + o.web_out; mc := mc + o.mkt_canary; mx := mx + o.mkt_out;
    v_ship := case when v_peak then 0 else o.web_out * (k->>'shipping')::numeric end;
    v_card := o.web_canary * v_price + round(o.web_canary * v_price * v_rate, 2) + o.web_out * v_price + v_ship;
    v_int := o.mkt_canary * v_price + o.mkt_out * v_price;
    -- el IGIC del día es uno por tipo (sobre la suma de los dos canales): 2,80 por pedido de Canarias, sin redondeos
    v_int := v_int + round((o.web_canary + o.mkt_canary) * v_price * v_rate, 2) - round(o.web_canary * v_price * v_rate, 2);
    select coalesce(jsonb_agg(x.l), '[]'::jsonb) into v_lines from (values
      (o.web_canary, jsonb_build_object('family', 'WEB', 'tax_code', k->'tax', 'base', o.web_canary * v_price, 'orders', o.web_canary)),
      (o.web_out, jsonb_build_object('family', 'WEB', 'tax_code', k->'export_tax', 'base', o.web_out * v_price, 'shipping', v_ship, 'orders', o.web_out)),
      (o.mkt_canary, jsonb_build_object('family', 'MKT', 'tax_code', k->'tax', 'base', o.mkt_canary * v_price, 'orders', o.mkt_canary)),
      (o.mkt_out, jsonb_build_object('family', 'MKT', 'tax_code', k->'export_tax', 'base', o.mkt_out * v_price, 'orders', o.mkt_out))) x(n, l) where x.n > 0;
    perform erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', d, 'lines', v_lines, 'cash', 0, 'card', v_card, 'card_operations', o.web_canary + o.web_out,
      'card_fee_pct', k->'fee_pct', 'card_fee_fixed', k->'fee_fixed', 'intermediaries', jsonb_build_array(jsonb_build_object('code', 'MKT', 'amount', v_int)),
      'cash_account_no', '57000001', 'bank_account_no', '57200001'));
    v_mk := erp.retail_case_mark(e, 4, v_mk);
    -- 5. Las devoluciones, la mitad cada vez: en la web, el 25 % son de Canarias; las del marketplace, todas de fuera
    if extract(day from d) in (10, 25) then
      v_half := v_wret / 2; v_can := v_half * (k->>'web_canary_returns')::numeric / 100;
      perform erp.post_return(jsonb_build_object('company_id', e, 'family', 'WEB', 'date', d, 'parcels', (v_half / v_price)::int, 'bank_account_no', '57200001',
        'lines', jsonb_build_array(jsonb_build_object('tax_code', k->'tax', 'base', v_can), jsonb_build_object('tax_code', k->'export_tax', 'base', v_half - v_can))));
      perform erp.post_return(jsonb_build_object('company_id', e, 'family', 'MKT', 'date', d, 'parcels', (v_mret / 2 / v_price)::int, 'intermediary', 'MKT',
        'lines', jsonb_build_array(jsonb_build_object('tax_code', k->'export_tax', 'base', v_mret / 2))));
      v_mk := erp.retail_case_mark(e, 5, v_mk);
    end if;
    -- 6. El marketplace liquida la quincena
    if extract(day from d) = 15 or d = v_to then
      v_last := case when d = v_to then v_from + 15 else v_from end;
      v_gross := erp.account_balance_in_year(v_mkt.account_id, v_fy, d);
      select round(coalesce(sum(l.base), 0) * (k->>'mkt_fee_pct')::numeric / 100, 2) into v_com from erp.daily_sales_lines l
      join erp.daily_sales s on s.id = l.daily_sales_id join erp.goods_families g on g.id = l.family_id
      where s.company_id = e and g.code = 'MKT' and s.sale_date between v_last and d;
      select coalesce(sum(x.total), 0) into v_ref from erp.sales_returns x where x.intermediary_id = v_mkt.id and x.settlement_id is null;
      perform erp.post_settlement(jsonb_build_object('company_id', e, 'intermediary', 'MKT', 'date', d, 'gross', v_gross, 'commission', v_com, 'refunds', v_ref,
        'net', v_gross - v_com - v_ref, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, 6, v_mk);
    end if;
    -- 15. El 20 del mes siguiente al trimestre: modelos 420 (si sale a ingresar), 111 y 115
    if extract(day from d) = 20 and m in (4, 7, 10) then
      v_due := erp.case_balance(e, '4750', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 420 · ' || (m / 3) || 'T', jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      for r in select g.account_no, erp.case_balance(e, g.account_no, d) as due from erp.gl_accounts g
               where g.company_id = e and g.account_type = 'posting' and g.account_no like '4751%' order by g.account_no loop
        if r.due > 0 then
          perform erp.case_entry(e, d, 'Pago del modelo ' || case when r.account_no = '47510001' then '111' else '115' end || ' · ' || (m / 3) || 'T',
            jsonb_build_array(jsonb_build_array(r.account_no, r.due, 0), jsonb_build_array('57200001', 0, r.due)));
        end if;
      end loop;
      v_mk := erp.retail_case_mark(e, 15, v_mk);
    end if;
  end loop;

  -- 7. Envíos (el de fuera, ligado a la exportación, sin IGIC) y despacho de aduanas
  f := erp.case_invoice(e, 'purchase', carrier, v_to, 'ENV-' || to_char(v_to, 'MM'), 'Envíos, devoluciones y despacho de aduanas',
    jsonb_build_array(
      jsonb_build_object('account_no', '62400001', 'amount', wc * (k->>'ship_canary')::numeric, 'tax_code', 'IGIC7', 'description', 'Envíos en Canarias · web'),
      jsonb_build_object('account_no', '62400002', 'amount', mc * (k->>'ship_canary')::numeric, 'tax_code', 'IGIC7', 'description', 'Envíos en Canarias · marketplace'),
      jsonb_build_object('account_no', '62400001', 'amount', wx * (k->>'ship_out')::numeric, 'tax_code', 'IGIC_E', 'description', 'Envíos fuera de Canarias · web'),
      jsonb_build_object('account_no', '62400002', 'amount', mx * (k->>'ship_out')::numeric, 'tax_code', 'IGIC_E', 'description', 'Envíos fuera de Canarias · marketplace'),
      jsonb_build_object('account_no', '62400001', 'amount', v_wret / v_price * (k->>'ship_out')::numeric, 'tax_code', 'IGIC_E', 'description', 'Portes de las devoluciones · web'),
      jsonb_build_object('account_no', '62400002', 'amount', v_mret / v_price * (k->>'ship_out')::numeric, 'tax_code', 'IGIC_E', 'description', 'Portes de las devoluciones · marketplace'),
      jsonb_build_object('account_no', '62300002', 'amount', wx * (k->>'customs')::numeric, 'tax_code', 'IGIC_E', 'description', 'Despacho de aduanas · web'),
      jsonb_build_object('account_no', '62300003', 'amount', mx * (k->>'customs')::numeric, 'tax_code', 'IGIC_E', 'description', 'Despacho de aduanas · marketplace')));
  perform erp.case_payment(e, 'payment', carrier, v_to, f);
  v_mk := erp.retail_case_mark(e, 7, v_mk);
  -- 8. La publicidad (toda de la web)
  f := erp.case_invoice(e, 'purchase', ads, v_to, 'PUB-' || to_char(v_to, 'MM'), 'Publicidad de la web',
         jsonb_build_array(jsonb_build_object('account_no', '62700001', 'amount', k->'ads', 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', ads, v_to, f);
  v_mk := erp.retail_case_mark(e, 8, v_mk);
  -- 9. El programa de la tienda
  f := erp.case_invoice(e, 'purchase', soft, v_to, 'PRG-' || to_char(v_to, 'MM'), 'Programa de la tienda online',
         jsonb_build_array(jsonb_build_object('account_no', '62900001', 'amount', k->'software', 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', soft, v_to, f);
  v_mk := erp.retail_case_mark(e, 9, v_mk);
  -- 10. La nómina (el coste incluye la Seguridad Social de la empresa: el 24 % del total)
  v_ss := round((k->>'staff')::numeric * 0.24, 2); v_g := (k->>'staff')::numeric - v_ss; v_irpf := round(v_g * 0.15, 2); v_ssw := round(v_g * 0.0635, 2);
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' (asiento resumen)',
    jsonb_build_array(jsonb_build_array('64000001', v_g, 0), jsonb_build_array('64200001', v_ss, 0), jsonb_build_array('4751', 0, v_irpf),
      jsonb_build_array('47600001', 0, v_ss + v_ssw), jsonb_build_array('46500001', 0, v_g - v_irpf - v_ssw)));
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_g - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_g - v_irpf - v_ssw)));
  if m > 1 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_ss + v_ssw, 0), jsonb_build_array('57200001', 0, v_ss + v_ssw)));
  end if;
  v_mk := erp.retail_case_mark(e, 10, v_mk);
  -- 11. La amortización
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'),
    '[["68000001", 500, 0], ["68100001", 300, 0], ["28060001", 0, 500], ["28150001", 0, 300]]');
  v_mk := erp.retail_case_mark(e, 11, v_mk);
  -- 13. El recuento del almacén
  perform erp.post_goods_count(e, 2026, m, '[{"family": "WEB", "final_value": 12000}, {"family": "MKT", "final_value": 6000}]');
  v_mk := erp.retail_case_mark(e, 13, v_mk);
  -- 14. Las devoluciones que se esperan (en «hasta el cierre», las de diciembre las haces tú)
  if m < 12 or p_mode = 'full' then
    perform erp.returns_month_end(e, 2026, m);
    v_mk := erp.retail_case_mark(e, case when m = 12 then 17 when v_peak then 16 else 14 end, v_mk);
  end if;
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- y el IGIC del 4.º trimestre
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $$;
revoke all on function erp.online_case_month(uuid, int, text) from public, anon, authenticated;

-- El cargador (lo llama erp.load_case): la preparación, la apertura y enero. Febrero a diciembre, con erp.case_continue.
create or replace function erp.online_case_malpais(e uuid, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare k jsonb := erp.online_case_data(); c text; v uuid; v_entry uuid; v_sup uuid; v_sup_acc text; x record;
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
  foreach c in array array['57000001:Caja', '57200001:Banco', '20600001:Tienda online (aplicación)', '28060001:Amortización acumulada de aplicaciones informáticas',
    '21500001:Instalaciones del almacén', '28150001:Amortización acumulada de otras instalaciones', '10000001:Capital social', '11300001:Reservas voluntarias',
    '62600001:Comisiones de la pasarela de pago', '62400001:Transportes de ventas · Web', '62400002:Transportes de ventas · Marketplace',
    '62300001:Comisiones del marketplace', '62300002:Despacho de aduanas · Web', '62300003:Despacho de aduanas · Marketplace',
    '62700001:Publicidad de la web', '62100001:Alquiler del almacén', '62900001:Programa de la tienda online',
    '64000001:Sueldos y salarios', '64200001:Seguridad Social a cargo de la empresa', '46500001:Remuneraciones pendientes de pago',
    '47600001:Organismos de la Seguridad Social, acreedores', '68000001:Amortización del inmovilizado intangible',
    '68100001:Amortización del inmovilizado material', '70500001:Envío cobrado · Web'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;

  -- 2. Los dos canales: familia (ventas, coste y almacén), departamento, política de devoluciones e intermediario de cobro
  for x in select * from (values ('WEB', 'Web propia', 'Own website', 1), ('MKT', 'Marketplace', 'Marketplace', 2)) t(code, name, name_en, i) loop
    perform erp.save_goods_family(jsonb_build_object('company_id', e, 'code', x.code, 'name', x.name, 'name_en', x.name_en, 'target_margin', 60,
      'tax_code', k->'tax', 'payment_days', 30, 'sort', x.i * 10, 'stock_account_no', '3000000' || x.i, 'purchase_account_no', '6000000' || x.i,
      'sales_account_no', '7000000' || x.i, 'variation_account_no', '6100000' || x.i));
    perform erp.save_department(jsonb_build_object('company_id', e, 'code', x.code, 'name', x.name, 'name_en', x.name_en, 'kind', 'operating', 'sort', x.i * 10));
  end loop;
  update erp.goods_families set shipping_account_id = (select id from erp.gl_accounts where company_id = e and account_no = '70500001')
  where company_id = e and code = 'WEB';
  perform erp.save_department(jsonb_build_object('company_id', e, 'code', 'COMUN', 'name', 'Comunes', 'name_en', 'Common', 'kind', 'undistributed', 'sort', 30));
  for x in select * from (values ('70000001', 'WEB'), ('70500001', 'WEB'), ('60000001', 'WEB'), ('61000001', 'WEB'), ('62600001', 'WEB'),
      ('62400001', 'WEB'), ('62300002', 'WEB'), ('62700001', 'WEB'),
      ('70000002', 'MKT'), ('60000002', 'MKT'), ('61000002', 'MKT'), ('62300001', 'MKT'), ('62400002', 'MKT'), ('62300003', 'MKT'),
      ('62100001', 'COMUN'), ('62900001', 'COMUN'), ('64000001', 'COMUN'), ('64200001', 'COMUN'), ('68000001', 'COMUN'), ('68100001', 'COMUN')) t(acc, dept) loop
    perform erp.assign_account_department(jsonb_build_object('company_id', e, 'account_no', x.acc, 'department', x.dept));
  end loop;
  perform erp.save_return_policy(jsonb_build_object('company_id', e, 'family', 'WEB', 'valid_from', '2026-01-01', 'return_rate', k->'web_rate', 'resale_pct', k->'resale',
    'liability_account_no', '49990001', 'returns_account_no', '70800001', 'right_account_no', '30000003'));
  perform erp.save_return_policy(jsonb_build_object('company_id', e, 'family', 'MKT', 'valid_from', '2026-01-01', 'return_rate', k->'mkt_rate', 'resale_pct', k->'resale',
    'liability_account_no', '49990002', 'returns_account_no', '70800002', 'right_account_no', '30000004'));
  perform erp.save_intermediary(jsonb_build_object('company_id', e, 'code', 'MKT', 'name', 'Marketplace (ficticio)', 'kind', 'marketplace',
    'commission_pct', k->'mkt_fee_pct', 'commission_account_no', '62300001'));
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'template', 'online'));

  -- Los terceros (todos ficticios)
  select partner_id into v from erp.create_partner(e, 'vendor', 'Laboratorio Ficticio del Aloe SL', 'B38231007');
  update erp.business_partners set payment_days = 30 where id = v;
  perform erp.create_partner(e, 'creditor', 'Naves Ficticias del Sur SL', 'B38231015');
  perform erp.create_partner(e, 'creditor', 'Transportes Ficticios Entre Islas SL', 'B38231023');
  perform erp.create_partner(e, 'creditor', 'Publicidad Ficticia Alisios SL', 'B38231031');
  perform erp.create_partner(e, 'creditor', 'Programas Ficticios Teide SL', 'B38231049');
  select partner_id, account_no into v_sup, v_sup_acc from erp.create_partner(e, 'vendor', 'Proveedores varios (saldo de apertura)', 'B38231056');

  -- 1. El balance de apertura (01-01-2026): con el pasivo por las devoluciones que se esperan de diciembre
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  select v_entry, e, x2.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x2.acc), x2.d, x2.c,
         case when x2.acc = v_sup_acc then v_sup end
  from (values (1, '20600001', 24000::numeric, 0::numeric), (2, '21500001', 36000, 0), (3, '28060001', 0, 6000), (4, '28150001', 0, 3600),
               (5, '30000001', 12000, 0), (6, '30000002', 6000, 0), (7, '30000003', 1620, 0), (8, '30000004', 1080, 0), (9, '57200001', 60000, 0),
               (10, v_sup_acc, 0, 45000), (11, '49990001', 0, (k#>>'{opening,WEB}')::numeric), (12, '49990002', 0, (k#>>'{opening,MKT}')::numeric),
               (13, '10000001', 0, 60000), (14, '11300001', 0, 17100)) x2(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  perform erp.retail_case_mark(e, 1, 0);

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.online_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'malpais_cosmetica', p_mode, 2)
  on conflict (company_id) do update set case_key = excluded.case_key, next_month = 2, mode = excluded.mode, updated_at = now();
end $$;
revoke all on function erp.online_case_malpais(uuid, text) from public, anon;
grant execute on function erp.online_case_malpais(uuid, text) to authenticated;

-- 0133 · load_case: la tienda online tiene su cargador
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

-- 0133 · case_continue: la tienda online también se carga por meses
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
    else raise exception 'Case % does not load by months', l.case_key; end if;
    l.next_month := l.next_month + 1; i := i + 1;
  end loop;
  update erp.case_loads set next_month = l.next_month, updated_at = now() where company_id = p_company;
  return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
    'left', greatest(l.last_month - l.next_month + 1, 0), 'done', l.next_month > l.last_month,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
end $function$
;

-- ---------------------------------------------------------------------
-- 8) AF-138 · Los pasos del caso del hotel dicen lo que pasa ahora: el depósito devenga el IGIC al cobrarlo
-- ---------------------------------------------------------------------
update erp.case_steps set
  why = 'El hotel ya funciona: edificio de 4.000.000 e instalaciones de 1.800.000 (con su amortización), 300.000 en el banco, un préstamo de 1.600.000 y 20.000 de depósitos de reservas de enero cobrados en diciembre (438). El IGIC de esos depósitos se declaró en diciembre.',
  why_en = 'The hotel is already running: a building of 4,000,000 and fittings of 1,800,000 (with their depreciation), 300,000 in the bank, a loan of 1,600,000 and 20,000 of January booking deposits collected in December (438). The IGIC of those deposits was declared in December.'
where case_key = 'cardon_azul' and n = 1;
update erp.case_steps set entry = '572 a 430 · 430 a 438 y 477 · 25.000 + 1.750',
  why = 'El cliente directo paga un depósito al reservar. Aún no hay servicio: es un anticipo (438). Pero el IGIC se debe desde que se cobra, así que el hotel hace una factura de anticipo: 25.000 más 1.750 de IGIC. Cada mes entran 25.000 de depósitos para el mes siguiente.',
  why_en = 'The direct guest pays a deposit when booking. There is no service yet: it is an advance (438). But IGIC is due as soon as it is collected, so the hotel issues an advance invoice: 25,000 plus 1,750 of IGIC. Every month 25,000 of deposits come in for the next month.'
where case_key = 'cardon_azul' and n = 3;
update erp.case_steps set entry = '430 y 438 a 705 y 477 · 572 a 430',
  why = 'La factura de salida lleva alojamiento (113,75 por noche) y desayuno (26,25), y descuenta el depósito de la 438. El IGIC del depósito ya se declaró al cobrarlo: ahora solo se repercute el del resto, que se paga con tarjeta.',
  why_en = 'The check-out invoice carries room (113.75 per night) and breakfast (26.25), and deducts the deposit in 438. The IGIC of the deposit was already declared when it was collected: now only the rest carries IGIC, and it is paid by card.'
where case_key = 'cardon_azul' and n = 5;
update erp.case_steps set
  why = 'Cada uno había dejado el 30 % de 3 noches (126). El hotel se queda el depósito: es una indemnización, no una venta (759). El IGIC del depósito se declaró al cobrarlo; si se puede rectificar está pendiente de validar.',
  why_en = 'Each had paid 30 % of 3 nights (126). The hotel keeps the deposit: it is compensation, not a sale (759). The IGIC of the deposit was declared when it was collected; whether it can be corrected is to be validated.'
where case_key = 'cardon_azul' and n = 7;
update erp.case_steps set
  why = 'Alojamiento y restauración llevan IGIC al 7 %. Se devenga al facturar y, en los depósitos, al cobrarlos (pendiente de validar: lo dormido y no facturado y el turoperador extranjero).',
  why_en = 'Rooms and restaurant carry 7 % IGIC. It accrues on invoicing and, for deposits, when they are collected (to be validated: nights slept and not invoiced, and the foreign tour operator).'
where case_key = 'cardon_azul' and n = 15;
