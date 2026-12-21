-- =====================================================================
-- 0131 · v0.92.0 · CASO 1 DE 5: un supermercado (comercio al por menor) (ADR 0103)
-- ---------------------------------------------------------------------
-- Diseño v0.92.0 (21-12-2026). Tres piezas que sirven a cualquier comercio u hostelería, no solo a este caso:
--   C1 · Caja diaria (erp.daily_sales, erp.post_daily_sales): un asiento resumen por día de caja, con la venta por
--        familia y por tipo de IGIC, el efectivo (570), la tarjeta neta (572), la comisión del terminal (626) y el
--        descuadre (678 si falta dinero, 778 si sobra). Una caja por día. La venta queda en el libro registro de
--        facturas expedidas como «resumen de tiques» (invoices.document_kind = 'daily_summary'), para que la
--        liquidación del IGIC cuadre con la contabilidad.
--   C2 · Recuento mensual por familia (erp.goods_families, erp.post_goods_count, erp.goods_shrinkage,
--        erp.goods_margin): inventario periódico, como prevé el PGC para el comercio. Compras a la 600 de cada familia y,
--        cada mes, recuento con la variación a la 610 de la familia. La merma conocida se apunta sin asiento (va dentro de
--        la 610); la desconocida sale del recuento por el método del margen:
--          coste teórico = ventas × (1 − margen objetivo)
--          merma desconocida = existencias iniciales + compras − coste teórico − merma conocida − existencias finales
--        El rappel (609) se enseña aparte: baja el coste real, pero no es merma.
--        erp.post_inventory (0047) no sirve: es un recuento por ejercicio. El recuento mensual tiene el suyo.
--   C3 · Ficha del sector (erp.business_facts, erp.sector_kpis): margen bruto, merma sobre ventas, días de stock,
--        periodos medios de pago y cobro, ciclo del dinero, ventas por m², tique medio, resultado sobre ventas y fondo de
--        maniobra, con su explicación. La plantilla es «comercio»; la estructura queda lista para las siguientes.
-- Criterios del planificador, todos PENDIENTES DE VALIDAR por Diosvely (ADR 0103): régimen general del IGIC para la
-- sociedad; tipos por familia como parámetros (frescos y panadería 0 %, alimentación 3 %, bebidas y droguería 7 %);
-- comisión a la 626; descuadre a la 678 y la 778; rappel a la 609 con su IGIC; perecederos a 30 días y el resto a 60.
-- El caso «Autoservicio Tajinaste Rojo, S. L. (ficticio)»: Tenerife, 600 m², año 2026 completo (erp.retail_case_tajinaste).
-- También: AF-131 (un anticipo en divisa se paga o se cobra al tipo de su factura, con aviso) y AF-133 (aviso de que la
-- importación paga el IGIC en la aduana).
-- Pruebas: fase 115 (nueva) y fase 114 (AF-131). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
-- Las familias de mercaderías: sus cuentas, su margen objetivo, su IGIC y su plazo de pago
create table if not exists erp.goods_families (
  id                   uuid primary key default gen_random_uuid(),
  company_id           uuid not null references erp.companies (id) on delete cascade,
  code                 text not null check (code ~ '^[0-9A-Z]{1,8}$'),
  name                 text not null check (length(btrim(name)) between 1 and 60),
  name_en              text check (length(name_en) <= 60),
  stock_account_id     uuid not null references erp.gl_accounts (id) on delete cascade,   -- 300x
  purchase_account_id  uuid not null references erp.gl_accounts (id) on delete cascade,   -- 600x
  sales_account_id     uuid not null references erp.gl_accounts (id) on delete cascade,   -- 700x
  variation_account_id uuid not null references erp.gl_accounts (id) on delete cascade,   -- 610x
  rebate_account_id    uuid references erp.gl_accounts (id) on delete cascade,            -- 609x (si tiene rappels)
  target_margin        numeric(5, 2) not null check (target_margin >= 0 and target_margin < 100),
  tax_code             text not null references erp.tax_codes (code),
  payment_days         int not null default 60 check (payment_days between 0 and 60),
  sort                 int not null default 0,
  created_at           timestamptz not null default now(),
  unique (company_id, code)
);
comment on table erp.goods_families is 'Families of goods of a shop: accounts (300x, 600x, 700x, 610x, 609x), target gross margin, tax rate and payment days';

-- La caja de cada día (una por día)
create table if not exists erp.daily_sales (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid not null references erp.companies (id) on delete cascade,
  sale_date       date not null,
  tickets         int not null check (tickets > 0),
  total_base      numeric(15, 2) not null,
  total_tax       numeric(15, 2) not null,
  total           numeric(15, 2) not null,
  cash            numeric(15, 2) not null check (cash >= 0),          -- efectivo teórico (lo que dicen los tiques)
  card            numeric(15, 2) not null check (card >= 0),          -- cobrado con tarjeta (bruto)
  card_fee_pct    numeric(6, 3) not null default 0 check (card_fee_pct >= 0 and card_fee_pct < 10),
  card_fee        numeric(15, 2) not null default 0,                  -- comisión del terminal (626)
  cash_counted    numeric(15, 2) not null check (cash_counted >= 0),  -- efectivo contado al cerrar la caja
  cash_difference numeric(15, 2) not null default 0,                  -- contado − teórico: − falta (678) · + sobra (778)
  entry_id        uuid not null references erp.journal_entries (id) on delete cascade,
  invoice_id      uuid references erp.invoices (id) on delete cascade, -- el resumen de tiques en el libro registro
  created_by      uuid default auth.uid(),
  created_at      timestamptz not null default now(),
  unique (company_id, sale_date),
  check (cash + card = total)
);
comment on table erp.daily_sales is 'Daily cash register summary (one per day): sales by family and tax rate, cash, card net of the fee and cash difference';

create table if not exists erp.daily_sales_lines (
  daily_sales_id uuid not null references erp.daily_sales (id) on delete cascade,
  company_id     uuid not null references erp.companies (id) on delete cascade,
  family_id      uuid not null references erp.goods_families (id) on delete cascade,
  base           numeric(15, 2) not null check (base >= 0),
  tax_code       text not null references erp.tax_codes (code),
  primary key (daily_sales_id, family_id)
);
comment on table erp.daily_sales_lines is 'Sales of a day by family (tax base and tax rate)';

-- Mermas conocidas (caducado, rotura, avería): sin asiento, quedan dentro de la 610 del recuento
create table if not exists erp.goods_shrinkage (
  id           uuid primary key default gen_random_uuid(),
  company_id   uuid not null references erp.companies (id) on delete cascade,
  family_id    uuid not null references erp.goods_families (id) on delete cascade,
  shrink_date  date not null,
  amount       numeric(15, 2) not null check (amount > 0),   -- a coste
  reason       text not null check (reason in ('expired', 'breakage', 'breakdown', 'other')),
  note         text check (length(note) <= 200),
  created_by   uuid default auth.uid(),
  created_at   timestamptz not null default now()
);
comment on table erp.goods_shrinkage is 'Known shrinkage at cost (expired, breakage, breakdown). No entry: it stays inside the stock variation (610) of the count';

-- El recuento de cada mes
create table if not exists erp.goods_counts (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  year        int not null,
  month       int not null check (month between 1 and 12),
  count_date  date not null,
  entry_id    uuid references erp.journal_entries (id) on delete cascade,
  status      text not null default 'posted' check (status in ('posted', 'undone')),
  undo_entry_id uuid references erp.journal_entries (id) on delete cascade,
  created_by  uuid default auth.uid(),
  created_at  timestamptz not null default now()
);
create unique index if not exists goods_counts_month_uq on erp.goods_counts (company_id, year, month) where status = 'posted';
comment on table erp.goods_counts is 'Monthly count of goods by family (periodic inventory): the variation goes to 610 of each family';

create table if not exists erp.goods_count_lines (
  count_id       uuid not null references erp.goods_counts (id) on delete cascade,
  company_id     uuid not null references erp.companies (id) on delete cascade,
  family_id      uuid not null references erp.goods_families (id) on delete cascade,
  initial_value  numeric(15, 2) not null,
  final_value    numeric(15, 2) not null check (final_value >= 0),
  primary key (count_id, family_id)
);

-- Datos del negocio de cada mes (superficie, plantilla): la base de los indicadores del sector
create table if not exists erp.business_facts (
  company_id  uuid not null references erp.companies (id) on delete cascade,
  year        int not null,
  month       int not null check (month between 1 and 12),
  surface_m2  numeric(10, 2) check (surface_m2 > 0),
  staff       numeric(8, 2) check (staff >= 0),
  template    text not null default 'retail' check (template in ('retail')),
  primary key (company_id, year, month)
);
comment on table erp.business_facts is 'Business data by month (sales area, staff) and sector template, for the sector indicators';

create index if not exists goods_families_company_idx on erp.goods_families (company_id, sort);
create index if not exists daily_sales_entry_idx on erp.daily_sales (entry_id);
create index if not exists daily_sales_invoice_idx on erp.daily_sales (invoice_id);
create index if not exists daily_sales_lines_family_idx on erp.daily_sales_lines (family_id);
create index if not exists daily_sales_lines_company_idx on erp.daily_sales_lines (company_id);
create index if not exists goods_shrinkage_family_idx on erp.goods_shrinkage (family_id, shrink_date);
create index if not exists goods_shrinkage_company_idx on erp.goods_shrinkage (company_id, shrink_date);
create index if not exists goods_counts_entry_idx on erp.goods_counts (entry_id);
create index if not exists goods_counts_undo_idx on erp.goods_counts (undo_entry_id);
create index if not exists goods_count_lines_family_idx on erp.goods_count_lines (family_id);
create index if not exists goods_count_lines_company_idx on erp.goods_count_lines (company_id);
create index if not exists goods_families_accounts_idx on erp.goods_families (stock_account_id);
create index if not exists goods_families_purchase_idx on erp.goods_families (purchase_account_id);
create index if not exists goods_families_sales_idx on erp.goods_families (sales_account_id);
create index if not exists goods_families_variation_idx on erp.goods_families (variation_account_id);
create index if not exists goods_families_rebate_idx on erp.goods_families (rebate_account_id);

