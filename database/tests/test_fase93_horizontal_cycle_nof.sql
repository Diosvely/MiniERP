-- =====================================================================
-- PRUEBAS FASE 93 · Análisis horizontal, periodo medio de maduración y NOF (migración 0109 · v0.65.0 · ADR 0076)
-- ---------------------------------------------------------------------
-- Diseño v0.65.0 (H1 a H4). Una empresa comercial ficticia con 2025 (apertura a mano) y 2026 (apertura del cierre):
--   1. varios ejercicios: el mismo Balance de siempre, año a año (y no más de 5);
--   2. periodo medio de maduración con saldos medios: almacenamiento, cobro y pago; económico y financiero;
--   3. NOF frente al fondo de maniobra (FM − NOF = la tesorería, sin deudas financieras);
--   4. una empresa industrial sin apertura: almacenamiento de materias primas, fabricación y venta;
--   5. otro usuario no ve nada.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local'),
  ('00000000-0000-0000-0000-0000000000c3', 'fabrica@test.local');
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
create or replace function public.borrador(e uuid, d date, l jsonb) returns uuid language plpgsql as $$
declare a uuid;
begin
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and d between starting_date and ending_date), d, 'Movimiento')
  returning id into a;
  insert into erp.journal_lines (entry_id, line_no, gl_account_id, debit, credit)
  select a, x.ord, (select id from erp.gl_accounts where company_id = e and account_no = x.v->>0), (x.v->>1)::numeric, (x.v->>2)::numeric
  from jsonb_array_elements(l) with ordinality as x(v, ord);
  return a;
end $$;

create or replace function public.asiento(e uuid, d date, l jsonb) returns void language sql as $$
  select erp.post_entry(public.borrador(e, d, l)) $$;
grant execute on function public.falla(text, text), public.borrador(uuid, date, jsonb), public.asiento(uuid, date, jsonb) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$
declare e uuid; a uuid; c jsonb; n int;
begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Ciclo Comercial SL (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('empresa', e);
  perform erp.create_fiscal_year(e, 2025);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('10000001', 'Capital social'), ('57200001', 'Banco'), ('70000001', 'Ventas de mercaderías'), ('60000001', 'Compras de mercaderías'),
    ('61000001', 'Variación de existencias de mercaderías'), ('30000001', 'Mercaderías'), ('43000001', 'Clientes'),
    ('40000001', 'Proveedores')) as s(no, name);
  a := public.borrador(e, '2025-01-01', '[["57200001",20000,0],["10000001",0,20000]]');
  perform erp.set_entry_opening(a); perform erp.post_entry(a);
  perform public.asiento(e, '2025-02-01', '[["60000001",6000,0],["40000001",0,6000]]');
  perform public.asiento(e, '2025-03-01', '[["43000001",12000,0],["70000001",0,12000]]');
  perform public.asiento(e, '2025-05-01', '[["57200001",8000,0],["43000001",0,8000]]');
  perform public.asiento(e, '2025-06-01', '[["40000001",4000,0],["57200001",0,4000]]');
  perform public.asiento(e, '2025-12-31', '[["30000001",1500,0],["61000001",0,1500]]');
  perform erp.close_fiscal_year(e, 2025, true);
  perform public.asiento(e, '2026-03-01', '[["60000001",3650,0],["40000001",0,3650]]');
  perform public.asiento(e, '2026-04-01', '[["43000001",7300,0],["70000001",0,7300]]');
  perform public.asiento(e, '2026-12-31', '[["61000001",1500,0],["30000001",0,1500]]');
  perform public.asiento(e, '2026-12-31', '[["30000001",2000,0],["61000001",0,2000]]');

  -- 1. Varios ejercicios
  assert (select count(distinct year) from erp.fs_multi_year(e, 'balance', 2026)) = 2, 'dos ejercicios';
  assert (select amount from erp.fs_multi_year(e, 'balance', 2026) where year = 2025 and code = 'ACT') = 29500, 'activo 2025';
  assert (select amount from erp.fs_multi_year(e, 'balance', 2026) where year = 2026 and code = 'ACT') = 37300, 'activo 2026';
  assert (select amount from erp.fs_multi_year(e, 'balance', 2026) where year = 2026 and code = 'ACT')
       = (select amount from erp.financial_statement(e, 2026, 'balance') where code = 'ACT'), 'el mismo Balance de siempre';
  assert (select amount from erp.fs_multi_year(e, 'pyg', 2026, 5) where year = 2025 and code = 'P1') = 12000, 'la PyG también';
  assert (select count(distinct year) from erp.fs_multi_year(e, 'balance', 2026, 1)) = 1, 'el número de años se respeta';
  raise notice 'OK  · 1. Balance y PyG de varios ejercicios';

  -- 2. Periodo medio de maduración (2026, saldos medios con la apertura)
  c := erp.cash_cycle(e, 2026);
  assert (c->>'with_opening')::boolean and not (c->>'industrial')::boolean and (c->>'days')::int = 365, 'comercial, con apertura: ' || c::text;
  assert (c->>'pm_storage')::numeric = 202.8, 'almacenamiento: 1.750 / 3.150 × 365 = ' || (c->>'pm_storage');
  assert (c->>'pm_collection')::numeric = 382.5, 'cobro: 7.650 / 7.300 × 365 = ' || (c->>'pm_collection');
  assert (c->>'pm_payment')::numeric = 382.5, 'pago: 3.825 / 3.650 × 365 = ' || (c->>'pm_payment');
  assert (c->>'pmm_economic')::numeric = 585.3 and (c->>'pmm_financial')::numeric = 202.8, 'económico y financiero';
  assert (c->>'pm_production') is null and (c->>'pm_sale') is null, 'sin fabricación en una comercial';
  raise notice 'OK  · 2. periodo medio de maduración económico y financiero';

  -- 3. NOF frente al fondo de maniobra
  assert (c->>'nof_assets')::numeric = 13300 and (c->>'nof_liabilities')::numeric = 5650 and (c->>'nof')::numeric = 7650, 'NOF: ' || c::text;
  assert (c->>'fm')::numeric = 31650 and (c->>'fm_minus_nof')::numeric = 24000, 'FM − NOF = la tesorería (sin deuda financiera)';
  c := erp.cash_cycle(e, 2026, '2026-06-30');
  assert (c->>'days')::int = 181 and (c->>'to_date') = '2026-06-30', 'a una fecha: los días del periodo';
  raise notice 'OK  · 3. NOF y fondo de maniobra';
