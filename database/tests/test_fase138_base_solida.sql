-- =====================================================================
-- PRUEBAS FASE 138 · Base sólida (migración 0156 · v1.21.1 · ADR 0132)
-- ---------------------------------------------------------------------
-- Las cuentas esperadas salen del cuadro del PGC (RD 1514/2007, cuarta parte), no del código del ERP:
--   5291 a corto para impuestos · 5292 a corto para otras responsabilidades · 7951 y 7952, sus excesos · 7954, comerciales.
--   1. cada tipo de provisión, en la cuenta cuyo NOMBRE oficial es el suyo (erp.pgc_accounts), y el litigio de la auditoría;
--   2. una empresa con cuentas de antes de la v1.21.1: no se tocan sus apuntes, y lo nuevo va a la cuenta buena;
--   3. Comprobaciones vigila la 5291; 4. normas: IGIC, factura y capital mínimo; 5. los 12 pendientes, pendientes.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null);
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.e() returns uuid language sql stable as $$ select v from public.ctx where k = 'empresa' $$;
create or replace function public.asiento(y int, n int) returns text language sql as $$
  select string_agg(g.account_no || ' ' || case when l.debit > 0 then 'D ' || l.debit else 'H ' || l.credit end, ' | ' order by l.line_no)
  from erp.journal_entries j join erp.fiscal_years fy on fy.id = j.fiscal_year_id and fy.year = y
  join erp.journal_lines l on l.entry_id = j.id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = public.e() and j.entry_no = n $$;
create or replace function public.dota(tipo text, plazo text, importe numeric, fecha date) returns table (id uuid, n int) language sql as $$
  select r.provision_id, r.entry_no from erp.create_provision(jsonb_build_object('company_id', public.e(), 'kind', tipo, 'term', plazo,
    'description', 'Prueba (ficticia)', 'amount', importe, 'provision_date', fecha, 'expense_account_no', '67800001')) r $$;
create or replace function public.paga(p uuid, importe numeric, fecha date) returns int language sql as $$
  select r.entry_no from erp.apply_provision(jsonb_build_object('provision_id', p, 'application_date', fecha, 'paid', importe, 'cash_account_no', '57200001')) r $$;
