-- =====================================================================
-- PRUEBAS FASE 137 · La ontología, completa (migración 0155 · v1.21.0 · ADR 0131)
-- ---------------------------------------------------------------------
--   1. todo concepto y toda comprobación tienen norma o la marca de «sin norma», nunca las dos cosas ni ninguna;
--   2. ningún enlace apunta a algo que no existe; las operaciones y su concepto comparten norma; 3. otras palabras para buscar;
--   4. una empresa de Canarias no recibe normas del IVA, y una de la Península no recibe las del IGIC;
--   5. solo lectura y con permisos; 6. Lopi no lee nada de esto; 7. regresión: un concepto sin norma ni marca se detecta.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'dueno@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', 9)
on conflict (user_id) do update set app_role = excluded.app_role, max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
-- Conceptos y comprobaciones que no llegan a una norma ni dicen que no la tienen (o dicen las dos cosas)
create or replace function public.sin_resolver() returns text language sql stable as $$
  select string_agg(x, ', ') from (
    select c.key from erp.concepts c where c.no_norm = exists (select 1 from erp.concept_sources s where s.concept = c.key)
    union all
    select a.code from erp.audit_checks a where a.no_norm = (cardinality(a.sources) > 0)) t(x) $$;

\echo '1. Todo tiene norma o marca'
do $$ begin
  assert public.sin_resolver() is null, 'sin resolver: ' || public.sin_resolver();
  assert (select count(*) from erp.concepts) = 82 and (select count(*) from erp.sources) = 24, '82 conceptos y 24 fuentes (23 hasta la 0156)';
  assert (select count(*) from erp.concepts where no_norm) = 26, '18 de los de antes y 8 de los nuevos, sin norma';
  assert (select count(*) from erp.concepts where pending) = 12, 'los 12 nuevos, pendientes de validar';
  assert (select count(*) from erp.audit_checks where no_norm) = 6, 'seis controles internos';
end $$;

\echo '2. Los enlaces'
do $$ declare v text; begin
  select string_agg(a.code || ' → ' || k, ', ') into v from erp.audit_checks a, unnest(a.sources) k where not exists (select 1 from erp.sources s where s.key = k);
  assert v is null, 'fuentes que no existen: ' || v;
  select string_agg(o.key, ', ') into v from erp.operations o
  where not exists (select 1 from erp.concept_sources l where l.concept = o.concept and l.source = any (o.sources));
  assert v is null, 'operaciones cuya norma no está en su concepto: ' || v;
  select string_agg(key, ', ') into v from erp.sources where official_update > checked;
  assert v is null, 'el texto oficial cambió después de comprobarlo: ' || v;
  assert not exists (select 1 from erp.sources where issuer = 'BOE' and official_update is null and key <> 'cotizacion2026'), 'cada ley, con la fecha de su texto';
end $$;

\echo '3. Otras palabras'
do $$ begin
  assert (select array_agg(key) from erp.operations where 'abogado' = any (aliases)) = '{professional_invoice}', 'abogado → factura de un profesional';
  assert (select array_agg(key) from erp.concepts where 'retencion' = any (aliases)) = '{withholding}', 'retencion, sin tilde → retención';
  assert not exists (select 1 from (select unnest(aliases) a from erp.concepts union all select unnest(aliases) from erp.operations) t where a !~ '^[a-z0-9 -]+$'), 'en minúsculas y sin tildes';
end $$;

\echo '4. Cada territorio, lo suyo'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare x uuid; r record; begin
  for r in select * from (values ('canarias', 'canary_islands'), ('peninsula', 'mainland')) t(k, territorio) loop
    insert into erp.companies (name, industry, tax_territory, created_by) values ('Empresa de ' || r.k || ' (ficticia)', 'services', r.territorio, auth.uid()) returning id into x;
    insert into public.ctx values (r.k, x);
  end loop;
end $$;
do $$ declare c text; begin
  for c in select key from erp.concepts loop
    assert not exists (select 1 from erp.concept_norms(c, public.e('canarias')) n where n.tax = 'VAT'), 'Canarias recibe IVA: ' || c;
    assert not exists (select 1 from erp.concept_norms(c, public.e('peninsula')) n where n.tax = 'IGIC'), 'la Península recibe IGIC: ' || c;
  end loop;
  assert (select array_agg(source || ' ' || ref) from erp.concept_norms('prorata', public.e('canarias'))) = '{"ley20_1991 Arts. 35 a 39: regla de prorrata"}', 'prorrata en Canarias';
  assert (select array_agg(source) from erp.concept_norms('prorata', public.e('peninsula'))) = '{liva}', 'prorrata en la Península';
  assert (select array_agg(source) from erp.concept_norms('prorata')) = '{liva,ley20_1991}', 'sin empresa, las dos';
  assert (select count(*) from erp.concept_norms('balance', public.e('canarias'))) = 2, 'las que valen en los dos sitios salen siempre';
  assert (select ref from erp.concept_norms('entry')) = (select ref from erp.sources where key = 'pgc'), 'sin artículo propio, la referencia de la fuente';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false) \gset
do $$ begin assert (select count(*) from erp.concept_norms('prorata', public.e('canarias'))) = 0, 'la empresa de otro no dice su territorio'; end $$;

\echo '5. Solo lectura'
do $$ begin
  begin update erp.concept_sources set ref = 'x' where concept = 'vat'; assert false, 'no se escribe'; exception when insufficient_privilege then null; end;
  begin delete from erp.concept_sources where concept = 'vat'; assert false, 'no se borra'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  assert not has_table_privilege('anon', 'erp.concept_sources', 'select') and not has_function_privilege('anon', 'erp.concept_norms(text,uuid)', 'execute'), 'sin sesión, nada';
  assert (select relrowsecurity from pg_class where oid = 'erp.concept_sources'::regclass), 'con RLS';
  assert (select provolatile = 's' and not prosecdef from pg_proc where oid = 'erp.concept_norms(text,uuid)'::regprocedure), 'no escribe y usa los permisos de quien pregunta';
end $$;

\echo '6. Lopi no lo lee (hasta la v1.22.0): su examen no cambia'
do $$ declare v text; begin
  select string_agg(p.proname, ', ') into v from pg_proc p
  where p.pronamespace = 'erp'::regnamespace and p.proname like 'chat\_%' and p.prosrc ~ 'erp\.(concepts|concept_sources|concept_norms|sources|operations|audit_checks|run_audit_checks)\M';
  assert v is null, 'estas consultas de Lopi leen la ontología: ' || v;
end $$;

\echo '7. Regresión'
do $$ begin
  delete from erp.concept_sources where concept = 'journal';
  assert public.sin_resolver() = 'journal', 'un concepto sin norma ni marca se detecta';
  raise exception 'deshacer' using errcode = 'P0001';
exception when sqlstate 'P0001' then null;
end $$;
do $$ begin assert public.sin_resolver() is null, 'la regresión no deja rastro'; end $$;

\echo '✔ FASE 137 OK · la ontología, completa'