do $$ declare t text; begin
  foreach t in array array['goods_families', 'daily_sales', 'daily_sales_lines', 'goods_shrinkage', 'goods_counts',
                           'goods_count_lines', 'business_facts'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- El resumen de tiques de un día va al libro registro de facturas expedidas (una «factura» más, de otra clase)
do $$ declare c text; begin
  select conname into c from pg_constraint where conrelid = 'erp.invoices'::regclass and contype = 'c'
    and pg_get_constraintdef(oid) like '%document_kind%' and pg_get_constraintdef(oid) not like '%daily_summary%';
  if c is not null then
    execute format('alter table erp.invoices drop constraint %I', c);
    alter table erp.invoices add constraint invoices_document_kind_check
      check (document_kind in ('invoice', 'credit_memo', 'daily_summary'));
  end if;
end $$;
comment on column erp.invoices.document_kind is 'invoice · credit_memo · daily_summary (summary of the simplified invoices of a day, from erp.post_daily_sales)';

-- ---------------------------------------------------------------------
-- 2) El cálculo (funciones puras; Vitest comprueba lo mismo en src/retail.js)
-- ---------------------------------------------------------------------
-- Coste teórico de lo vendido con el margen objetivo: ventas × (1 − margen)
create or replace function erp.goods_theoretical_cost(p_sales numeric, p_margin_pct numeric)
returns numeric language sql immutable as $$ select round(p_sales * (1 - p_margin_pct / 100), 2) $$;
-- Merma desconocida por el método del margen: lo que tenía que quedar y no está
create or replace function erp.goods_unknown_shrink(p_initial numeric, p_purchases numeric, p_theoretical numeric,
                                                    p_known numeric, p_final numeric)
returns numeric language sql immutable as $$ select p_initial + p_purchases - p_theoretical - p_known - p_final $$;
-- Comisión del terminal de pago, al céntimo
create or replace function erp.card_fee(p_card numeric, p_pct numeric)
returns numeric language sql immutable as $$ select round(p_card * p_pct / 100, 2) $$;
revoke all on function erp.goods_theoretical_cost(numeric, numeric), erp.goods_unknown_shrink(numeric, numeric, numeric, numeric, numeric),
  erp.card_fee(numeric, numeric) from public, anon;
grant execute on function erp.goods_theoretical_cost(numeric, numeric), erp.goods_unknown_shrink(numeric, numeric, numeric, numeric, numeric),
  erp.card_fee(numeric, numeric) to authenticated;

-- La cuenta de una familia: la que se da o una subcuenta nueva del grupo (interna)
create or replace function erp.retail_account(p_company uuid, p_no text, p_prefix text, p_name text)
returns uuid language plpgsql security definer set search_path = erp, public as $$
declare v erp.gl_accounts; v_no text;
begin
  v_no := nullif(btrim(p_no), '');
  if v_no is not null then
    select * into v from erp.gl_accounts where company_id = p_company and account_no = v_no;
    if found then
      if v.account_type <> 'posting' or v.account_no not like p_prefix || '%' then
        raise exception 'Account % must be a % subaccount', v_no, p_prefix;
      end if;
      return v.id;
    end if;
    if v_no not like p_prefix || '%' then raise exception 'Account % must be a % subaccount', v_no, p_prefix; end if;
    perform erp.create_posting_account(p_company, v_no, p_name);
    return (select id from erp.gl_accounts where company_id = p_company and account_no = v_no);
  end if;
  -- sin número: la siguiente subcuenta libre del grupo (cada familia, la suya)
  select coalesce(max(substr(g.account_no, length(p_prefix) + 1)::bigint), 0) + 1 into v_no
  from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like p_prefix || '%'
    and substr(g.account_no, length(p_prefix) + 1) ~ '^[0-9]+$';
  v_no := p_prefix || lpad(v_no, (select posting_account_digits from erp.companies where id = p_company) - length(p_prefix), '0');
  return erp.create_posting_account(p_company, v_no, p_name);
end $$;
revoke all on function erp.retail_account(uuid, text, text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) C2 · Las familias
--   p: { company_id, code, name, name_en, target_margin, tax_code, payment_days, sort,
--        stock_account_no, purchase_account_no, sales_account_no, variation_account_no, rebate_account_no }
-- ---------------------------------------------------------------------
create or replace function erp.save_goods_family(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code    text := upper(btrim(p->>'code'));
  v_name    text := btrim(p->>'name');
  v_margin  numeric := nullif(btrim(p->>'target_margin'), '')::numeric;
  v_tax     text := upper(btrim(p->>'tax_code'));
  v_days    int := coalesce(nullif(btrim(p->>'payment_days'), '')::int, 60);
  v_tt      text;
  v_id      uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Family code: up to 8 letters or digits'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the family'; end if;
  if v_margin is null or v_margin < 0 or v_margin >= 100 then raise exception 'The target margin is a percentage from 0 to 99.99'; end if;
  if v_days < 0 or v_days > 60 then
    raise exception 'Payment days from 0 to 60 (Law 3/2004: 60 days at most; 30 for perishable food)';
  end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  if not exists (select 1 from erp.tax_codes t where t.code = v_tax and t.tax_type = v_tt) then
    raise exception 'Choose a % rate for the family', v_tt;
  end if;
  insert into erp.goods_families (company_id, code, name, name_en, stock_account_id, purchase_account_id, sales_account_id,
                                  variation_account_id, rebate_account_id, target_margin, tax_code, payment_days, sort)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''),
          erp.retail_account(v_company, p->>'stock_account_no', '300', 'Mercaderías · ' || v_name),
          erp.retail_account(v_company, p->>'purchase_account_no', '600', 'Compras · ' || v_name),
          erp.retail_account(v_company, p->>'sales_account_no', '700', 'Ventas · ' || v_name),
          erp.retail_account(v_company, p->>'variation_account_no', '610', 'Variación de existencias · ' || v_name),
          case when nullif(btrim(p->>'rebate_account_no'), '') is not null
               then erp.retail_account(v_company, p->>'rebate_account_no', '609', 'Rappels por compras · ' || v_name) end,
          round(v_margin, 2), v_tax, v_days, coalesce(nullif(btrim(p->>'sort'), '')::int, 0))
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en,
    target_margin = excluded.target_margin, tax_code = excluded.tax_code, payment_days = excluded.payment_days,
    sort = excluded.sort, rebate_account_id = coalesce(excluded.rebate_account_id, erp.goods_families.rebate_account_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code);
end $$;

-- La familia por código o por id (interna)
create or replace function erp.goods_family(p_company uuid, p_ref text)
returns erp.goods_families language sql stable security definer set search_path = erp, public as $$
  select f.* from erp.goods_families f where f.company_id = p_company
    and (f.code = upper(btrim(p_ref)) or f.id::text = btrim(p_ref)) limit 1;
$$;
revoke all on function erp.goods_family(uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) C1 · La caja del día
--   p: { company_id, date, tickets, lines: [{ family, base, tax_code (opcional: el de la familia) }],
--        cash, card, card_fee_pct, cash_counted (opcional: el efectivo teórico), cash_account_no (570…),
--        bank_account_no (572…) }
--   Asiento: 570 D efectivo contado · 572 D tarjeta neta · 626 D comisión · 678 D si falta dinero
--          / 70x H por familia · 477 H por tipo de IGIC · 778 H si sobra.
-- ---------------------------------------------------------------------
create or replace function erp.post_daily_sales(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := nullif(btrim(p->>'date'), '')::date;
  v_tickets int := nullif(btrim(p->>'tickets'), '')::int;
  v_cash    numeric := round(coalesce(nullif(btrim(p->>'cash'), '')::numeric, 0), 2);
  v_card    numeric := round(coalesce(nullif(btrim(p->>'card'), '')::numeric, 0), 2);
  v_pct     numeric := coalesce(nullif(btrim(p->>'card_fee_pct'), '')::numeric, 0);
  v_counted numeric;
  v_fy      erp.fiscal_years;
  v_cash_acc uuid; v_bank_acc uuid; v_partner uuid;
  v_base numeric; v_tax numeric; v_total numeric; v_fee numeric; v_diff numeric;
  v_entry uuid; v_inv uuid; v_id uuid; v_no int; v_n int := 0;
  x record; v_missing text; v_tt text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register sales in this company'; end if;
  if v_date is null then raise exception 'Choose the date of the cash register'; end if;
  if v_tickets is null or v_tickets <= 0 then raise exception 'Write the number of tickets of the day'; end if;
  if jsonb_typeof(p->'lines') <> 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write the sales of at least one family'; end if;
  if v_cash < 0 or v_card < 0 then raise exception 'Cash and card cannot be negative'; end if;
  if v_pct < 0 or v_pct >= 10 then raise exception 'The card fee is a percentage from 0 to 9.999'; end if;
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
  create temp table if not exists tmp_daily_lines (family_id uuid, account_id uuid, base numeric, tax_code text) on commit drop;
  delete from tmp_daily_lines;
  for x in select l, f.* from jsonb_array_elements(p->'lines') l
           left join erp.goods_families f on f.company_id = v_company and (f.code = upper(btrim(l->>'family')) or f.id::text = btrim(l->>'family')) loop
    if x.id is null then raise exception 'Unknown family: %', x.l->>'family'; end if;
    if exists (select 1 from tmp_daily_lines t where t.family_id = x.id) then raise exception 'Family % appears twice', x.code; end if;
    if nullif(btrim(x.l->>'base'), '') is null or (x.l->>'base')::numeric < 0 then
      raise exception 'Write the sales of family % (without tax)', x.code;
    end if;
    insert into tmp_daily_lines values (x.id, x.sales_account_id, round((x.l->>'base')::numeric, 2),
                                         coalesce(upper(nullif(btrim(x.l->>'tax_code'), '')), x.tax_code));
  end loop;
  select string_agg(distinct t.tax_code, ', ') into v_missing from tmp_daily_lines t
  where not exists (select 1 from erp.tax_codes c where c.code = t.tax_code and c.tax_type = v_tt);
  if v_missing is not null then raise exception 'Unknown % rate: %', v_tt, v_missing; end if;
  select string_agg(distinct t.tax_code, ', ') into v_missing from tmp_daily_lines t join erp.tax_codes c on c.code = t.tax_code
  where c.rate_pct > 0 and not exists (select 1 from erp.tax_setup s where s.company_id = v_company and s.tax_code = t.tax_code
                                                                     and s.output_account_id is not null);
  if v_missing is not null then raise exception 'Set up the taxes first: rate % has no output tax account (477)', v_missing; end if;

  -- El impuesto, por tipo (sobre la suma de bases de ese tipo, al céntimo)
  select coalesce(sum(t.base), 0) into v_base from tmp_daily_lines t;
  select coalesce(sum(round(s.base * c.rate_pct / 100, 2)), 0) into v_tax
  from (select tax_code, sum(base) as base from tmp_daily_lines group by tax_code) s join erp.tax_codes c on c.code = s.tax_code;
  v_total := v_base + v_tax;
  if v_total <= 0 then raise exception 'The day has no sales'; end if;
  if v_cash + v_card <> v_total then
    raise exception 'Cash (%) + card (%) must be the total with tax: %', v_cash, v_card, v_total;
  end if;
  v_fee := erp.card_fee(v_card, v_pct);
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
  for x in select s.tax_code, s.base, round(s.base * c.rate_pct / 100, 2) as tax, st.output_account_id
           from (select tax_code, sum(base) as base from tmp_daily_lines group by tax_code) s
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
  select v_inv, v_company, row_number() over (order by f.sort, f.code), t.account_id, f.name, t.base, t.tax_code, 1
  from tmp_daily_lines t join erp.goods_families f on f.id = t.family_id where t.base > 0;
  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, deductible, deductible_amount)
  select v_inv, v_company, s.tax_code, s.base, round(s.base * c.rate_pct / 100, 2), true, 0
  from (select tax_code, sum(base) as base from tmp_daily_lines group by tax_code) s join erp.tax_codes c on c.code = s.tax_code
  where s.base > 0;
  perform set_config('erp.invoice_engine', 'off', true);

  insert into erp.daily_sales (company_id, sale_date, tickets, total_base, total_tax, total, cash, card, card_fee_pct, card_fee,
                               cash_counted, cash_difference, entry_id, invoice_id)
  values (v_company, v_date, v_tickets, v_base, v_tax, v_total, v_cash, v_card, v_pct, v_fee, v_counted, v_diff, v_entry, v_inv)
  returning id into v_id;
  insert into erp.daily_sales_lines (daily_sales_id, company_id, family_id, base, tax_code)
  select v_id, v_company, t.family_id, t.base, t.tax_code from tmp_daily_lines t;

  return jsonb_build_object('id', v_id, 'entry_no', v_no, 'base', v_base, 'tax', v_tax, 'total', v_total,
    'cash', v_cash, 'cash_counted', v_counted, 'cash_difference', v_diff, 'card', v_card, 'card_fee', v_fee, 'card_net', v_card - v_fee);
