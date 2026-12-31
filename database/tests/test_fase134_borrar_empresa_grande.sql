-- =====================================================================
-- PRUEBAS FASE 134 · Borrar una empresa importada grande sin pasar el tope de tiempo (migración 0152 · v1.15.1)
-- ---------------------------------------------------------------------
-- La base de Supabase es más lenta que la de las pruebas: aquí cada asiento y cada cuenta tardan 4 ms en borrarse, y cada
-- llamada tiene un tope de 4,5 s. Con 1.500 asientos, 900 clientes y 4.500 apuntes importados:
--   1. la primera llamada no lo borra todo, pero avanza y no pasa del tope;
--   2. repitiendo, como hace la web, la empresa desaparece entera;
--   3. la empresa de al lado no se toca.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'importa@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 9)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- Dos empresas iguales, como las deja una importación (se escriben directas, sin los avisos: aquí solo importa borrarlas)
create or replace function public.importada(p_name text) returns uuid language plpgsql as $$
declare e uuid; b uuid; fy uuid; begin
  insert into erp.companies (name, industry, tax_territory, created_by) values (p_name, 'services', 'mainland', auth.uid()) returning id into e;
  perform erp.create_fiscal_year(e, 2026);
  select id into fy from erp.fiscal_years where company_id = e;
  perform set_config('session_replication_role', 'replica', true);
  insert into erp.import_batches (company_id, source, status) values (e, 'template', 'posted') returning id into b;
  insert into erp.gl_accounts (company_id, account_no, name, account_type, template_account, account_category)
  select e, (43000000 + g)::text, 'Cliente ' || g || ' (ficticio)', 'posting', c.template_account, c.account_category
  from generate_series(1, 900) g, (select * from erp.gl_accounts where company_id = e and account_no = '430') c;
  insert into erp.business_partners (company_id, partner_type, name, gl_account_id)
  select e, 'customer', name, id from erp.gl_accounts where company_id = e and account_no like '430_____';
  insert into erp.journal_entries (company_id, fiscal_year_id, entry_no, posting_date, description, status, import_batch_id)
  select e, fy, g, date '2026-01-01' + g % 360, 'Importado', 'posted', b from generate_series(1, 1500) g;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, partner_id, debit, credit)
  select j.id, e, l, p.gl_account_id, p.id, case l when 1 then 10 else 0 end, case l when 1 then 0 else 5 end
  from erp.journal_entries j cross join generate_series(1, 3) l
  join erp.business_partners p on p.company_id = e and p.name = 'Cliente ' || 1 + (j.entry_no * 7 + l) % 900 || ' (ficticio)' where j.company_id = e;
  insert into erp.import_lines (batch_id, company_id, row_no, entry_date, entry_ref, account_no, debit)
  select b, e, g, '2026-01-01', g::text, '43000001', 1 from generate_series(1, 4500) g;
  -- Los impuestos guardan su cuenta: hay que quitarlos antes que las cuentas
  insert into erp.tax_setup (company_id, tax_code, input_account_id)
  select e, (select code from erp.tax_codes order by code limit 1), id from erp.gl_accounts where company_id = e and account_no = '43000001';
  perform set_config('session_replication_role', 'origin', true);
  return e;
end $$;
insert into public.ctx select 'borrar', public.importada('Importada Uno (ficticia)');
insert into public.ctx select 'otra', public.importada('Importada Dos (ficticia)');
do $$ begin
  assert (select count(*) from erp.journal_lines where company_id = public.e('borrar')) = 4500, 'la empresa de prueba tiene sus apuntes';
end $$;

create or replace function public.lento() returns trigger language plpgsql as $$ begin perform pg_sleep(0.004); return old; end $$;
create trigger zz_lento before delete on erp.journal_entries for each row execute function public.lento();
create trigger zz_lento before delete on erp.gl_accounts for each row execute function public.lento();

set role authenticated;
set statement_timeout = '4500ms';

-- 1
select erp.delete_company_step(public.e('borrar')) as quedan \gset
select :quedan between 1 and 1499 as avanza \gset
\if :avanza
\else
  \echo 'FAIL: la primera llamada debe borrar una parte' :quedan
  select 1 / 0;
\endif

-- 2 (la web llama hasta recibir 0; aquí, 12 veces como mucho)
select format('select erp.delete_company_step(%L) where exists (select 1 from erp.companies where id = %L)', public.e('borrar'), public.e('borrar'))
from generate_series(1, 12) \gexec
reset statement_timeout;
reset role;

-- 2 y 3
do $$ declare e uuid := public.e('borrar'); o uuid := public.e('otra'); begin
  assert not exists (select 1 from erp.companies where id = e), 'FAIL: la empresa sigue ahí';
  assert not exists (select 1 from erp.journal_entries where company_id = e) and not exists (select 1 from erp.journal_lines where company_id = e)
     and not exists (select 1 from erp.gl_accounts where company_id = e) and not exists (select 1 from erp.business_partners where company_id = e)
     and not exists (select 1 from erp.import_lines where company_id = e) and not exists (select 1 from erp.import_batches where company_id = e), 'FAIL: quedan datos suyos';
  assert (select count(*) from erp.journal_entries where company_id = o) = 1500 and (select count(*) from erp.journal_lines where company_id = o) = 4500
     and (select count(*) from erp.business_partners where company_id = o) = 900 and (select count(*) from erp.import_lines where company_id = o) = 4500
     and (select count(*) from erp.tax_setup where company_id = o) > 0, 'FAIL: la otra empresa ha cambiado';
end $$;
\echo 'FASE 134 OK'