end $$;

-- 4. Empresa industrial, primer año sin apertura (otro titular: cada cuenta crea una empresa)
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c3', false) \gset
do $$
declare e uuid; c jsonb;
begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Fábrica Ciclo SL (ficticia)', 'manufacturing', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('fabrica', e);
  perform erp.create_fiscal_year(e, 2026);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('57200001', 'Banco'), ('60100001', 'Compras de materias primas'), ('61100001', 'Variación de materias primas'),
    ('31000001', 'Materias primas'), ('33000001', 'Productos en curso'), ('35000001', 'Productos terminados'),
    ('71000001', 'Variación de productos en curso'), ('71200001', 'Variación de productos terminados'),
    ('64000001', 'Sueldos y salarios'), ('40000001', 'Proveedores'), ('10000001', 'Capital social')) as s(no, name);
  perform public.asiento(e, '2026-01-10', '[["57200001",5000,0],["10000001",0,5000]]');
  perform public.asiento(e, '2026-02-01', '[["60100001",1000,0],["40000001",0,1000]]');
  perform public.asiento(e, '2026-03-01', '[["64000001",500,0],["57200001",0,500]]');
  perform public.asiento(e, '2026-12-31', '[["31000001",300,0],["61100001",0,300]]');
  perform public.asiento(e, '2026-12-31', '[["33000001",200,0],["71000001",0,200]]');
  perform public.asiento(e, '2026-12-31', '[["35000001",400,0],["71200001",0,400]]');
  c := erp.cash_cycle(e, 2026);
  assert (c->>'industrial')::boolean and not (c->>'with_opening')::boolean, 'industrial y sin apertura (saldos a la fecha)';
  assert (c->>'pm_storage')::numeric = 156.4, 'materias primas: 300 / 700 × 365 = ' || (c->>'pm_storage');
  assert (c->>'pm_production')::numeric = 60.8, 'fabricación: 200 / 1.200 × 365 = ' || (c->>'pm_production');
  assert (c->>'pm_sale')::numeric = 243.3, 'venta: 400 / 600 × 365 = ' || (c->>'pm_sale');
  assert (c->>'pm_collection') is null and (c->>'pmm_economic') is null, 'sin ventas no hay periodo de cobro ni total';
  raise notice 'OK  · 4. empresa industrial: materias primas, fabricación y venta';
end $$;

-- 5. Otro usuario
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$
declare e uuid := (select v from public.ctx where k = 'empresa');
begin
  assert public.falla(format('select erp.cash_cycle(%L, 2026)', e), 'Not allowed'), 'no ve el ciclo';
  assert not exists (select 1 from erp.fs_multi_year(e, 'balance', 2026)), 'ni los ejercicios';
  raise notice 'OK  · 5. otro usuario no ve nada';
end $$;

reset role;
\echo '✓ fase 93 · Análisis horizontal, periodo medio de maduración y NOF'