end $$;

-- La caja de un mes: cada día, los totales, las familias y los tipos
create or replace function erp.daily_sales_month(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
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
                  'card_net', d.card - d.card_fee, 'cash_counted', d.cash_counted, 'cash_difference', d.cash_difference,
                  'entry_no', j.entry_no) order by d.sale_date)
                  from erp.daily_sales d join erp.journal_entries j on j.id = d.entry_id
                  where d.company_id = p_company and d.sale_date between v_from and v_to), '[]'::jsonb),
    'totals', (select jsonb_build_object('days', count(*), 'tickets', coalesce(sum(d.tickets), 0), 'base', coalesce(sum(d.total_base), 0),
                  'tax', coalesce(sum(d.total_tax), 0), 'total', coalesce(sum(d.total), 0), 'cash', coalesce(sum(d.cash), 0),
                  'card', coalesce(sum(d.card), 0), 'card_fee', coalesce(sum(d.card_fee), 0),
                  'card_net', coalesce(sum(d.card - d.card_fee), 0), 'cash_counted', coalesce(sum(d.cash_counted), 0),
                  'shortage', coalesce(-sum(d.cash_difference) filter (where d.cash_difference < 0), 0),
                  'surplus', coalesce(sum(d.cash_difference) filter (where d.cash_difference > 0), 0),
                  'avg_ticket', case when sum(d.tickets) > 0 then round(sum(d.total) / sum(d.tickets), 2) end)
               from erp.daily_sales d where d.company_id = p_company and d.sale_date between v_from and v_to),
    'by_family', coalesce((select jsonb_agg(jsonb_build_object('code', f.code, 'name', f.name, 'name_en', f.name_en, 'base', s.base)
                  order by f.sort, f.code)
                  from (select l.family_id, sum(l.base) as base from erp.daily_sales_lines l join erp.daily_sales d on d.id = l.daily_sales_id
                        where d.company_id = p_company and d.sale_date between v_from and v_to group by l.family_id) s
                  join erp.goods_families f on f.id = s.family_id), '[]'::jsonb),
    'by_tax', coalesce((select jsonb_agg(jsonb_build_object('tax_code', t.tax_code, 'rate', c.rate_pct, 'base', t.base, 'tax', t.tax)
                  order by c.rate_pct)
                  from (select x.tax_code, sum(x.tax_base) as base, sum(x.tax_amount) as tax from erp.invoice_tax_lines x
                        join erp.daily_sales d on d.invoice_id = x.invoice_id
                        where d.company_id = p_company and d.sale_date between v_from and v_to group by x.tax_code) t
                  join erp.tax_codes c on c.code = t.tax_code), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- 5) C2 · Mermas conocidas, recuento mensual y margen por familia
-- ---------------------------------------------------------------------
-- El último mes con recuento (interna): (año, mes) o null
create or replace function erp.goods_last_count(p_company uuid)
returns erp.goods_counts language sql stable security definer set search_path = erp, public as $$
  select c.* from erp.goods_counts c where c.company_id = p_company and c.status = 'posted' order by c.year desc, c.month desc limit 1;
$$;
revoke all on function erp.goods_last_count(uuid) from public, anon, authenticated;

-- Merma conocida: { company_id, family, date, amount, reason (expired · breakage · breakdown · other), note }
create or replace function erp.record_shrinkage(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := nullif(btrim(p->>'date'), '')::date;
  v_amount  numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_reason  text := coalesce(nullif(btrim(p->>'reason'), ''), 'other');
  f erp.goods_families; v_last erp.goods_counts; v_fy erp.fiscal_years; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  f := erp.goods_family(v_company, p->>'family');
  if f.id is null then raise exception 'Unknown family: %', p->>'family'; end if;
  if v_date is null then raise exception 'Choose the date of the shrinkage'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The shrinkage (at cost) must be greater than zero'; end if;
  if v_reason not in ('expired', 'breakage', 'breakdown', 'other') then raise exception 'Invalid reason: %', v_reason; end if;
  select * into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  v_last := erp.goods_last_count(v_company);
  if v_last.id is not null and (v_last.year, v_last.month) >= (extract(year from v_date)::int, extract(month from v_date)::int) then
    raise exception 'The month %/% is already counted: undo the count first', lpad(extract(month from v_date)::text, 2, '0'), extract(year from v_date);
  end if;
  insert into erp.goods_shrinkage (company_id, family_id, shrink_date, amount, reason, note)
  values (v_company, f.id, v_date, v_amount, v_reason, nullif(btrim(p->>'note'), '')) returning id into v_id;
  return jsonb_build_object('id', v_id, 'family', f.code, 'amount', v_amount);
end $$;

-- El recuento del mes: p_counts = [{ family, final_value }] (todas las familias)
--   Variación de cada familia = existencias finales − iniciales: si suben, 300x D / 610x H; si bajan, 610x D / 300x H.
create or replace function erp.post_goods_count(p_company uuid, p_year int, p_month int, p_counts jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_from date; v_to date; v_fy erp.fiscal_years; v_per erp.accounting_periods; v_last erp.goods_counts;
  f record; v_final numeric; v_init numeric; v_entry uuid; v_count uuid; v_no int; v_n int := 0; v_var numeric := 0;
  v_missing text; v_x jsonb;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register counts in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_to; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  select * into v_per from erp.accounting_periods where fiscal_year_id = v_fy.id and v_to between starting_date and ending_date;
  if v_per.status <> 'open' then
    raise exception 'The month %/% is closed: reopen it before counting', lpad(p_month::text, 2, '0'), p_year;
  end if;
  perform pg_advisory_xact_lock(hashtext('goods_count/' || p_company));
  v_last := erp.goods_last_count(p_company);
  if v_last.id is not null and (v_last.year, v_last.month) = (p_year, p_month) then
    raise exception 'The month %/% is already counted: undo that count first', lpad(p_month::text, 2, '0'), p_year;
  end if;
  if v_last.id is not null and (v_last.year, v_last.month) > (p_year, p_month) then
    raise exception 'A later month (%/%) is already counted', lpad(v_last.month::text, 2, '0'), v_last.year;
  end if;
  if not exists (select 1 from erp.goods_families where company_id = p_company) then raise exception 'Create the families first'; end if;
  if jsonb_typeof(p_counts) <> 'array' then raise exception 'Write the count of every family'; end if;
  for v_x in select * from jsonb_array_elements(p_counts) loop
    if (erp.goods_family(p_company, v_x->>'family')).id is null then raise exception 'Unknown family: %', v_x->>'family'; end if;
  end loop;
  select string_agg(gf.code, ', ' order by gf.sort, gf.code) into v_missing from erp.goods_families gf
  where gf.company_id = p_company and not exists (select 1 from jsonb_array_elements(p_counts) x
                                                where (upper(btrim(x->>'family')) = gf.code or btrim(x->>'family') = gf.id::text)
                                                  and nullif(btrim(x->>'final_value'), '') is not null);
  if v_missing is not null then raise exception 'Write the count of every family: %', v_missing; end if;

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (p_company, v_fy.id, v_to, 'Recuento de mercaderías de ' || lpad(p_month::text, 2, '0') || '/' || p_year
          || ' · variación de existencias', 'REC-' || p_year || '-' || lpad(p_month::text, 2, '0'))
  returning id into v_entry;
  insert into erp.goods_counts (company_id, year, month, count_date, entry_id) values (p_company, p_year, p_month, v_to, v_entry)
  returning id into v_count;
  for f in select g.*, (select round((x->>'final_value')::numeric, 2) from jsonb_array_elements(p_counts) x
                        where upper(btrim(x->>'family')) = g.code or btrim(x->>'family') = g.id::text limit 1) as final_value
           from erp.goods_families g where g.company_id = p_company order by g.sort, g.code loop
    v_final := f.final_value;
    if v_final < 0 then raise exception 'The count of % cannot be negative', f.code; end if;
    v_init := erp.account_balance_in_year(f.stock_account_id, v_fy.id, v_to);
    if v_final > v_init then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, f.stock_account_id, v_final - v_init, 0, 'Recuento · ' || f.name),
        (v_entry, p_company, v_n + 2, f.variation_account_id, 0, v_final - v_init, 'Recuento · ' || f.name);
      v_n := v_n + 2;
    elsif v_final < v_init then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, f.variation_account_id, v_init - v_final, 0, 'Recuento · ' || f.name),
        (v_entry, p_company, v_n + 2, f.stock_account_id, 0, v_init - v_final, 'Recuento · ' || f.name);
      v_n := v_n + 2;
    end if;
    insert into erp.goods_count_lines (count_id, company_id, family_id, initial_value, final_value)
    values (v_count, p_company, f.id, v_init, v_final);
    v_var := v_var + v_init - v_final;
  end loop;
  if v_n = 0 then   -- nada se mueve: el recuento queda sin asiento
    update erp.goods_counts set entry_id = null where id = v_count;
    delete from erp.journal_entries where id = v_entry;
  else
    v_no := erp.post_entry(v_entry);
  end if;
  return jsonb_build_object('count_id', v_count, 'entry_no', v_no, 'variation', v_var);
end $$;

