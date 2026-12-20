-- =====================================================================
-- PRUEBAS FASE 112 · Financiera I: instrumentos financieros de activo (plan PYMES)
-- (migración 0128 · v0.89.0 · ADR 0100)
-- ---------------------------------------------------------------------
-- Diseño v0.89.0 (20-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo»:
--   1. TIE del bono 4,4538 %; tabla 213,78 / 216,63 / 219,59, y cierra en 0;
--   2. asientos de junio a octubre con sus importes; el dividendo de antes de la compra va contra la 250, sin la 760;
--   3. cierre: intereses 105,73 (75,00 + 30,73); valor razonable +400; deterioro 280; el paso 11 del asistente;
--   4. efecto: PyG de las inversiones +210,73 (505,73 − 295,00); balance 250 neto 2.600 · 251 4.830,73 · 540 5.400 ·
--      546 75; banco 19.750 − 12.717,80 = 7.032,20;
--   5. venta de prueba (no del caso): las acciones a 11,00 → beneficio 100 a la 766;
--   6. la categoría no se cambia después de la compra; validaciones;
--   7. RLS: otra empresa no ve los activos; el borrado completo deja 0 filas.
-- El TIE y la tabla como funciones puras los comprueba Vitest (tests/investments.test.js).
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'fabrica@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 5)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create table public.num (k text primary key, v numeric);
grant all on public.num to authenticated;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
grant execute on function public.falla(text, text) to authenticated;
-- Saldo de las subcuentas que empiezan por un prefijo (Debe − Haber), en una empresa
create or replace function public.saldo(e uuid, pref text) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = e and j.status = 'posted' and g.account_no like pref || '%';
$$;
-- Las líneas de un asiento como texto: «cuenta D importe · cuenta H importe»
create or replace function public.lineas(e uuid, doc text, fecha date) returns text language sql as $$
  select string_agg(left(g.account_no, 3) || case when l.debit > 0 then ' D ' || l.debit else ' H ' || l.credit end, ' · ' order by j.entry_no, l.line_no)
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.document_no = doc and j.posting_date = fecha;
$$;
grant execute on function public.saldo(uuid, text), public.lineas(uuid, text, date) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, completo ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e),
    ('PART', (select id from erp.financial_assets where company_id = e and code = 'PART-01')),
    ('BONO', (select id from erp.financial_assets where company_id = e and code = 'BONO-29')),
    ('ACC', (select id from erp.financial_assets where company_id = e and code = 'ACC-01'));
  assert (select count(*) from erp.financial_assets where company_id = e) = 3, 'tres activos financieros';
  assert (select string_agg(code || ':' || category, ' ' order by purchase_date) from erp.financial_assets where company_id = e)
         = 'PART-01:cost BONO-29:amortized_cost ACC-01:trading', 'las tres cajas: coste, coste amortizado y negociar';
  assert (select count(distinct n) from erp.case_entries where company_id = e and n between 38 and 41) = 4, 'pasos 38 a 41 del caso';
  assert (select count(*) from erp.case_steps where case_key = 'salsas_laurisilva' and n = 42 and phase = 'closing'
          and checklist_code = 'financial_assets') = 1, 'el paso 42 (cierre) va con el asistente';
  -- v0.90.0: el 31-12 el caso solo trae la cuota 6 del leasing (factura y pago); el cierre lo hace quien estudia
  assert not exists (select 1 from erp.journal_entries where company_id = e and posting_date = '2026-12-31'
                     and description not like 'Cuota 6/48%' and description not like 'Pago factura AFF-2026-06%'), 'el 31-12 no está hecho: lo hace quien estudia';
  insert into public.num values ('entries', (select count(*) from erp.journal_entries where company_id = e));
  -- cargar otra vez no duplica nada
  perform erp.fa_case_salsas(e);
  assert (select count(*) from erp.financial_assets where company_id = e) = 3
     and (select count(*) from erp.journal_entries where company_id = e) = (select v from public.num where k = 'entries'), 'se puede cargar dos veces';
end $$;