grant execute on all functions in schema public to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare x uuid; w uuid; begin
  insert into erp.companies (name, industry, tax_territory, created_by) values ('Servicios Roque Gris (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into x;
  insert into public.ctx values ('empresa', x);
  perform erp.create_fiscal_year(x, 2026);
  perform erp.create_posting_account(x, '67800001', 'Gastos excepcionales');
  perform erp.create_posting_account(x, '57200001', 'Banco');
  perform erp.create_posting_account(x, '10000001', 'Capital');
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  select x, id, '2026-01-02', 'Capital' from erp.fiscal_years where company_id = x returning id into w;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select w, x, n, g.id, d, h from (values (1, '57200001', 90000, 0), (2, '10000001', 0, 90000)) t(n, no, d, h) join erp.gl_accounts g on g.company_id = x and g.account_no = t.no;
  perform erp.post_entry(w);
end $$;

\echo '1. Cada provisión, en la cuenta que le da el PGC'
do $$ declare r record; v text; d record; n int; begin
  for r in select * from (values ('taxes', 'long', '141', 'Provisión para impuestos', '7951'), ('liabilities', 'long', '142', 'Provisión para otras responsabilidades', '7952'),
                                 ('taxes', 'short', '5291', 'Provisión a corto plazo para impuestos', '7951'),
                                 ('liabilities', 'short', '5292', 'Provisión a corto plazo para otras responsabilidades', '7952'),
                                 ('commercial', 'short', '4999', 'Provisión para otras operaciones comerciales', '7954')) t(tipo, plazo, cuenta, nombre, exceso) loop
    select * into d from public.dota(r.tipo, r.plazo, 100, '2026-06-30');
    select pa.account_no || '·' || pa.name || '·' || left(xa.account_no, 4) into v from erp.provisions p
    join erp.gl_accounts pa on pa.id = p.provision_account_id join erp.gl_accounts xa on xa.id = p.excess_account_id where p.id = d.id;
    assert v = rpad(r.cuenta, 7, '0') || '1·' || r.nombre || '·' || r.exceso, r.tipo || ' ' || r.plazo || ': ' || v;
  end loop;
  -- el nombre oficial de cada cuenta de cuatro cifras es el que usa el módulo
  select string_agg(a.account || ' ' || a.name, ', ') into v from erp.pgc_accounts a join erp.gl_accounts g on g.company_id = public.e() and left(g.account_no, 4) = a.account
  where a.account ~ '^(529|795)' and a.name <> g.name;
  assert v is null, 'nombre que no es el del PGC: ' || v;
  -- el litigio de la auditoría: 15.000 provisionados, se pagan 14.000
  select * into d from public.dota('liabilities', 'short', 15000, '2026-06-30');
  n := public.paga(d.id, 14000, '2026-09-15');
  assert public.asiento(2026, n) = '52920001 D 15000.00 | 57200001 H 14000.00 | 79520001 H 1000.00', public.asiento(2026, n);
  select * into d from public.dota('taxes', 'short', 3000, '2026-06-30');
  n := public.paga(d.id, 2500, '2026-09-15');
  assert public.asiento(2026, n) = '52910001 D 3000.00 | 57200001 H 2500.00 | 79510001 H 500.00', public.asiento(2026, n);
end $$;

\echo '2. Una empresa con cuentas de antes'
do $$ declare x uuid; w uuid; begin
  insert into erp.companies (name, industry, tax_territory, created_by) values ('Servicios Roque Viejo (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into x;
  update public.ctx set v = x where k = 'empresa';
  perform erp.create_fiscal_year(x, 2026);
  perform erp.create_posting_account(x, t.no, t.name) from (values ('67800001', 'Gastos excepcionales'), ('57200001', 'Banco'),
    ('52920001', 'Provisión a corto plazo para impuestos'), ('79520001', 'Exceso de provisión para impuestos'),   -- las que creaba el ERP
    ('52930001', 'Provisión a corto plazo para otras responsabilidades'), ('79530001', 'Exceso de provisión para otras responsabilidades')) t(no, name);
end $$;
reset role;
-- Un litigio vivo registrado con la versión anterior: su saldo está en la 5293 y su exceso iría a la 7953. Después, la migración
do $$ declare x uuid := public.e(); p erp.provisions; w uuid; cta jsonb; begin
  select jsonb_object_agg(account_no, id) into cta from erp.gl_accounts where company_id = x and account_type = 'posting';
  insert into erp.provisions (company_id, code, kind, term, description, provision_account_id, expense_account_id, excess_account_id)
  values (x, 'PRV-0001', 'liabilities', 'short', 'Litigio de antes (ficticio)', (cta->>'52930001')::uuid, (cta->>'67800001')::uuid, (cta->>'79530001')::uuid) returning * into p;
  w := erp.provision_post(x, '2026-06-30', 'Provisión PRV-0001', jsonb_build_array(jsonb_build_object('account_id', cta->>'67800001', 'debit', 5000), jsonb_build_object('account_id', cta->>'52930001', 'credit', 5000)));
  perform erp.provision_add_movement(p, 'allocation', '2026-06-30', 0, 5000, w);
  insert into public.ctx values ('viejo', p.id);
end $$;
\i database/migrations/0156_solid_base.sql
\i database/migrations/0157_pgc_cards.sql
set role authenticated;
do $$ declare d record; n int; begin
  select * into d from public.dota('liabilities', 'short', 1000, '2026-07-31');
  n := public.paga(d.id, 900, '2026-09-15');
  assert public.asiento(2026, n) = '52920002 D 1000.00 | 57200001 H 900.00 | 79520002 H 100.00', 'lo nuevo no se mezcla con una cuenta «para impuestos»: ' || public.asiento(2026, n);
  select * into d from public.dota('taxes', 'short', 1000, '2026-07-31');
  assert public.asiento(2026, d.n) like '%52910001 H 1000.00', public.asiento(2026, d.n);
  assert (select name from erp.gl_accounts where company_id = public.e() and account_no = '52920001') = 'Provisión a corto plazo para impuestos', 'la cuenta antigua no se renombra';
  -- el litigio de antes: sale de la cuenta donde está y su exceso ya va a la buena
  n := public.paga((select v from public.ctx where k = 'viejo'), 4000, '2026-10-15');
  assert public.asiento(2026, n) = '52930001 D 5000.00 | 57200001 H 4000.00 | 79520002 H 1000.00', public.asiento(2026, n);
  assert (select items from erp.run_audit_checks(public.e(), 2026) where code = 'provisions_ledger') = 0, 'la contabilidad cuadra con las fichas, antiguas y nuevas';
end $$;

\echo '3. Comprobaciones y cuentas controladas'
do $$ declare w uuid; begin   -- un apunte a mano en la 5291, sin ficha: se contabiliza (modo guiado) y Comprobaciones lo enseña
  perform erp.set_control_mode(public.e(), 'guided');
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  select public.e(), id, '2026-11-02', 'A mano' from erp.fiscal_years where company_id = public.e() returning id into w;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select w, public.e(), n, g.id, d, h from (values (1, '67800001', 50, 0), (2, '52910001', 0, 50)) t(n, no, d, h) join erp.gl_accounts g on g.company_id = public.e() and g.account_no = t.no;
  perform erp.post_entry(w);
  assert (select items from erp.run_audit_checks(public.e(), 2026) where code = 'provisions_ledger') > 0, 'la comprobación mira la 5291';
end $$;
reset role;
do $$ begin
  assert (select count(*) from erp.control_rules where account_prefix in ('5291', '5292', '5293') and modules = '{provisions}') = 3, 'las tres, del módulo de Provisiones';
  assert (select note like '%otras responsabilidades%' from erp.control_rules where account_prefix = '5292'), 'la 5292 dice lo que es';
  assert not has_function_privilege('authenticated', 'erp.provision_subaccount(uuid,text,text)', 'execute')
     and not has_function_privilege('authenticated', 'erp.provision_excess_account(uuid,text)', 'execute'), 'crear cuentas de una empresa, solo desde el módulo';
end $$;

\echo '4. Las normas'
do $$ declare v text; begin
  assert not exists (select 1 from erp.sources where key = 'ley4_2012'), 'la norma derogada no está';
  assert (select array_agg(source order by sort) from erp.concept_sources where concept = 'igic') = '{ley20_1991,dl1_2025}', 'el IGIC, con su norma vigente';
  assert (select array_agg(source order by sort) from erp.concept_sources where concept = 'creditMemo') = '{liva,rd1619,pgc}', 'la rectificativa, con el Reglamento de facturación';
  select string_agg(key, ', ') into v from erp.concepts where concat(definition, example, definition_en, example_en) ~ '4/2012|art\. 4\.2|5293|7953';
  assert v is null, 'textos con una cita o una cuenta equivocada: ' || v;
  assert not exists (select 1 from erp.case_steps where concat(why, why_en) like '%4/2012%'), 'las salsas citan la norma vigente';
  assert (select count(*) from erp.case_steps where why like '%Decreto Legislativo 1/2025%' and why_en like '%Legislative Decree 1/2025%') = 1, 'en los dos idiomas';
  assert (select bool_and(prosrc !~ 'art\. 4\.3 LSC') from pg_proc where pronamespace = 'erp'::regnamespace), 'el capital mínimo de la SA es el art. 4.2';
end $$;

\echo '5. El Glosario'
do $$ declare v text; begin
  select string_agg(term, ', ') into v from (select term from erp.concepts group by term having count(*) > 1) t;
  assert v is null, 'dos conceptos con el mismo nombre: ' || v;
  assert (select count(*) from erp.concepts where pending) = 12, 'los 12 siguen pendientes: los valida Diosvely';
end $$;

\echo '✔ FASE 138 OK · base sólida'