-- Deshacer el último recuento: contraasiento y el mes vuelve a estar sin contar
create or replace function erp.undo_goods_count(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_last erp.goods_counts; v_no int;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register counts in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('goods_count/' || p_company));
  v_last := erp.goods_last_count(p_company);
  if v_last.id is null or (v_last.year, v_last.month) <> (p_year, p_month) then
    raise exception 'Only the last count can be undone';
  end if;
  if v_last.entry_id is not null then
    v_no := erp.adjust_reverse(v_last.entry_id, v_last.count_date, 'Recuento deshecho');
  end if;
  update erp.goods_counts set status = 'undone',
    undo_entry_id = (select reversed_by from erp.journal_entries where id = v_last.entry_id) where id = v_last.id;
  return jsonb_build_object('count_id', v_last.id, 'entry_no', v_no);
end $$;

-- El margen por familia de un mes: ventas, coste teórico, coste real, merma conocida y desconocida
create or replace function erp.goods_margin(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_from date; v_to date; v_count erp.goods_counts; v_rows jsonb; v_tot jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select * into v_count from erp.goods_counts c where c.company_id = p_company and c.year = p_year and c.month = p_month and c.status = 'posted';
  with mv as (   -- lo que se movió en el mes en cada cuenta (sin el cierre del ejercicio)
    select l.gl_account_id, sum(l.debit - l.credit) as d
    from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
    where j.company_id = p_company and j.status = 'posted' and j.entry_type in ('normal', 'opening')
      and j.posting_date between v_from and v_to
      and (v_count.entry_id is null or j.id <> v_count.entry_id)
    group by l.gl_account_id),
  st as (        -- saldo de las 300x hasta el final del mes (sin el recuento del mes): las existencias iniciales
    select l.gl_account_id, sum(l.debit - l.credit) as b
    from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
    join erp.fiscal_years fy on fy.id = j.fiscal_year_id and v_to between fy.starting_date and fy.ending_date
    where j.company_id = p_company and j.status = 'posted' and j.entry_type in ('normal', 'opening') and j.posting_date <= v_to
      and (v_count.entry_id is null or j.id <> v_count.entry_id)
    group by l.gl_account_id),
  f as (
    select g.*, coalesce(-(select d from mv where mv.gl_account_id = g.sales_account_id), 0) as sales,
           coalesce((select d from mv where mv.gl_account_id = g.purchase_account_id), 0) as purchases,
           coalesce(-(select d from mv where mv.gl_account_id = g.rebate_account_id), 0) as rebates,
           coalesce((select cl.initial_value from erp.goods_count_lines cl where cl.count_id = v_count.id and cl.family_id = g.id),
                    (select b from st where st.gl_account_id = g.stock_account_id), 0) as initial,
           (select cl.final_value from erp.goods_count_lines cl where cl.count_id = v_count.id and cl.family_id = g.id) as final,
           coalesce((select sum(s.amount) from erp.goods_shrinkage s where s.family_id = g.id and s.shrink_date between v_from and v_to), 0) as known
    from erp.goods_families g where g.company_id = p_company),
  c as (
    select f.*, erp.goods_theoretical_cost(f.sales, f.target_margin) as theoretical,
           case when f.final is not null then f.initial + f.purchases - f.rebates - f.final end as real_cost,
           case when f.final is not null then erp.goods_unknown_shrink(f.initial, f.purchases, erp.goods_theoretical_cost(f.sales, f.target_margin), f.known, f.final) end as unknown
    from f)
  select jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en, 'target_margin', c.target_margin,
           'sales', c.sales, 'theoretical_cost', c.theoretical, 'target_gross', c.sales - c.theoretical,
           'initial', c.initial, 'purchases', c.purchases, 'rebates', c.rebates, 'final', c.final, 'real_cost', c.real_cost,
           'margin', c.sales - c.real_cost,
           'margin_pct', case when c.sales > 0 and c.real_cost is not null then round((c.sales - c.real_cost) / c.sales * 100, 2) end,
           'known_shrink', c.known, 'unknown_shrink', c.unknown,
           'shrink_pct', case when c.sales > 0 and c.unknown is not null then round((c.known + c.unknown) / c.sales * 100, 2) end,
           'payment_days', c.payment_days) order by c.sort, c.code),
         jsonb_build_object('sales', coalesce(sum(c.sales), 0), 'theoretical_cost', coalesce(sum(c.theoretical), 0),
           'target_gross', coalesce(sum(c.sales - c.theoretical), 0),
           'initial', coalesce(sum(c.initial), 0), 'purchases', coalesce(sum(c.purchases), 0), 'rebates', coalesce(sum(c.rebates), 0),
           'final', case when v_count.id is not null then sum(c.final) end, 'real_cost', case when v_count.id is not null then sum(c.real_cost) end,
           'margin', case when v_count.id is not null then sum(c.sales - c.real_cost) end,
           'margin_pct', case when v_count.id is not null and sum(c.sales) > 0 then round(sum(c.sales - c.real_cost) / sum(c.sales) * 100, 2) end,
           'target_margin_pct', case when sum(c.sales) > 0 then round(sum(c.sales - c.theoretical) / sum(c.sales) * 100, 2) end,
           'known_shrink', coalesce(sum(c.known), 0), 'unknown_shrink', case when v_count.id is not null then sum(c.unknown) end,
           'shrink_pct', case when v_count.id is not null and sum(c.sales) > 0 then round(sum(c.known + c.unknown) / sum(c.sales) * 100, 2) end)
    into v_rows, v_tot
  from c;
  return jsonb_build_object('year', p_year, 'month', p_month, 'counted', v_count.id is not null, 'count_date', v_count.count_date,
    'families', coalesce(v_rows, '[]'::jsonb), 'totals', v_tot,
    'shrinkage', coalesce((select jsonb_agg(jsonb_build_object('date', s.shrink_date, 'family', g.code, 'name', g.name, 'name_en', g.name_en,
                 'amount', s.amount, 'reason', s.reason, 'note', s.note) order by s.shrink_date, g.sort)
                 from erp.goods_shrinkage s join erp.goods_families g on g.id = s.family_id
                 where s.company_id = p_company and s.shrink_date between v_from and v_to), '[]'::jsonb),
    'counted_months', coalesce((select jsonb_agg(jsonb_build_object('year', k.year, 'month', k.month) order by k.year, k.month)
                 from erp.goods_counts k where k.company_id = p_company and k.status = 'posted'), '[]'::jsonb),
    'last_count', (select jsonb_build_object('year', k.year, 'month', k.month) from erp.goods_last_count(p_company) k where k.id is not null),
    'month_open', coalesce((select p.status = 'open' from erp.accounting_periods p join erp.fiscal_years fy on fy.id = p.fiscal_year_id
                 where fy.company_id = p_company and fy.status = 'open' and v_to between p.starting_date and p.ending_date), false));
end $$;

-- ---------------------------------------------------------------------
-- 6) C3 · Ficha del sector
-- ---------------------------------------------------------------------
-- Datos del negocio: { company_id, year, month (o null: los doce meses), surface_m2, staff, template }
create or replace function erp.save_business_facts(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := nullif(btrim(p->>'year'), '')::int;
  v_month int := nullif(btrim(p->>'month'), '')::int;
  v_surface numeric := nullif(btrim(p->>'surface_m2'), '')::numeric;
  v_staff numeric := nullif(btrim(p->>'staff'), '')::numeric;
  v_n int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null then raise exception 'Choose the year'; end if;
  if v_month is not null and v_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  if v_surface is not null and v_surface <= 0 then raise exception 'The sales area must be greater than zero'; end if;
  if v_staff is not null and v_staff < 0 then raise exception 'The staff cannot be negative'; end if;
  insert into erp.business_facts (company_id, year, month, surface_m2, staff, template)
  select v_company, v_year, m, v_surface, v_staff, coalesce(nullif(btrim(p->>'template'), ''), 'retail')
  from generate_series(coalesce(v_month, 1), coalesce(v_month, 12)) m
  on conflict (company_id, year, month) do update set surface_m2 = excluded.surface_m2, staff = excluded.staff, template = excluded.template;
  get diagnostics v_n = row_count;
  return jsonb_build_object('months', v_n);
end $$;

-- Los indicadores del sector de un mes, con sus piezas (la explicación de cada uno vive en es.js y en.js)
create or replace function erp.sector_kpis(p_company uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_from date; v_to date; v_days int; m jsonb; t jsonb; v_facts erp.business_facts; v_fy erp.fiscal_years;
  v_sales numeric; v_real numeric; v_avg_stock numeric; v_stock_days numeric; v_pmp numeric; v_pmc numeric;
  v_cust0 numeric; v_cust1 numeric; v_tickets int; v_total numeric; v_result numeric; v_ac numeric; v_pc numeric;
  v_purch numeric; v_purch_days numeric; v_open_days int; b jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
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
end $$;

revoke all on function erp.save_goods_family(jsonb), erp.post_daily_sales(jsonb), erp.daily_sales_month(uuid, int, int),
  erp.record_shrinkage(jsonb), erp.post_goods_count(uuid, int, int, jsonb), erp.undo_goods_count(uuid, int, int),
  erp.goods_margin(uuid, int, int), erp.save_business_facts(jsonb), erp.sector_kpis(uuid, int, int) from public, anon;
grant execute on function erp.save_goods_family(jsonb), erp.post_daily_sales(jsonb), erp.daily_sales_month(uuid, int, int),
  erp.record_shrinkage(jsonb), erp.post_goods_count(uuid, int, int, jsonb), erp.undo_goods_count(uuid, int, int),
  erp.goods_margin(uuid, int, int), erp.save_business_facts(jsonb), erp.sector_kpis(uuid, int, int) to authenticated;

-- ---------------------------------------------------------------------
-- 7) Las mermas, los recuentos y la caja: el motor los marca como suyos (no son asientos a mano)
-- ---------------------------------------------------------------------
-- 0131 · entry_is_manual: el recuento mensual (y su contraasiento) es del motor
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
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- ---------------------------------------------------------------------
-- 8) El caso «Autoservicio Tajinaste Rojo, S. L. (ficticio)»: un supermercado de Tenerife, 600 m², año 2026
-- ---------------------------------------------------------------------
--   Enero exacto (§3.2 del diseño): ventas 300.000 (IGIC 8.340), cobro diario 10.278 (35 % efectivo, 65 % tarjeta con el
--   0,4 % de comisión: 26,72 al día, 801,60 al mes), descuadre de 10,00 el 20-01, compras 225.730 (IGIC 6.371,40),
--   recuento con variación −2.000, mermas conocidas 3.250 y desconocidas 1.150, resultado 7.458,40 (2,49 %).
--   Febrero a diciembre: enero × el índice de temporada; las existencias se quedan en las del 31-01, así que las compras
--   son el coste teórico + las mermas. Rappel de bebidas el 31-03 (1.246,35 + IGIC 87,24, a la 609). Agosto: se estropea
--   la cámara frigorífica y hay 6.000 de merma conocida más en frescos (el margen de frescos baja al 20,75 %).
--   La nómina va como asiento resumen y la amortización como asiento del mes: el caso va en modo guiado.
--   En «hasta el cierre», el recuento de diciembre lo haces tú.
insert into erp.cases (key, sort, title, title_en, description, description_en, tax_territory, legal_form, year, company_name) values
('tajinaste_rojo', 40, 'Autoservicio Tajinaste Rojo, S. L. (ficticio) · un supermercado por dentro',
 'Autoservicio Tajinaste Rojo, S. L. (fictitious) · a supermarket from the inside',
 'Supermercado de Tenerife (IGIC), 600 m², año 2026. Gana poco por venta y mucho por volumen: cobra al momento y paga a 30 y 60 días, así que sus proveedores le financian. Cada día cierra la caja con un asiento resumen (efectivo, tarjeta con su comisión y algún descuadre); cada mes cuenta lo que queda por familias y descubre la merma que no se ve. Enero sale exacto; de febrero a diciembre, con la temporada. En agosto se estropea la cámara: vende más y gana menos. En «hasta el cierre», el recuento de diciembre lo haces tú.',
 'A supermarket in Tenerife (IGIC), 600 m², year 2026. It earns little per sale and a lot by volume: it collects at once and pays at 30 and 60 days, so its suppliers finance it. Every day it closes the till with a summary entry (cash, card with its fee and the odd difference); every month it counts what is left by family and finds the shrinkage nobody sees. January is exact; February to December follow the season. In August the cold room breaks down: it sells more and earns less. In «until closing», you do the December count.',
 'canary_islands', 'sl', 2026, 'Autoservicio Tajinaste Rojo, S. L. (ficticio)')