-- ---------- 1. TIE y tabla del bono (§3.2) ----------
do $$ declare b uuid := (select v from public.ctx where k = 'BONO'); t text; begin
  assert round((select effective_rate from erp.financial_assets where id = b) * 100, 4) = 4.4538, 'TIE 4,4538 %';
  assert (select initial_value from erp.financial_assets where id = b) = 4800.00, 'valor inicial 4.750 + 50 = 4.800';
  select string_agg(concat_ws('|', year, opening, interest, cash, closing), ' ; ' order by year) into t from erp.fa_schedule(b);
  assert t = '1|4800.00|213.78|150.00|4863.78 ; 2|4863.78|216.63|150.00|4930.41 ; 3|4930.41|219.59|5150.00|0', 'tabla del §3.2: ' || t;
  assert (select sum(interest) from erp.fa_schedule(b)) = 650.00, 'intereses de la vida del bono: 5.450 − 4.800 = 650';
  assert (select start_date || '/' || end_date from erp.fa_schedule(b) where year = 1) = '2026-07-01/2027-06-30', 'el año 1, de julio a junio';
  -- puras
  assert round(erp.fa_effective_rate(4800, 5000, 3, 3) * 100, 4) = 4.4538, 'fa_effective_rate pura';
  assert round(erp.fa_effective_rate(5000, 5000, 3, 3) * 100, 6) = 3.000000, 'a la par, el TIE es el cupón';
  assert erp.fa_months('2026-07-01', '2026-12-31') = 6 and erp.fa_months('2026-12-31', '2027-06-30') = 6, 'meses enteros: medio año exacto';
end $$;

-- ---------- 2. Los asientos de junio a octubre (§3.1) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert public.lineas(e, 'PART-01', '2026-06-01') = '250 D 3000.00 · 572 H 3000.00', 'participación: 250 D 3.000 / 572 H 3.000';
  assert public.lineas(e, 'PART-01', '2026-06-15') = '572 D 97.20 · 473 D 22.80 · 250 H 120.00', 'dividendo de antes de la compra: contra la 250';
  assert public.saldo(e, '760') = 0, 'el dividendo no pasa por la 760';
  assert public.lineas(e, 'BONO-29', '2026-07-01') = '251 D 4800.00 · 572 H 4800.00', 'bono: 251 D 4.800 (precio + costes)';
  assert public.lineas(e, 'ACC-01', '2026-10-01') = '540 D 5000.00 · 669 D 15.00 · 572 H 5015.00', 'acciones: la comisión a la 669';
  assert (select detail->>'pre_acquisition' from erp.financial_asset_events where asset_id = (select v from public.ctx where k = 'PART') and kind = 'dividend') = 'true',
    'el dividendo se marca como de beneficios anteriores a la compra';
end $$;

