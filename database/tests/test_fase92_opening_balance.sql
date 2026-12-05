-- =====================================================================
-- PRUEBAS FASE 92 · El Balance de apertura (migración 0108 · v0.64.2 · ADR 0075)
-- ---------------------------------------------------------------------
-- Pedido por Diosvely (P-13, B1 a B3). Una empresa ficticia:
--   1. B1: el primer año, un borrador del 1 de enero se marca como asiento de apertura (no con el grupo 7, ni otro día,
--      ni dos); se puede desmarcar;
--   2. el Balance de apertura de 2025 es solo esa apertura; el de hoy suma el año;
--   3. se cierra 2025: la apertura de 2026 cuadra con el cierre de 2025 (también en el modelo normal) y el año 2026 ya
--      no admite una apertura a mano;
--   4. la vista de apertura no cambia el Balance de siempre (el ajuste se apaga);
--   5. otro usuario no ve nada ni marca asientos.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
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
create or replace function public.ap(e uuid, y int, code text, col text, model text default 'pymes', d date default null) returns numeric
language sql as $$
  select case col when 'open' then o.amount_opening when 'prev' then o.amount_close_prev else o.amount end
  from erp.fs_opening(e, y, d, false, model) o where o.code = ap.code;
$$;
grant execute on function public.falla(text, text), public.borrador(uuid, date, jsonb), public.ap(uuid, int, text, text, text, date) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$
declare e uuid; a uuid; b uuid;
begin
  insert into erp.companies (name, industry, tax_territory, created_by) values ('Apertura Prácticas SL (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('empresa', e);
  perform erp.create_fiscal_year(e, 2025);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('10000001', 'Capital social'), ('57200001', 'Banco'), ('70500001', 'Prestaciones de servicios'), ('62900001', 'Otros servicios')) as s(no, name);

  -- 1. B1: marcar el asiento de apertura del primer año
  b := public.borrador(e, '2025-01-01', '[["57200001",10000,0],["70500001",0,10000]]');
  assert public.falla(format('select erp.set_entry_opening(%L)', b), 'no groups 6 and 7'), 'sin cuentas de resultados';
  b := public.borrador(e, '2025-01-02', '[["57200001",10000,0],["10000001",0,10000]]');
  assert public.falla(format('select erp.set_entry_opening(%L)', b), 'first day of the fiscal year'), 'el primer día del ejercicio';
  a := public.borrador(e, '2025-01-01', '[["57200001",10000,0],["10000001",0,10000]]');
  perform erp.set_entry_opening(a);
  assert (select entry_type from erp.journal_entries where id = a) = 'opening', 'marcado';
  perform erp.set_entry_opening(a, false);
  assert (select entry_type from erp.journal_entries where id = a) = 'normal', 'y desmarcado';
  perform erp.set_entry_opening(a);
  b := public.borrador(e, '2025-01-01', '[["57200001",1,0],["10000001",0,1]]');
  assert public.falla(format('select erp.set_entry_opening(%L)', b), 'already has an opening entry'), 'solo una apertura';
  perform erp.post_entry(a);
  assert public.falla(format('select erp.set_entry_opening(%L, false)', a), 'Only a draft'), 'contabilizado, ya no se cambia';
  raise notice 'OK  · 1. B1: asiento de apertura marcado a mano el primer año (y sus límites)';

  -- 2. El año 2025
  perform erp.post_entry(public.borrador(e, '2025-03-01', '[["57200001",3000,0],["70500001",0,3000]]'));
  perform erp.post_entry(public.borrador(e, '2025-06-01', '[["62900001",1000,0],["57200001",0,1000]]'));
  assert public.ap(e, 2025, 'ACT', 'open') = 10000, 'apertura 2025: 10.000';
  assert public.ap(e, 2025, 'ACT', 'now') = 12000, 'cierre 2025: 12.000';
  assert public.ap(e, 2025, 'ACT', 'now', 'pymes', '2025-02-01') = 10000, 'a una fecha';
  assert (select opening_entries from erp.fs_opening(e, 2025) limit 1) = 1 and not (select prev_closed from erp.fs_opening(e, 2025) limit 1),
    'una apertura y sin año anterior cerrado';
  raise notice 'OK  · 2. Balance de apertura del primer año y el de hoy';
  delete from erp.journal_lines where entry_id in (select id from erp.journal_entries where company_id = e and status = 'draft');
  delete from erp.journal_entries where company_id = e and status = 'draft';   -- los borradores de las pruebas de B1
end $$;

do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); b uuid; x record;
begin
  -- 3. Cierre de 2025 y apertura de 2026
  perform erp.close_fiscal_year(e, 2025, true);
  perform erp.post_entry(public.borrador(e, '2026-02-01', '[["57200001",500,0],["70500001",0,500]]'));
  assert public.ap(e, 2026, 'ACT', 'open') = 12000 and public.ap(e, 2026, 'ACT', 'prev') = 12000, 'la apertura cuadra con el cierre';
  assert public.ap(e, 2026, 'ACT', 'now') = 12500, 'hoy: 12.500';
  assert public.ap(e, 2026, 'PNP', 'open') = 12000, 'patrimonio neto y pasivo de apertura';
  for x in select * from erp.fs_opening(e, 2026, null, false, 'pymes') loop
    assert x.amount_opening = x.amount_close_prev, 'partida ' || x.code || ': apertura ' || x.amount_opening || ' ≠ cierre ' || x.amount_close_prev;
  end loop;
  for x in select * from erp.fs_opening(e, 2026, null, false, 'normal') loop
    assert x.amount_opening = x.amount_close_prev, 'modelo normal, partida ' || x.code;
  end loop;
  assert (select prev_closed from erp.fs_opening(e, 2026) limit 1), 'el año anterior está cerrado';
  b := public.borrador(e, '2026-01-01', '[["57200001",1,0],["10000001",0,1]]');
  assert public.falla(format('select erp.set_entry_opening(%L)', b), 'comes from closing the previous one'), 'el segundo año la apertura viene del cierre';
  raise notice 'OK  · 3. la apertura de 2026 cuadra con el cierre de 2025 (PYMES y normal)';

  -- 4. El ajuste no se queda puesto
  assert not erp.opening_only(), 'el ajuste se apaga';
  assert (select amount from erp.financial_statement(e, 2026, 'balance') where code = 'ACT') = 12500, 'el Balance de siempre, igual';
  raise notice 'OK  · 4. la vista de apertura no cambia el Balance de siempre';
end $$;

-- 5. Otro usuario
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$
declare e uuid := (select v from public.ctx where k = 'empresa');
begin
  assert coalesce((select sum(abs(amount)) + sum(abs(amount_opening)) from erp.fs_opening(e, 2026)), 0) = 0
     and (select opening_entries from erp.fs_opening(e, 2026) limit 1) = 0, 'no ve nada';
  assert public.falla(format('select erp.set_entry_opening(%L)',
           (select id from erp.journal_entries where company_id = e limit 1)), 'not found'), 'ni marca asientos';
  raise notice 'OK  · 5. otro usuario no ve ni marca nada';
end $$;

reset role;
\echo '✓ fase 92 · El Balance de apertura'