on conflict (key) do update set sort = excluded.sort, title = excluded.title, title_en = excluded.title_en, description = excluded.description,
  description_en = excluded.description_en, tax_territory = excluded.tax_territory, legal_form = excluded.legal_form, year = excluded.year,
  company_name = excluded.company_name;

delete from erp.case_steps where case_key = 'tajinaste_rojo';
insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('tajinaste_rojo', 1, 'year', '1 de enero', '1 January', 'Balance de apertura', 'Opening balance sheet',
 '215, 30x y 572 a 281, 400, 100 y 113 · 469.500', 'El año empieza con la tienda montada: instalaciones de 360.000 (72.000 ya amortizados), 121.500 de mercaderías en cinco familias, 60.000 en el banco y 300.000 que se deben a los proveedores.',
 'The year starts with the shop up and running: fittings of 360,000 (72,000 already depreciated), 121,500 of goods in five families, 60,000 in the bank and 300,000 owed to suppliers.', 'entries', null),
('tajinaste_rojo', 2, 'year', 'Antes de abrir', 'Before opening', 'Las cinco familias y su margen objetivo', 'The five families and their target margin',
 'Sin asiento', 'Frescos 28 %, panadería 45 %, alimentación 22 %, bebidas 25 % y droguería 30 %. Cada familia tiene sus cuentas (300, 600, 610 y 700), su IGIC (0, 3 o 7 %) y su plazo de pago: 30 días los perecederos y 60 el resto.',
 'Fresh 28 %, bakery 45 %, grocery 22 %, drinks 25 % and household 30 %. Each family has its accounts (300, 600, 610 and 700), its IGIC (0, 3 or 7 %) and its payment term: 30 days for perishables and 60 for the rest.', 'retail_count', null),
('tajinaste_rojo', 3, 'year', 'Días 1 y 16', 'Days 1 and 16', 'Compras de mercaderías', 'Purchases of goods',
 '600x y 472 a 400', 'Cada familia recibe dos facturas al mes. En enero: 225.730 + 6.371,40 de IGIC. Inventario periódico: la compra va a la 600 y el almacén no se toca hasta el recuento.',
 'Each family gets two invoices a month. In January: 225,730 + 6,371.40 of IGIC. Periodic inventory: the purchase goes to 600 and the stock is not touched until the count.', 'invoices', null),
('tajinaste_rojo', 4, 'year', 'Cada día abierto', 'Every open day', 'La caja del día', 'The daily till',
 '570, 572 y 626 a 70x y 477 · 10.278', 'Un asiento resumen por día con las ventas de cada familia y su IGIC. El 35 % se cobra en efectivo (3.597,30) y el 65 % con tarjeta (6.680,70): el banco abona 6.653,98 y se queda 26,72 de comisión (626).',
 'One summary entry per day with the sales of each family and its IGIC. 35 % is collected in cash (3,597.30) and 65 % by card (6,680.70): the bank pays 6,653.98 and keeps 26.72 of fee (626).', 'retail_cash', null),
('tajinaste_rojo', 5, 'year', '20 de enero', '20 January', 'Un descuadre de caja', 'A cash difference',
 '678 · 10,00', 'Al cerrar la caja se cuentan 3.587,30 en vez de 3.597,30. Faltan 10 €: van a la 678. Si sobrara dinero, iría a la 778.',
 'When the till is closed, 3,587.30 is counted instead of 3,597.30. €10 is missing: it goes to 678. If there were extra money, it would go to 778.', 'retail_cash', null),
('tajinaste_rojo', 6, 'year', 'Al día siguiente', 'The next day', 'Ingreso del efectivo en el banco', 'Cash paid into the bank',
 '572 a 570', 'El efectivo contado se ingresa en el banco al día siguiente. Así la caja solo guarda el dinero de un día.',
 'The cash counted is paid into the bank the next day. That way the till only holds one day of money.', 'entries', null),
('tajinaste_rojo', 7, 'year', 'A 30 y 60 días', 'At 30 and 60 days', 'Pago a los proveedores', 'Paying suppliers',
 '400 a 572', 'Los perecederos se pagan a 30 días y el resto a 60 (Ley 3/2004). La tienda cobra hoy y paga dentro de un mes o dos: los proveedores le financian el negocio.',
 'Perishables are paid at 30 days and the rest at 60 (Law 3/2004). The shop collects today and pays in one or two months: suppliers finance the business.', 'payments', null),
('tajinaste_rojo', 8, 'year', 'Cada mes', 'Every month', 'Alquiler, luz y servicios', 'Rent, electricity and services',
 '621, 628, 629, 622 y 627 a 410', 'Alquiler del local: 7.500 + IGIC 7 %, con una retención del 19 % (1.425). Luz: 4.500. Limpieza y seguridad 13.000, mantenimiento 4.000 y publicidad 3.000, con IGIC 7 %.',
 'Shop rent: 7,500 + IGIC 7 %, with 19 % withholding (1,425). Electricity: 4,500. Cleaning and security 13,000, maintenance 4,000 and advertising 3,000, with IGIC 7 %.', 'invoices', null),
('tajinaste_rojo', 9, 'year', 'Fin de mes', 'Month end', 'La nómina, en un asiento resumen', 'Payroll as a summary entry',
 '640 y 642 a 4751, 476 y 465 · 33.000', '25.000 brutos y 8.000 de Seguridad Social de la empresa. Se retienen 3.000 de IRPF y 1.625 de Seguridad Social del trabajador. La nómina al detalle ya se ve en el caso de las salsas.',
 '25,000 gross and 8,000 of employer social security. 3,000 of income tax and 1,625 of employee social security are withheld. The detailed payroll is in the sauces case.', 'entries', null),
('tajinaste_rojo', 10, 'year', 'Fin de mes', 'Month end', 'Amortización de las instalaciones', 'Depreciation of the fittings',
 '681 a 281 · 3.000', '360.000 en 10 años: 3.000 al mes.', '360,000 over 10 years: 3,000 a month.', 'entries', null),
('tajinaste_rojo', 11, 'year', 'Durante el mes', 'During the month', 'Las mermas que se ven', 'The shrinkage you can see',
 'Sin asiento', 'Caducados, roturas y averías se apuntan a coste, por familia. No llevan asiento: quedan dentro de la variación de existencias (610). En enero, 3.250.',
 'Expired goods, breakage and breakdowns are noted at cost, by family. They have no entry: they stay inside the stock variation (610). In January, 3,250.', 'retail_count', null),
('tajinaste_rojo', 12, 'year', 'Fin de mes', 'Month end', 'Recuento por familias', 'Count by family',
 '30x a 610x (o al revés) · enero −2.000', 'Se cuenta lo que queda en cada familia. La diferencia con lo que había va a la 610. Lo que falta y no se explica es la merma desconocida: existencias iniciales + compras − coste teórico − merma conocida − existencias finales. En enero, 1.150.',
 'What is left in each family is counted. The difference with what there was goes to 610. What is missing and unexplained is the unknown shrinkage: opening stock + purchases − theoretical cost − known shrinkage − closing stock. In January, 1,150.', 'retail_count', null),
('tajinaste_rojo', 13, 'year', '31 de marzo', '31 March', 'Rappel del proveedor de bebidas', 'Drinks supplier rebate',
 '400 a 609 y 472 · 1.246,35 + IGIC', 'El 1 % de las compras de bebidas del trimestre (124.635). Es un abono que rectifica la compra: va a la 609 con su IGIC (87,24). Baja el coste, pero no es merma.',
 '1 % of the drinks purchases of the quarter (124,635). It is a credit that corrects the purchase: it goes to 609 with its IGIC (87.24). It lowers the cost, but it is not shrinkage.', 'invoices', null),
('tajinaste_rojo', 14, 'year', '8 de agosto', '8 August', 'Se estropea la cámara frigorífica', 'The cold room breaks down',
 'Sin asiento · merma de 6.000', 'Se tiran 6.000 de frescos. Agosto vende más que enero y aun así gana mucho menos: el margen de frescos baja del 25,71 % al 20,75 %. ¿Por qué, si vendimos más?',
 '6,000 of fresh food is thrown away. August sells more than January and still earns much less: the fresh margin drops from 25.71 % to 20.75 %. Why, if we sold more?', 'retail_margin', null),
('tajinaste_rojo', 15, 'year', 'Cada trimestre', 'Every quarter', 'Liquidación del IGIC', 'IGIC settlement',
 '477 a 472 y 4750 (o 4700)', 'Los tiques tienen IGIC repercutido y las compras, soportado. Como el resumen de cada día va al libro registro, la liquidación cuadra con la contabilidad.',
 'The tickets carry output IGIC and the purchases input IGIC. As each daily summary goes to the invoice register, the settlement matches the books.', 'settlement', null),
('tajinaste_rojo', 16, 'closing', '31 de diciembre', '31 December', 'El recuento de diciembre', 'The December count',
 '30x a 610x (o al revés)', 'El último recuento del año. En «hasta el cierre» lo haces tú, desde «Recuento y mermas»: las existencias son las mismas que a 31 de enero.',
 'The last count of the year. In «until closing» you do it, from «Count and shrinkage»: the stock is the same as on 31 January.', 'retail_count', null);