-- ---------- 3. El cierre (31-12) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); p jsonb; r jsonb; begin
  assert (select status || '/' || step from erp.closing_checklist(e, 2026) where code = 'financial_assets') = 'pending/11', 'paso 11 pendiente';
  p := erp.fa_year_end_preview(e, '2026-12-31');
  assert (p->>'pending')::int = 3, 'vista previa: 3 activos por cerrar';
  assert (select (x#>>'{interest,interest}')::numeric from jsonb_array_elements(p->'assets') x where x->>'code' = 'BONO-29') = 105.73, 'vista previa: 105,73';
  assert public.falla(format('select erp.fa_year_end(%L::jsonb)', jsonb_build_object('company_id', e, 'date', '2026-12-31')), 'fair value'),
    'sin el valor razonable de las acciones no se cierra';
  assert not exists (select 1 from erp.financial_asset_events where company_id = e and event_date = '2026-12-31'), 'y no deja nada a medias';
  r := erp.fa_year_end(jsonb_build_object('company_id', e, 'date', '2026-12-31', 'values', jsonb_build_array(
    jsonb_build_object('asset_id', (select v from public.ctx where k = 'ACC'), 'unit_price', 10.80),
    jsonb_build_object('asset_id', (select v from public.ctx where k = 'PART'), 'recoverable', 2600))));
  assert jsonb_array_length(r->'steps') = 3, 'tres pasos de cierre';
  assert public.lineas(e, 'BONO-29', '2026-12-31') = '546 D 75.00 · 251 D 30.73 · 761 H 105.73', 'intereses 105,73 = 75,00 cupón + 30,73';
  assert public.lineas(e, 'ACC-01', '2026-12-31') = '540 D 400.00 · 763 H 400.00', 'valor razonable +400';
  assert public.lineas(e, 'PART-01', '2026-12-31') = '696 D 280.00 · 296 H 280.00', 'deterioro 2.880 − 2.600 = 280';
  assert (select status from erp.closing_checklist(e, 2026) where code = 'financial_assets') = 'done', 'paso 11 hecho';
  assert (select status from erp.case_progress(e) where n = 42) = 'done', 'el paso 42 del caso, hecho';
  -- otra vez no duplica
  r := erp.fa_year_end(jsonb_build_object('company_id', e, 'date', '2026-12-31'));
  assert jsonb_array_length(r->'steps') = 0, 'cerrar dos veces no duplica';
end $$;

-- ---------- 4. Efecto en 2026 (§3.3) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); i numeric; g numeric; begin
  i := -(public.saldo(e, '761') + public.saldo(e, '763'));
  g := public.saldo(e, '669') + public.saldo(e, '696');
  assert i = 505.73, 'ingresos financieros 105,73 + 400 = 505,73';
  assert g = 295.00, 'gastos 15 + 280 = 295';
  assert i - g = 210.73, 'neto +210,73';
  assert public.saldo(e, '250') + public.saldo(e, '296') = 2600.00, '250 neto 2.600';
  assert public.saldo(e, '251') = 4830.73, '251 4.830,73';
  assert public.saldo(e, '540') = 5400.00, '540 5.400';
  assert public.saldo(e, '546') = 75.00, '546 75';
  -- v0.90.0: el banco también paga las 6 cuotas del leasing (4.314,36)
  assert public.saldo(e, '57200001') = 19750 - 12717.80 - 4314.36 - 962.56, 'banco 19.750 − 12.717,80 − 4.314,36 (leasing) − 962,56 (dólares, v0.91.0) = 1.755,28';
  assert (select amount from erp.financial_statement(e, 2026, 'balance') where code = 'ANC.V') = 7430.73, 'balance: inversiones financieras a largo 2.600 + 4.830,73';
  assert (select amount from erp.financial_statement(e, 2026, 'balance') where code = 'AC.IV') = 5475.00, 'balance: a corto 5.400 + 75';
  assert (select (x#>>'{state,carrying}')::numeric from jsonb_array_elements(erp.fa_overview(e)->'assets') x where x->>'code' = 'PART-01') = 2600,
    'la lista: la participación a 2.600';
end $$;

-- ---------- 5. Venta de prueba (no del caso) y reversión ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); a uuid := (select v from public.ctx where k = 'ACC'); n int; begin
  assert public.falla(format('select erp.fa_post_sale(%L::jsonb)', jsonb_build_object('asset_id', a, 'date', '2026-12-30', 'unit_price', 11, 'cash_account_no', '57200001')),
    'earlier than the last step'), 'no se vende con fecha anterior al último paso';
  n := erp.fa_post_sale(jsonb_build_object('asset_id', a, 'date', '2026-12-31', 'unit_price', 11, 'cash_account_no', '57200001'));
  assert n is not null, 'venta contabilizada';
  assert public.lineas(e, 'ACC-01', '2026-12-31') like '%572 D 5500.00 · 540 H 5400.00 · 766 H 100.00', 'acciones a 11,00: beneficio 100 a la 766';
  assert public.saldo(e, '540') = 0, 'la 540 queda a cero';
  assert (select status from erp.financial_assets where id = a) = 'sold', 'vendida';
  assert public.falla(format('select erp.fa_post_sale(%L::jsonb)', jsonb_build_object('asset_id', a, 'date', '2026-12-31', 'price', 1, 'cash_account_no', '57200001')),
    'already been sold'), 'no se vende dos veces';
end $$;

-- ---------- 6. La categoría no se cambia; validaciones ----------
reset role;
do $$ declare b uuid := (select v from public.ctx where k = 'BONO'); begin
  assert public.falla(format('update erp.financial_assets set category = %L where id = %L', 'trading', b), 'cannot be changed'),
    'ni siquiera sin RLS se cambia la categoría';
end $$;
set role authenticated;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); b uuid := (select v from public.ctx where k = 'BONO'); begin
  assert public.falla(format('update erp.financial_assets set category = %L where id = %L', 'trading', b), 'permission denied'),
    'sin escritura directa';
  assert public.falla(format('select erp.fa_post_purchase(%L::jsonb)', jsonb_build_object('company_id', e, 'code', 'X1', 'name', 'X',
    'instrument', 'debt', 'category', 'cost', 'purchase_date', '2026-11-01', 'price', 100, 'cash_account_no', '57200001')), 'does not fit'),
    'la categoría coste es para instrumentos de patrimonio';
  assert public.falla(format('select erp.fa_post_purchase(%L::jsonb)', jsonb_build_object('company_id', e, 'code', 'X2', 'name', 'X',
    'instrument', 'equity', 'category', 'amortized_cost', 'purchase_date', '2026-11-01', 'price', 100, 'cash_account_no', '57200001')), 'nominal'),
    'coste amortizado es para deuda (con nominal, cupón y vencimiento)';
  assert public.falla(format('select erp.fa_post_purchase(%L::jsonb)', jsonb_build_object('company_id', e, 'code', 'PART-01', 'name', 'X',
    'instrument', 'equity', 'category', 'cost', 'purchase_date', '2026-11-01', 'price', 100, 'cash_account_no', '57200001')), 'already'),
    'el código no se repite';
  assert public.falla(format('select erp.fa_post_purchase(%L::jsonb)', jsonb_build_object('company_id', e, 'code', 'X3', 'name', 'X',
    'instrument', 'debt', 'category', 'amortized_cost', 'purchase_date', '2026-11-01', 'price', 100, 'nominal', 100, 'coupon_rate', 2,
    'maturity_date', '2028-03-31', 'cash_account_no', '57200001')), 'whole number of years'), 'cupones anuales: años enteros';
  assert public.falla(format('select erp.fa_post_dividend(%L::jsonb)', jsonb_build_object('asset_id', b, 'date', '2026-12-31', 'amount', 10,
    'cash_account_no', '57200001')), 'Only equity'), 'un bono no da dividendos';
  -- un interés más allá del cupón sin cobrar no se devenga
  assert public.falla(format('select erp.fa_year_end(%L::jsonb)', jsonb_build_object('company_id', e, 'date', '2027-12-31',
    'values', jsonb_build_array(jsonb_build_object('asset_id', (select v from public.ctx where k = 'PART'), 'recoverable', 2600)))), 'coupon'),
    'el devengo se para en el vencimiento del cupón';
end $$;

-- Un dividendo normal (de beneficios de después de la compra) sí es ingreso: 760
do $$ declare e uuid := (select v from public.ctx where k = 'E'); p uuid := (select v from public.ctx where k = 'PART'); begin
  perform erp.fa_post_dividend(jsonb_build_object('asset_id', p, 'date', '2026-12-31', 'amount', 50, 'pre_acquisition', false, 'cash_account_no', '57200001'));
  assert public.saldo(e, '760') = -50.00, 'dividendo normal: 760 H 50';
  assert public.saldo(e, '250') = 2880.00, 'y la inversión no cambia';
end $$;

-- ---------- 7. RLS y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); b uuid := (select v from public.ctx where k = 'BONO'); begin
  assert not exists (select 1 from erp.financial_assets where company_id = e), 'RLS: otra empresa no ve los activos';
  assert not exists (select 1 from erp.financial_asset_events where company_id = e), 'ni sus pasos';
  assert public.falla(format('select erp.fa_overview(%L)', e), 'not found'), 'ni la lista';
  assert public.falla(format('select * from erp.fa_schedule(%L)', b), 'not found'), 'ni la tabla del TIE';
  assert public.falla(format('select erp.fa_year_end_preview(%L, %L)', e, '2026-12-31'), 'not found'), 'ni la vista previa del cierre';
  assert public.falla(format('select erp.fa_year_end(%L::jsonb)', jsonb_build_object('company_id', e, 'date', '2026-12-31')), 'permission'), 'ni cierra';
  assert public.falla(format('select erp.fa_post_dividend(%L::jsonb)', jsonb_build_object('asset_id', b, 'date', '2026-12-31', 'amount', 1,
    'cash_account_no', '57200001')), 'not found'), 'ni contabiliza';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); o jsonb; begin
  o := erp.fa_overview(e);
  assert jsonb_array_length(o->'assets') = 3, 'la lista: tres activos';
  assert (select jsonb_array_length(x->'schedule') from jsonb_array_elements(o->'assets') x where x->>'code' = 'BONO-29') = 3, 'con la tabla del bono';
end $$;

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; t text; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  foreach t in array array['financial_assets', 'financial_asset_events'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'borrado: ' || t;
  end loop;
  assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
end $$;

\echo 'FASE 112 OK · activos financieros (plan PYMES)'
