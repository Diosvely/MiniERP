-- =====================================================================
-- PRUEBAS FASE 125 · Los casos, en tandas más cortas (migración 0141 · v1.0.2)
-- ---------------------------------------------------------------------
--   1. crear la asesoría solo la prepara: faltan los 12 meses;
--   2. con p_months = 0 cada mes va en dos llamadas: primero las 80 igualas y después el resto;
--   3. la carga corta y la de siempre dan los mismos asientos y los mismos pasos;
--   4. en los demás casos, p_months = 0 es un mes;
--   5. un cobro encuentra su factura por el índice, sin leer todas las de la base.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'asesoria@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 9)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
-- Todo el diario de una empresa, y los asientos de cada paso, en una huella
create or replace function public.huella(p uuid) returns text language sql stable as $$
  select md5(string_agg(concat_ws('|', f.year, j.entry_no, j.posting_date, j.description, j.document_no, g.account_no, l.line_no, l.debit, l.credit, b.name, l.tax_code,
                                  (select string_agg(c.n::text, ',' order by c.n) from erp.case_entries c where c.entry_id = j.id)), E'\n' order by f.year, j.entry_no, l.line_no))
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.fiscal_years f on f.id = j.fiscal_year_id
  join erp.gl_accounts g on g.id = l.gl_account_id left join erp.business_partners b on b.id = l.partner_id where j.company_id = p
$$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- 1 y 2
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('mareta_alta', 'full'); e := (r->>'company_id')::uuid;
  insert into public.ctx values ('corta', e);
  assert (r->>'left')::int = 12 and not exists (select 1 from erp.recurring_runs where company_id = e), 'crear la empresa no carga ningún mes';
  r := erp.case_continue(e, 0);
  assert (r->>'left')::int = 12 and not (r->>'done')::boolean and (select count(*) from erp.recurring_runs where company_id = e and month = 1) = 80, 'primera mitad de enero: las 80 igualas';
  assert (select count(*) from erp.case_entries where company_id = e and n = 2) = 80, 'y quedan apuntadas en su paso';
  assert not exists (select 1 from erp.payments where company_id = e and payment_date >= '2026-01-01'), 'los cobros, todavía no';
  r := erp.case_continue(e, 0);
  assert (r->>'left')::int = 11 and (select count(*) from erp.recurring_runs where company_id = e) = 80, 'segunda mitad: enero hecho, sin repetir las igualas';
end $$;
select format('select erp.case_continue(%L, 0)', public.e('corta')) from generate_series(1, 4) \gexec

-- 3
insert into public.ctx select 'larga', (erp.create_case_company('mareta_alta', 'full')->>'company_id')::uuid;
select erp.case_continue(public.e('larga'), 3);
reset role;
do $$ begin
  assert (select count(distinct next_month) = 1 and min(next_month) = 4 from erp.case_loads), 'las dos, con el primer trimestre';
  assert public.huella(public.e('corta')) = public.huella(public.e('larga')), 'los mismos asientos y los mismos pasos';
end $$;
set role authenticated;

-- 4
do $$ declare e uuid; begin
  e := (erp.create_case_company('jable_oscuro', 'full')->>'company_id')::uuid;
  assert (erp.case_continue(e, 0)->>'left')::int = 10, 'en los demás casos, un mes';
end $$;
reset role;

-- 5 (con las estadísticas al día y discos rápidos: con tan pocas facturas y discos lentos, leerlas todas aún sale a cuenta)
analyze erp.invoices;
set random_page_cost = 1.1;
set role authenticated;
do $$ declare e uuid := public.e('corta'); f uuid; p uuid; antes bigint; begin
  select i.id, i.partner_id into f, p from erp.invoices i where i.company_id = e and i.invoice_type = 'sale' and i.due_date > '2026-03-31' order by i.invoice_no limit 1;
  assert f is not null, 'hay una factura sin cobrar';
  select seq_tup_read into antes from pg_stat_xact_all_tables where relid = 'erp.invoices'::regclass;
  perform erp.case_payment(e, 'collection', p, '2026-04-15', f);
  assert (select seq_tup_read from pg_stat_xact_all_tables where relid = 'erp.invoices'::regclass) = antes, 'FAIL: el cobro lee todas las facturas';
end $$;
reset role;
\echo 'FASE 125 OK'