-- Marca los asientos de un paso del caso: los contabilizados después del último marcado (interna, rápida: un año de
-- caja diaria tiene más de mil asientos y erp.case_mark los recorre todos cada vez)
create or replace function erp.retail_case_mark(e uuid, p_n int, p_after int)
returns int language plpgsql security definer set search_path = erp, public as $$
declare v_fy uuid; v_max int;
begin
  select id into v_fy from erp.fiscal_years where company_id = e and year = 2026;
  insert into erp.case_entries (company_id, n, entry_id)
  select e, p_n, j.id from erp.journal_entries j where j.fiscal_year_id = v_fy and j.entry_no > p_after
  on conflict do nothing;
  select coalesce(max(entry_no), p_after) into v_max from erp.journal_entries where fiscal_year_id = v_fy;
  return v_max;
end $$;
revoke all on function erp.retail_case_mark(uuid, int, int) from public, anon, authenticated;

-- El cargador (lo llama erp.load_case, que ya ha comprobado quién lo carga y que la empresa está vacía)
-- Los datos fijos del caso (interna)
create or replace function erp.retail_case_data()
returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'code',   jsonb_build_array('FRE', 'PAN', 'ALI', 'BEB', 'DRO'),
    'name',   jsonb_build_array('Frescos', 'Panadería', 'Alimentación', 'Bebidas', 'Droguería'),
    'name_en', jsonb_build_array('Fresh food', 'Bakery', 'Grocery', 'Drinks', 'Household'),
    'margin', jsonb_build_array(28, 45, 22, 25, 30),
    'tax',    jsonb_build_array('IGIC0', 'IGIC0', 'IGIC3', 'IGIC7', 'IGIC7'),   -- parámetros (pendientes de validar)
    'pdays',  jsonb_build_array(30, 30, 60, 60, 60),
    'sales',  jsonb_build_array(105000, 21000, 96000, 54000, 24000),   -- enero
    'known',  jsonb_build_array(1900, 900, 300, 100, 50),
    'unknown', jsonb_build_array(500, 0, 400, 100, 150),
    'open',   jsonb_build_array(18000, 1500, 52000, 30000, 20000),     -- existencias a 01-01
    'stock',  jsonb_build_array(18500, 1500, 53000, 30500, 20000),     -- existencias a 31-01 (y siguientes)
    'reason', jsonb_build_array('expired', 'expired', 'breakage', 'breakage', 'breakage'),
    'index',  jsonb_build_array(1.00, 1.00, 1.05, 1.05, 1.00, 1.00, 1.10, 1.15, 1.00, 1.00, 1.05, 1.20),
    'vendor_vat', jsonb_build_array('B38211009', 'B38211017', 'B38211025', 'B38211033', 'B38211041'),
    'vendor', jsonb_build_array('Hortofrutícola Ficticia del Valle SL', 'Panificadora Ficticia La Cumbre SL',
                                'Distribuciones Ficticias Atlántico SL', 'Bebidas Ficticias del Norte SL', 'Droguería Ficticia Insular SL'),
    'power_tax', 'IGIC3');   -- la luz: parámetro del caso (pendiente de validar)
$$;
revoke all on function erp.retail_case_data() from public, anon, authenticated;

-- La carga del caso va por meses: cada llamada de la web es su propia transacción y en Supabase tiene un límite de tiempo
-- (unos 8 s). La empresa se crea con la apertura y enero; erp.case_continue carga los meses que faltan.
create table if not exists erp.case_loads (
  company_id  uuid primary key references erp.companies (id) on delete cascade,
  case_key    text not null references erp.cases (key) on delete cascade,
  mode        text not null check (mode in ('full', 'until_closing')),
  next_month  int not null check (next_month between 1 and 13),
  last_month  int not null default 12 check (last_month between 1 and 12),
  updated_at  timestamptz not null default now()
);
comment on table erp.case_loads is 'Cases loaded month by month (to stay under the time limit of each web call): the next month to load';
create index if not exists case_loads_case_key_idx on erp.case_loads (case_key);
alter table erp.case_loads enable row level security;
drop policy if exists read on erp.case_loads;
create policy read on erp.case_loads for select to authenticated using (erp.can_read(company_id));
revoke all on erp.case_loads from anon, public;
revoke insert, update, delete, truncate on erp.case_loads from authenticated;
grant select on erp.case_loads to authenticated;

-- Un mes del caso, día a día (en orden: lo que vence, el ingreso del efectivo, las compras, la caja y el cierre del mes)
create or replace function erp.retail_case_month(e uuid, m int, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  k jsonb := erp.retail_case_data();
  v_code text[]; v_name text[]; v_tax text[]; v_reason text[]; v_vat text[];
  v_margin numeric[]; v_sales numeric[]; v_known numeric[]; v_unk numeric[]; v_open numeric[]; v_stock numeric[]; v_pdays int[];
  v_idx numeric; v_vendor uuid[] := array[]::uuid[];
  i int; d date; v_from date; v_to date; v_n int; v_day int := 0;
  v_ms numeric[] := array[]::numeric[]; v_daily numeric[] := array[]::numeric[]; v_purch numeric[] := array[]::numeric[];
  v_base numeric[]; v_th numeric; v_k numeric; v_u numeric; v_total numeric; v_cash numeric; v_lines jsonb; v_counts jsonb;
  landlord uuid; power uuid; services uuid; v_sup_acc text; f uuid; v_rappel uuid; v_due numeric; v_mk int; r record;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  select array_agg(x order by o) into v_code from jsonb_array_elements_text(k->'code') with ordinality t(x, o);
  select array_agg(x order by o) into v_name from jsonb_array_elements_text(k->'name') with ordinality t(x, o);
  select array_agg(x order by o) into v_tax from jsonb_array_elements_text(k->'tax') with ordinality t(x, o);
  select array_agg(x order by o) into v_reason from jsonb_array_elements_text(k->'reason') with ordinality t(x, o);
  select array_agg(x order by o) into v_vat from jsonb_array_elements_text(k->'vendor_vat') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_margin from jsonb_array_elements_text(k->'margin') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_sales from jsonb_array_elements_text(k->'sales') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_known from jsonb_array_elements_text(k->'known') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_unk from jsonb_array_elements_text(k->'unknown') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_open from jsonb_array_elements_text(k->'open') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_stock from jsonb_array_elements_text(k->'stock') with ordinality t(x, o);
  select array_agg(x::int order by o) into v_pdays from jsonb_array_elements_text(k->'pdays') with ordinality t(x, o);
  v_idx := (k->'index'->>(m - 1))::numeric;
  for i in 1..5 loop
    v_vendor := v_vendor || (select id from erp.business_partners where company_id = e and vat_registration_no = v_vat[i]);
  end loop;
  select id into landlord from erp.business_partners where company_id = e and vat_registration_no = 'B38211058';
  select id into power    from erp.business_partners where company_id = e and vat_registration_no = 'B38211066';
  select id into services from erp.business_partners where company_id = e and vat_registration_no = 'B38211074';
  select g.account_no into v_sup_acc from erp.business_partners bp join erp.gl_accounts g on g.id = bp.gl_account_id
  where bp.company_id = e and bp.vat_registration_no = 'B38211082';
  select coalesce(max(j.entry_no), 0) into v_mk from erp.journal_entries j join erp.fiscal_years fy on fy.id = j.fiscal_year_id
  where fy.company_id = e and fy.year = 2026;

  v_from := make_date(2026, m, 1); v_to := (v_from + interval '1 month')::date - 1;
  select count(*) into v_n from generate_series(v_from, v_to, interval '1 day') g where to_char(g, 'MM-DD') not in ('01-01', '12-25');
  for i in 1..5 loop
    v_ms := v_ms || round(v_sales[i] * v_idx, 2);
    v_daily := v_daily || round(round(v_sales[i] * v_idx, 2) / v_n, 2);
    v_th := erp.goods_theoretical_cost(round(v_sales[i] * v_idx, 2), v_margin[i]);
    v_k := round(v_known[i] * v_idx, 2) + case when m = 8 and i = 1 then 6000 else 0 end;
    v_u := round(v_unk[i] * v_idx, 2);
    -- compras = coste teórico + mermas + lo que suben las existencias (solo en enero: luego se quedan iguales)
    v_purch := v_purch || (v_th + v_k + v_u + case when m = 1 then v_stock[i] - v_open[i] else 0 end);
  end loop;

  for d in select g::date from generate_series(v_from, v_to, interval '1 day') g loop
    -- lo que vence hoy: las facturas de compra de mercaderías (lo pendiente, después del rappel) y la apertura
    for r in select i2.id, i2.partner_id, i2.total_amount - i2.withholding_amount
                    + coalesce((select sum(cm.total_amount - cm.withholding_amount) from erp.invoices cm where cm.corrected_invoice_id = i2.id), 0) as amount
             from erp.invoices i2 where i2.company_id = e and i2.invoice_type = 'purchase' and i2.document_kind = 'invoice'
               and i2.due_date = d and i2.partner_id = any (v_vendor)
               and not exists (select 1 from erp.payment_applications a where a.invoice_id = i2.id)
             order by i2.invoice_no loop
      perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', r.partner_id,
        'payment_date', d, 'cash_account_no', '57200001',
        'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount', r.amount))));
    end loop;
    if d in ('2026-01-31', '2026-02-28') then
      v_due := case when d = '2026-01-31' then 195000 else 105000 end;
      perform erp.case_entry(e, d, 'Pago a proveedores (saldo de apertura)', jsonb_build_array(jsonb_build_array(v_sup_acc, v_due, 0),
        jsonb_build_array('57200001', 0, v_due)));
    end if;
    v_mk := erp.retail_case_mark(e, 7, v_mk);
    -- el efectivo contado ayer (o el 24-12, porque el 25 cierra), al banco
    select ds.cash_counted, ds.sale_date into r from erp.daily_sales ds
    where ds.company_id = e and ds.sale_date = d - case when to_char(d, 'MM-DD') = '12-26' then 2 else 1 end;
    if found and r.cash_counted > 0 and to_char(d, 'MM-DD') <> '12-25' then
      perform erp.case_entry(e, d, 'Ingreso del efectivo de la caja del ' || to_char(r.sale_date, 'DD/MM/YYYY'),
        jsonb_build_array(jsonb_build_array('57200001', r.cash_counted, 0), jsonb_build_array('57000001', 0, r.cash_counted)));
      v_mk := erp.retail_case_mark(e, 6, v_mk);
    end if;
    -- las compras de los días 1 y 16 (dos facturas iguales por familia; la segunda se lleva el céntimo)
    if extract(day from d) in (1, 16) then
      for i in 1..5 loop
        perform erp.case_invoice(e, 'purchase', v_vendor[i], d, v_code[i] || '-' || to_char(d, 'MMDD'), 'Compra de ' || lower(v_name[i]),
          jsonb_build_array(jsonb_build_object('account_no', '6000000' || i,
            'amount', case when extract(day from d) = 1 then round(v_purch[i] / 2, 2) else v_purch[i] - round(v_purch[i] / 2, 2) end,
            'tax_code', v_tax[i])));
      end loop;
      v_mk := erp.retail_case_mark(e, 3, v_mk);
    end if;
    -- el alquiler, el día 1, pagado en el acto
    if extract(day from d) = 1 then
      f := erp.case_invoice(e, 'purchase', landlord, d, 'ALQ-' || to_char(d, 'MM'), 'Alquiler del local',
             '[{"account_no": "62100001", "amount": 7500, "tax_code": "IGIC7"}]', 'IRPF19');
      perform erp.case_payment(e, 'payment', landlord, d, f);
      v_mk := erp.retail_case_mark(e, 8, v_mk);
    end if;
    -- la merma conocida del mes (el día 15) y la avería de agosto
    if extract(day from d) = 15 then
      for i in 1..5 loop
        perform erp.record_shrinkage(jsonb_build_object('company_id', e, 'family', v_code[i], 'date', d,
          'amount', round(v_known[i] * v_idx, 2), 'reason', v_reason[i]));
      end loop;
    end if;
    if d = '2026-08-08' then
      perform erp.record_shrinkage(jsonb_build_object('company_id', e, 'family', 'FRE', 'date', d, 'amount', 6000,
        'reason', 'breakdown', 'note', 'Avería de la cámara frigorífica'));
    end if;
    -- la caja del día (cierra el 1 de enero y el 25 de diciembre); el último día abierto se lleva el redondeo
    if to_char(d, 'MM-DD') not in ('01-01', '12-25') then
      v_day := v_day + 1;
      v_base := array[]::numeric[];
      for i in 1..5 loop
        v_base := v_base || case when v_day = v_n then v_ms[i] - v_daily[i] * (v_n - 1) else v_daily[i] end;
      end loop;
      v_lines := '[]'::jsonb;
      for i in 1..5 loop v_lines := v_lines || jsonb_build_object('family', v_code[i], 'base', v_base[i]); end loop;
      v_total := v_base[1] + v_base[2] + v_base[3] + round(v_base[3] * 0.03, 2) + v_base[4] + v_base[5] + round((v_base[4] + v_base[5]) * 0.07, 2);
      v_cash := round(v_total * 0.35, 2);
      perform erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', d, 'tickets', round(400 * v_idx)::int,
        'lines', v_lines, 'cash', v_cash, 'card', v_total - v_cash, 'card_fee_pct', 0.4,
        'cash_counted', v_cash - case when d = '2026-01-20' then 10 else 0 end,
        'cash_account_no', '57000001', 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, case when d = '2026-01-20' then 5 else 4 end, v_mk);
    end if;
    -- el 20 del mes siguiente al trimestre: modelos 420 y 111
    if extract(day from d) = 20 and m in (4, 7, 10) then
      v_due := erp.case_balance(e, '4750', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 420 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      -- cada subcuenta de retenciones (la de la nómina y la del alquiler), por su saldo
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

  -- El último día del mes: luz, servicios, nómina, amortización, (rappel), recuento e IGIC
  f := erp.case_invoice(e, 'purchase', power, v_to, 'LUZ-' || to_char(v_to, 'MM'), 'Luz de la tienda',
         jsonb_build_array(jsonb_build_object('account_no', '62800001', 'amount', 4500, 'tax_code', k->>'power_tax')));
  perform erp.case_payment(e, 'payment', power, v_to, f);
  f := erp.case_invoice(e, 'purchase', services, v_to, 'SER-' || to_char(v_to, 'MM'), 'Limpieza, seguridad, mantenimiento y publicidad',
         '[{"account_no": "62900001", "amount": 13000, "tax_code": "IGIC7"}, {"account_no": "62200001", "amount": 4000, "tax_code": "IGIC7"},
           {"account_no": "62700001", "amount": 3000, "tax_code": "IGIC7"}]');
  perform erp.case_payment(e, 'payment', services, v_to, f);
  v_mk := erp.retail_case_mark(e, 8, v_mk);
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' (asiento resumen)',
    '[["64000001", 25000, 0], ["64200001", 8000, 0], ["4751", 0, 3000], ["47600001", 0, 9625], ["46500001", 0, 20375]]');
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'), '[["46500001", 20375, 0], ["57200001", 0, 20375]]');
  if m > 1 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'), '[["47600001", 9625, 0], ["57200001", 0, 9625]]');
  end if;
  v_mk := erp.retail_case_mark(e, 9, v_mk);
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'), '[["68100001", 3000, 0], ["28150001", 0, 3000]]');
  v_mk := erp.retail_case_mark(e, 10, v_mk);
  if m = 3 then   -- 13. El rappel de bebidas: 1 % de las compras del trimestre, a la 609, con su IGIC
    select i2.id into v_rappel from erp.invoices i2 where i2.company_id = e and i2.partner_id = v_vendor[4] and i2.invoice_type = 'purchase'
      and i2.document_kind = 'invoice' and i2.invoice_date = '2026-03-16';
    perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'credit_memo',
      'partner_id', v_vendor[4], 'invoice_date', v_to, 'external_document_no', 'RAP-1T', 'corrected_invoice_id', v_rappel,
      'description', 'Rappel del primer trimestre: 1 % de las compras de bebidas',
      'lines', jsonb_build_array(jsonb_build_object('account_no', '60900001',
        'amount', round((select sum(l.debit - l.credit) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                         join erp.gl_accounts g on g.id = l.gl_account_id
                         where j.company_id = e and j.status = 'posted' and g.account_no = '60000004'
                           and j.posting_date between '2026-01-01' and '2026-03-31') * 0.01, 2), 'tax_code', 'IGIC7'))));
    v_mk := erp.retail_case_mark(e, 13, v_mk);
  end if;
  if m < 12 or p_mode = 'full' then
    v_counts := '[]'::jsonb;
    for i in 1..5 loop v_counts := v_counts || jsonb_build_object('family', v_code[i], 'final_value', v_stock[i]); end loop;
    perform erp.post_goods_count(e, 2026, m, v_counts);
    v_mk := erp.retail_case_mark(e, case when m = 12 then 16 else 12 end, v_mk);
  end if;
  if m in (3, 6, 9, 12) then
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $$;
revoke all on function erp.retail_case_month(uuid, int, text) from public, anon, authenticated;

-- El cargador (lo llama erp.load_case, que ya ha comprobado quién lo carga y que la empresa está vacía): la preparación,
-- la apertura y enero. Febrero a diciembre, con erp.case_continue.
create or replace function erp.retail_case_tajinaste(e uuid, p_mode text)
returns void language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  k jsonb := erp.retail_case_data(); c text; i int; v uuid; opening uuid; v_sup_acc text; v_entry uuid;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  -- La nómina va como asiento resumen y la apertura de proveedores se paga con asientos: modo guiado
  update erp.companies set control_mode = 'guided' where id = e;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57000001:Caja', '57200001:Banco', '21500001:Instalaciones y mobiliario de la tienda',
    '28150001:Amortización acumulada de instalaciones y mobiliario', '10000001:Capital social', '11300001:Reservas voluntarias',
    '62100001:Alquiler del local', '62800001:Luz', '62900001:Limpieza y seguridad', '62200001:Mantenimiento',
    '62700001:Publicidad', '64000001:Sueldos y salarios', '64200001:Seguridad Social a cargo de la empresa',
    '46500001:Remuneraciones pendientes de pago', '47600001:Organismos de la Seguridad Social, acreedores',
    '68100001:Amortización del inmovilizado material'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;

  -- 2. Las familias, con sus cuentas, su margen objetivo, su IGIC y su plazo de pago (y un proveedor para cada una)
  for i in 1..5 loop
    perform erp.save_goods_family(jsonb_build_object('company_id', e, 'code', k->'code'->>(i - 1), 'name', k->'name'->>(i - 1),
      'name_en', k->'name_en'->>(i - 1), 'target_margin', k->'margin'->>(i - 1), 'tax_code', k->'tax'->>(i - 1),
      'payment_days', k->'pdays'->>(i - 1), 'sort', i * 10,
      'stock_account_no', '3000000' || i, 'purchase_account_no', '6000000' || i, 'sales_account_no', '7000000' || i,
      'variation_account_no', '6100000' || i, 'rebate_account_no', case when i = 4 then '60900001' end));
    select partner_id into v from erp.create_partner(e, 'vendor', k->'vendor'->>(i - 1), k->'vendor_vat'->>(i - 1));
    update erp.business_partners set payment_days = (k->'pdays'->>(i - 1))::int where id = v;
  end loop;
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'surface_m2', 600));
  perform erp.create_partner(e, 'creditor', 'Inmuebles Ficticios del Puerto SL', 'B38211058');
  perform erp.create_partner(e, 'creditor', 'Energía Ficticia Canaria SL',       'B38211066');
  perform erp.create_partner(e, 'creditor', 'Servicios Ficticios Teide SL',      'B38211074');
  select partner_id, account_no into opening, v_sup_acc from erp.create_partner(e, 'vendor', 'Proveedores varios (saldo de apertura)', 'B38211082');

  -- 1. El balance de apertura (01-01-2026)
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  select v_entry, e, x.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x.acc), x.d, x.c,
         case when x.acc = v_sup_acc then opening end
  from (values (1, '21500001', 360000::numeric, 0::numeric), (2, '28150001', 0, 72000),
               (3, '30000001', (k->'open'->>0)::numeric, 0), (4, '30000002', (k->'open'->>1)::numeric, 0),
               (5, '30000003', (k->'open'->>2)::numeric, 0), (6, '30000004', (k->'open'->>3)::numeric, 0),
               (7, '30000005', (k->'open'->>4)::numeric, 0), (8, '57200001', 60000, 0),
               (9, v_sup_acc, 0, 300000), (10, '10000001', 0, 100000), (11, '11300001', 0, 69500)) x(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  perform erp.retail_case_mark(e, 1, 0);

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.retail_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'tajinaste_rojo', p_mode, 2)
  on conflict (company_id) do update set next_month = 2, mode = excluded.mode, updated_at = now();
end $$;
revoke all on function erp.retail_case_tajinaste(uuid, text) from public, anon;
grant execute on function erp.retail_case_tajinaste(uuid, text) to authenticated;

-- Seguir cargando un caso por meses: p_months meses en esta llamada (la web pide de uno en uno y enseña el avance)
create or replace function erp.case_continue(p_company uuid, p_months int default 1)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare l erp.case_loads; i int := 0;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  select * into l from erp.case_loads where company_id = p_company;
  if not found then raise exception 'This company has no case being loaded'; end if;
  while l.next_month <= l.last_month and i < greatest(coalesce(p_months, 1), 1) loop
    if l.case_key = 'tajinaste_rojo' then perform erp.retail_case_month(p_company, l.next_month, l.mode);
    else raise exception 'Case % does not load by months', l.case_key; end if;
    l.next_month := l.next_month + 1; i := i + 1;
  end loop;
  update erp.case_loads set next_month = l.next_month, updated_at = now() where company_id = p_company;
  return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
    'left', greatest(l.last_month - l.next_month + 1, 0), 'done', l.next_month > l.last_month,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
end $$;
revoke all on function erp.case_continue(uuid, int) from public, anon;
grant execute on function erp.case_continue(uuid, int) to authenticated;

-- ---------------------------------------------------------------------
-- 9) AF-131 · Un anticipo en divisa se paga o se cobra al tipo de su factura, con aviso (prueba en la fase 114)
-- ---------------------------------------------------------------------
drop function if exists erp.post_payment_fx(jsonb);
CREATE FUNCTION erp.post_payment_fx(p jsonb)
 RETURNS TABLE(payment_id uuid, entry_no integer, warnings jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_type    text := p->>'payment_type';
  v_date    date := (p->>'payment_date')::date;
  v_cur     text := upper(btrim(p->>'currency_code'));
  v_rate    numeric := nullif(btrim(p->>'fx_rate'), '')::numeric;
  v_partner erp.business_partners;
  v_cash    erp.gl_accounts;
  v_inv     erp.invoices;
  x         record;
  a         record;
  v_fy      uuid;
  v_entry   uuid;
  v_no      int;
  v_pay     uuid;
  v_docs    text;
  v_desc    text;
  v_apps    jsonb := '[]'::jsonb;
  v_bk      numeric;
  v_e       numeric;
  v_d       numeric;
  v_book    numeric := 0;
  v_cash_eur numeric := 0;
  v_fc      numeric := 0;
  v_gain    numeric := 0;
  v_loss    numeric := 0;
  v_n       int := 0;
  v_warn    jsonb := '[]'::jsonb;   -- 0131 · AF-131
  v_r       numeric;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_type is null or v_type not in ('payment', 'collection') then raise exception 'Invalid payment type: %', v_type; end if;
  if v_date is null then raise exception 'The payment date is required'; end if;
  if v_cur is null or v_cur !~ '^[A-Z]{3}$' then raise exception 'The currency must be a 3-letter code (EUR, USD, GBP…)'; end if;
  if v_rate is null or v_rate <= 0 then raise exception 'Write the exchange rate of the day: 1 € = x %', v_cur; end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found then raise exception 'Choose the partner of the payment'; end if;
  if v_partner.gl_account_id is null then raise exception 'Partner % has no posting account', v_partner.name; end if;
  if v_partner.partner_type <> all ((case v_type when 'payment' then array['vendor', 'creditor'] else array['customer', 'debtor'] end)) then
    raise exception 'A % needs a %', case v_type when 'payment' then 'payment' else 'collection' end,
      case v_type when 'payment' then 'vendor or creditor' else 'customer or debtor' end;
  end if;
  select * into v_cash from erp.gl_accounts
  where company_id = v_company and account_no = p->>'cash_account_no' and account_type = 'posting';
  if not found or left(v_cash.account_no, 2) <> '57' then raise exception 'Choose a cash or bank account (57)'; end if;
  if v_cash.blocked then raise exception 'Account % is blocked', v_cash.account_no; end if;
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v_cash.id and not ca.active) then
    raise exception 'Cash account % is closed', v_cash.account_no;
  end if;

  if jsonb_typeof(p->'applications') <> 'array' or jsonb_array_length(p->'applications') = 0 then
    raise exception 'Choose at least one invoice to apply the payment to';
  end if;
  if (select count(*) from jsonb_array_elements(p->'applications') y) <> (select count(distinct y->>'invoice_id') from jsonb_array_elements(p->'applications') y) then
    raise exception 'The same invoice appears twice in the payment';
  end if;

  for a in select (y->>'invoice_id')::uuid as invoice_id,
                  round(coalesce(nullif(y->>'amount_fc', ''), y->>'amount')::numeric, 2) as amount_fc
           from jsonb_array_elements(p->'applications') y loop
    select * into v_inv from erp.invoices where id = a.invoice_id and company_id = v_company;
    if not found then raise exception 'Invoice not found in this company'; end if;
    if v_inv.partner_id <> v_partner.id then raise exception 'Invoice % belongs to another partner', v_inv.invoice_no; end if;
    if v_inv.document_kind <> 'invoice' then
      raise exception 'Payments are applied to invoices, not to credit memos (%)', v_inv.invoice_no;
    end if;
    if v_inv.invoice_type <> (case v_type when 'payment' then 'purchase' else 'sale' end) then
      raise exception 'Invoice % is not a % invoice', v_inv.invoice_no, case v_type when 'payment' then 'received' else 'issued' end;
    end if;
    if v_inv.currency_code <> v_cur then
      raise exception 'Invoice % is in %: a payment in % cannot be applied to it', v_inv.invoice_no, v_inv.currency_code, v_cur;
    end if;
    if v_inv.posting_date > v_date then
      raise exception 'Invoice % is dated after the payment', v_inv.invoice_no;
    end if;
    if exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = v_inv.id and r.revaluation_date > v_date) then
      raise exception 'Invoice % was revalued at year end after %: the payment cannot be earlier', v_inv.invoice_no, v_date;
    end if;
    if a.amount_fc is null or a.amount_fc <= 0 then
      raise exception 'The amount applied to invoice % must be greater than zero', v_inv.invoice_no;
    end if;
    select * into x from erp.fx_open_items(v_company, '9999-12-31') o where o.invoice_id = v_inv.id;
    if a.amount_fc > x.pending_fc then
      raise exception 'Invoice % only has % % pending (you applied %)', v_inv.invoice_no, x.pending_fc, v_cur, a.amount_fc;
    end if;
    v_bk := erp.fx_book_part(x.pending_eur, x.pending_fc, a.amount_fc);   -- sale de libros, al tipo en libros
    -- 0131 · v0.92.0 · AF-131: un anticipo es una partida no monetaria. Se paga o se cobra al tipo de su factura (sin
    -- diferencia de cambio), y si el tipo escrito es otro, se avisa.
    v_r := v_rate;
    if v_inv.is_advance and v_inv.fx_rate <> v_rate then
      v_r := v_inv.fx_rate;
      v_warn := v_warn || jsonb_build_object('code', 'advance_at_invoice_rate', 'invoice_no', v_inv.invoice_no,
                                             'rate_given', v_rate, 'invoice_rate', v_inv.fx_rate);
    end if;
    v_e  := erp.fx_to_eur(a.amount_fc, v_r);                              -- entra o sale del banco, al tipo de hoy (o al del anticipo)
    v_d  := erp.fx_difference(v_type, v_bk, v_e);
    v_book := v_book + v_bk; v_cash_eur := v_cash_eur + v_e; v_fc := v_fc + a.amount_fc;
    if v_d > 0 then v_gain := v_gain + v_d; else v_loss := v_loss - v_d; end if;
    v_apps := v_apps || jsonb_build_object('invoice_id', v_inv.id, 'amount', v_bk, 'amount_fc', a.amount_fc, 'fx_difference', v_d);
  end loop;

  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;

  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id in (select (y->>'invoice_id')::uuid from jsonb_array_elements(p->'applications') y);
  v_desc := coalesce(nullif(btrim(p->>'description'), ''),
                     case v_type when 'payment' then 'Pago ' else 'Cobro ' end || 'factura ' || v_docs || ' · ' || v_partner.name
                     || ' · ' || replace(trim(to_char(v_fc, 'FM999999999990.00')), '.', ',') || ' ' || v_cur || ' a ' || replace(trim(to_char(v_rate, 'FM9999990.0999')), '.', ','));

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy, v_date, left(v_desc, 250), left(v_docs, 60))
  returning id into v_entry;
  -- Cobro: banco (lo que entra) al Debe y el cliente (lo que sale de libros) al Haber
  -- Pago: el proveedor (lo que sale de libros) al Debe y el banco (lo que sale) al Haber
  -- La diferencia: 768 al Haber (positiva) y 668 al Debe (negativa)
  v_n := 1;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n, case v_type when 'payment' then v_partner.gl_account_id else v_cash.id end,
          case v_type when 'payment' then v_book else v_cash_eur end, 0, case v_type when 'payment' then v_partner.id end, null);
  if v_loss > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '668', 'Diferencias negativas de cambio'), v_loss, 0,
            'Diferencia negativa de cambio');
  end if;
  v_n := v_n + 1;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n, case v_type when 'payment' then v_cash.id else v_partner.gl_account_id end,
          0, case v_type when 'payment' then v_cash_eur else v_book end, case v_type when 'collection' then v_partner.id end, null);
  if v_gain > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '768', 'Diferencias positivas de cambio'), 0, v_gain,
            'Diferencia positiva de cambio');
  end if;
  v_no := erp.post_entry(v_entry);

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id,
                            currency_code, fx_rate, amount_fc)
  values (v_company, v_type, v_partner.id, v_date, v_cash.id, v_cash_eur, v_desc, v_entry, v_cur,
          case when jsonb_array_length(v_warn) > 0 then v_r else v_rate end, v_fc)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount, amount_fc, fx_difference)
  select v_pay, (y->>'invoice_id')::uuid, v_company, (y->>'amount')::numeric, (y->>'amount_fc')::numeric, (y->>'fx_difference')::numeric
  from jsonb_array_elements(v_apps) y;

  payment_id := v_pay; entry_no := v_no; warnings := v_warn;
  return next;
end $function$
;
revoke all on function erp.post_payment_fx(jsonb) from public, anon;
grant execute on function erp.post_payment_fx(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 10) load_case: el supermercado tiene su cargador
-- ---------------------------------------------------------------------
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

-- ---------------------------------------------------------------------
-- 11) AF-133 · El caso de las salsas avisa: la importación paga el IGIC en la aduana (aquí no se simula)
-- ---------------------------------------------------------------------
update erp.case_steps set
  why = 'Especias de «Spice Traders (ficticio)» por 5.000 $. Ese día 1 € = 1,06 $: 5.000 / 1,06 = 4.716,98 €. Aviso: en la realidad, al importar mercancía en Canarias se paga el IGIC en la aduana (con el DUA de importación), además de los aranceles. Esta versión no lo simula: la factura del proveedor va sin IGIC.',
  why_en = 'Spices from «Spice Traders (fictitious)» for $5,000. That day €1 = $1.06: 5,000 / 1.06 = €4,716.98. Note: in real life, importing goods into the Canary Islands pays IGIC at customs (with the import declaration), plus duties. This version does not simulate it: the supplier invoice carries no IGIC.'
where case_key = 'salsas_laurisilva' and n = 52;
