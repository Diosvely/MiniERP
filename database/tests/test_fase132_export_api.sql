-- =====================================================================
-- PRUEBAS FASE 132 · API pública de exportación (migración 0148 · v1.12.0 · ADR 0123)
-- ---------------------------------------------------------------------
--   1. quién llama: sin sesión, nada; una sesión que no es la pasarela, not_gateway; las tablas y las funciones internas, para nadie;
--   2. la clave: inexistente, revocada o caducada; 3. entidad y empresa fuera de los permisos, no demo o temporal;
--   4. el contrato: las columnas de cada fila son las del contrato, en su orden; 5. las páginas suman lo mismo que la vista, y el cursor;
--   6. la carga incremental; 7. el registro de borrados; 8. el cuadre con el balance de sumas y saldos;
--   9. las fotos y las versiones de una sola empresa dan lo mismo que las vistas de Power BI; 10. parámetros;
--  11. el límite por minuto; 12. la clave en claro no se guarda; 13. la lista no enseña la huella; 14. la limpieza y el tope del registro.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'dueno@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'temporal@test.local'),
  ('00000000-0000-0000-0000-0000000000c1', 'pasarela@test.local'), ('00000000-0000-0000-0000-0000000000d1', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 9)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
create table public.clave (k text primary key, v text);
create table public.filas (tanda text, n int, r json);
grant all on public.ctx, public.clave, public.filas to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
create or replace function public.c(k text) returns text language sql stable as $$ select c.v from public.clave c where c.k = $1 $$;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin execute sql; return false;
exception when others then
  if sqlerrm not like '%' || texto || '%' then raise exception 'Error distinto del esperado (%): %', texto, sqlerrm; end if;
  return true;
end $$;
-- ponerse en la piel de alguien (null: el SQL Editor)
create or replace procedure public.ser(p text) language plpgsql as $$
begin
  if p is null then reset role; perform set_config('request.jwt.claim.sub', '', false); return; end if;
  execute 'set role authenticated';
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || p, false);
end $$;
grant execute on procedure public.ser(text) to authenticated;
-- un asiento de dos apuntes, registrado
create or replace function public.asiento(p_company uuid, p_date date, p_amount numeric) returns uuid language plpgsql as $$
declare a uuid;
begin
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (p_company, (select id from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date), p_date, 'Prueba de exportación') returning id into a;
  insert into erp.journal_lines (entry_id, gl_account_id, debit) values (a, (select id from erp.gl_accounts where company_id = p_company and account_no = '62300001'), p_amount);
  insert into erp.journal_lines (entry_id, gl_account_id, credit) values (a, (select id from erp.gl_accounts where company_id = p_company and account_no = '57200001'), p_amount);
  perform erp.post_entry(a);
  return a;
end $$;
grant execute on function public.asiento(uuid, date, numeric) to authenticated;
-- recorre todas las páginas de una entidad y guarda sus filas; devuelve cuántas páginas
create or replace function public.recorrer(p_tanda text, p_key text, p_entity text, p_company uuid, p_year int, p_limit int, p_since timestamptz default null) returns int language plpgsql as $$
declare j json; cur text; pag int := 0;
begin
  loop
    j := erp.export_page(p_key, p_entity, p_company, p_year, cur, p_limit, p_since);
    if j->>'error' is not null then raise exception '% %: %', p_tanda, p_entity, j->>'error'; end if;
    pag := pag + 1;
    if (j->>'count')::int <> json_array_length(j->'rows') then raise exception 'count no es el número de filas'; end if;
    insert into public.filas select p_tanda, pag * 10000 + n, x from json_array_elements(j->'rows') with ordinality u(x, n);
    cur := j->>'next_cursor';
    exit when cur is null;
    if pag > 5000 then raise exception 'el cursor no avanza'; end if;
  end loop;
  return pag;
end $$;
grant execute on function public.recorrer(text, text, text, uuid, int, int, timestamptz) to authenticated;

-- D: demo · N: no demo · T: temporal · B: otra demo, que se borrará
call public.ser('a1');
do $$ begin
  insert into public.ctx values ('D', (erp.create_case_company('taller_atlantico', 'full')->>'company_id')::uuid);
  insert into public.ctx values ('N', (erp.create_case_company('taller_atlantico', 'until_closing')->>'company_id')::uuid);
  insert into public.ctx values ('B', (erp.create_case_company('taller_atlantico', 'until_closing')->>'company_id')::uuid);
end $$;
call public.ser('b1');
do $$ begin insert into public.ctx select 'T', r.company_id from erp.import_start('Importada', 8, 'mainland', 'services', 'sage', 'diario.csv') r; end $$;
call public.ser(null);
update erp.companies set is_demo = true where id in (public.e('D'), public.e('B'));

do $$ declare todas text[] := (select array_agg(entity) from erp.export_contract); begin
  insert into erp.api_gateways (user_id, label) values ('00000000-0000-0000-0000-0000000000c1', 'Prueba');
  insert into public.clave values ('todo', erp.export_key_create('Todo', todas)), ('una', erp.export_key_create('Una empresa', array['dim_empresa', 'fact_apuntes'], array[public.e('D')])),
    ('revocada', erp.export_key_create('Revocada', todas)), ('caducada', erp.export_key_create('Caducada', todas)), ('lenta', erp.export_key_create('Lenta', array['dim_empresa']));
  perform erp.export_key_revoke(substr(public.c('revocada'), 6, 8));
  update erp.export_keys set expires_at = now() - interval '1 second' where label = 'Caducada';
  update erp.export_keys set rate_per_minute = 100000 where label in ('Todo', 'Una empresa');
  update erp.export_keys set rate_per_minute = 3 where label = 'Lenta';
  assert (select bool_and(v ~ '^merp_[0-9a-f]{8}_[A-Za-z0-9_-]{32}$') and count(distinct v) = 5 from public.clave), 'la forma de la clave';
  -- lo que no se puede crear
  assert public.falla('select erp.export_key_create(''x'', array[''companies''])', 'Not in the export contract') and public.falla('select erp.export_key_create(''x'', ''{}'')', 'at least one entity')
    and public.falla('select erp.export_key_create('' '', array[''dim_empresa''])', 'label') and public.falla('select erp.export_key_create(''x'', array[''dim_empresa''], null, 0)', 'days')
    and public.falla('select erp.export_key_create(''x'', array[''dim_empresa''], ''{}'')', 'at least one company')
    and public.falla(format('select erp.export_key_create(''x'', array[''dim_empresa''], array[%L]::uuid[])', public.e('N')), 'Not a demo company')
    and public.falla(format('select erp.export_key_create(''x'', array[''dim_empresa''], array[%L]::uuid[])', public.e('T')), 'Not a demo company')
    and public.falla('select erp.export_key_revoke(''00000000'')', 'no active key'), 'lo que no se puede crear';
end $$;

-- ---------- 1. Quién llama ----------
do $$ declare v text; begin
  -- nada para anon, y para una sesión solo las cuatro puertas
  select string_agg(p.oid::regprocedure::text, ', ') into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('erp', 'bi') and has_function_privilege('anon', p.oid, 'execute');
  assert v is null, 'anon ejecuta: ' || v;
  select string_agg(p.proname, ',' order by p.proname) into v from pg_proc p where p.pronamespace = 'erp'::regnamespace and p.proname like any (array['export\_%', 'tg\_export\_%'])
    and has_function_privilege('authenticated', p.oid, 'execute');
  assert v = 'export_catalog,export_control,export_page,export_tombstones_page', 'una sesión ejecuta: ' || v;
  select string_agg(r.rol || ' ' || t.x, ', ') into v from (values ('anon'), ('authenticated'), ('powerbi_reader')) r(rol)
  cross join (values ('erp.api_gateways'), ('erp.export_keys'), ('erp.export_contract'), ('erp.export_tombstones'), ('erp.export_log'), ('erp.v_export_apuntes')) t(x)
  where has_table_privilege(r.rol, t.x, 'select, insert, update, delete');
  assert v is null, 'permisos de más: ' || v;
  assert (select bool_and(c.relrowsecurity) from pg_class c where c.oid in ('erp.api_gateways'::regclass, 'erp.export_keys'::regclass, 'erp.export_contract'::regclass, 'erp.export_tombstones'::regclass, 'erp.export_log'::regclass))
    and not exists (select 1 from pg_policies where schemaname = 'erp' and tablename in ('api_gateways', 'export_keys', 'export_contract', 'export_tombstones', 'export_log')), 'con RLS y sin políticas';
end $$;
call public.ser('d1');
do $$ begin   -- otra sesión, aunque traiga una clave buena
  assert erp.export_catalog(public.c('todo'))->>'error' = 'not_gateway' and erp.export_page(public.c('todo'), 'dim_empresa')->>'error' = 'not_gateway'
    and erp.export_tombstones_page(public.c('todo'), now())->>'error' = 'not_gateway' and erp.export_control(public.c('todo'), public.e('D'), 2026)->>'error' = 'not_gateway', 'no es la pasarela';
  assert public.falla('select erp.export_key_create(''x'', array[''dim_empresa''])', 'permission denied') and public.falla('select * from erp.export_keys_list()', 'permission denied')
    and public.falla('select * from erp.export_authorize(''x'', ''page'')', 'permission denied') and public.falla('select * from erp.export_log', 'permission denied'), 'ni lo de dentro ni lo de administrar';
end $$;
call public.ser(null);
do $$ begin
  assert (select count(*) = 4 and bool_and(key_id is null and company_id is null and entity is null) from erp.export_log where status = 'not_gateway'), 'queda apuntado, sin guardar lo que mandó';
end $$;

-- ---------- 2 y 3. La clave, la entidad y la empresa ----------
call public.ser('c1');
do $$ declare falsa text := overlay(public.c('todo') placing 'AAAA' from length(public.c('todo')) - 3); begin
  assert erp.export_page(falsa, 'dim_empresa')->>'error' = 'invalid_key' and erp.export_page('x', 'dim_empresa')->>'error' = 'invalid_key' and erp.export_page(null, 'dim_empresa')->>'error' = 'invalid_key', 'no existe';
  assert erp.export_page(public.c('revocada'), 'dim_empresa')->>'error' = 'invalid_key' and erp.export_catalog(public.c('caducada'))->>'error' = 'invalid_key', 'revocada o caducada';
  assert erp.export_page(public.c('una'), 'dim_cuenta', public.e('D'))->>'error' = 'entity_denied', 'entidad sin permiso';
  assert erp.export_page(public.c('todo'), 'companies')->>'error' = 'unknown_entity' and erp.export_page(public.c('todo'), null)->>'error' = 'unknown_entity', 'entidad que no está en el contrato';
  assert erp.export_page(public.c('una'), 'fact_apuntes', public.e('B'))->>'error' = 'company_denied', 'otra demo, fuera de la clave';
  assert erp.export_page(public.c('todo'), 'fact_apuntes', public.e('N'))->>'error' = 'company_denied' and erp.export_page(public.c('todo'), 'fact_apuntes', public.e('T'))->>'error' = 'company_denied'
    and erp.export_page(public.c('todo'), 'fact_apuntes', gen_random_uuid())->>'error' = 'company_denied' and erp.export_control(public.c('todo'), public.e('N'), 2026)->>'error' = 'company_denied', 'ni la que no es demo, ni la temporal, ni la que no existe';
  assert erp.export_control(public.c('una'), public.e('D'), 2026)->>'error' = 'entity_denied', 'los totales piden permiso sobre control_estados';
  assert (select count(*) from json_array_elements(erp.export_page(public.c('una'), 'dim_empresa')->'rows') x where x->>'empresa_id' = public.e('D')::text) = 1
    and (erp.export_page(public.c('una'), 'dim_empresa')->>'count')::int = 1 and (erp.export_page(public.c('todo'), 'dim_empresa')->>'count')::int = 2, 'cada clave, sus empresas; la temporal y la que no es demo, nunca';
  assert (select array_agg(x->>'entity') from json_array_elements(erp.export_catalog(public.c('una'))->'rows') x) = array['dim_empresa', 'fact_apuntes'], 'el catálogo de la clave';
end $$;
call public.ser(null);
do $$ begin
  assert (select count(*) from erp.export_log l join erp.export_keys k on k.id = l.key_id where l.status = 'invalid_key' and k.label in ('Revocada', 'Caducada')) = 2
    and (select count(*) from erp.export_log where status = 'invalid_key' and key_id is null) = 3, 'las claves malas quedan apuntadas';
  assert (select count(*) from erp.export_log where status = 'company_denied') = 5 and (select count(*) from erp.export_log where status = 'entity_denied') = 2 and (select count(*) from erp.export_log where status = 'unknown_entity') = 2, 'y los permisos';
  -- una empresa de la clave que deja de ser demo ya no se lee
  update erp.companies set is_demo = false where id = public.e('D');
end $$;
call public.ser('c1');
do $$ begin
  assert erp.export_page(public.c('una'), 'fact_apuntes', public.e('D'))->>'error' = 'company_denied' and (erp.export_page(public.c('una'), 'dim_empresa')->>'count')::int = 0, 'dejó de ser demo';
end $$;
call public.ser(null);
update erp.companies set is_demo = true where id = public.e('D');
delete from erp.export_tombstones where true;

-- ---------- 4 y 9. El contrato y las fotos: cada entidad, entera, igual que su vista y que la de Power BI ----------
do $$ declare c record; v text; begin
  assert (select count(*) from erp.export_contract) = 13, 'trece entidades';
  for c in select * from erp.export_contract loop
    select string_agg(x, ', ') into v from unnest(c.columns) x where not exists (select 1 from pg_attribute a where a.attrelid = c.source_view::regclass and a.attname = x and a.attnum > 0 and not a.attisdropped);
    assert v is null, c.entity || ': no están en la vista: ' || v;
    -- y al revés: una columna nueva en la vista no sale sola, pero hay que decidir si entra en el contrato
    select string_agg(a.attname, ', ') into v from pg_attribute a where a.attrelid = c.source_view::regclass and a.attnum > 0 and not a.attisdropped and a.attname <> all (c.columns);
    assert v is null, c.entity || ': la vista tiene columnas que no están en el contrato: ' || v;
  end loop;
end $$;
create table public.contrato as select * from erp.export_contract;
grant select on public.contrato to authenticated;
call public.ser('c1');
set statement_timeout = '8s';
do $$ declare c record; begin
  for c in select * from public.contrato order by sort loop
    perform public.recorrer(c.entity, public.c('todo'), c.entity, case when c.scope like 'empresa%' and c.scope <> 'empresas' then public.e('D') end, case when c.scope = 'empresa_ejercicio' then 2026 end, 250);
  end loop;
end $$;
set statement_timeout = 0;
call public.ser(null);
do $$ declare c record; v text; n int; m int; cond text; bi_view text; begin
  for c in select * from erp.export_contract order by sort loop
    select count(*), count(*) filter (where (select array_agg(k) from json_object_keys(f.r) k) is distinct from c.columns) into n, m from public.filas f where f.tanda = c.entity;
    assert n > 0 or c.entity = 'control_saldos_reves', c.entity || ' sin filas';
    assert m = 0, c.entity || ': las columnas no son las del contrato, en su orden';
    assert n = (select count(distinct (select jsonb_agg(f.r->>k) from unnest(c.key_columns) k)) from public.filas f where f.tanda = c.entity), c.entity || ': la clave del cursor se repite';
    -- fila a fila, lo exportado es la vista filtrada
    cond := case c.scope when 'empresa' then format('where empresa_id = %L', public.e('D')) when 'empresa_ejercicio' then format('where empresa_id = %L and ejercicio = 2026', public.e('D')) else '' end;
    bi_view := case when c.entity = 'fact_apuntes' then 'bi.fact_apuntes' else c.source_view end;
    execute format('with a as (select (r::jsonb - ''registrado_en'') as j from public.filas where tanda = %L), b as (select to_jsonb(v) as j from %s v %s)
                    select (select count(*) from (select j from a except all select j from b) x) + (select count(*) from (select j from b except all select j from a) x)', c.entity, bi_view, cond) into n;
    assert n = 0, format('%s: %s filas distintas de la vista de Power BI', c.entity, n);
  end loop;
end $$;
-- las versiones de una sola empresa dan lo mismo que las vistas, en las dos demo y en todos sus ejercicios
do $$ declare c record; n int; begin
  -- v1.12.1 · fact_saldos_mes leía la vista entera, y /control se pasaba de los 8 segundos en Supabase
  assert not exists (select 1 from erp.export_contract where scope = 'empresa_ejercicio' and source_function is null), 'lo que va por empresa y ejercicio se calcula solo para esa empresa';
  assert (select prosrc from pg_proc where oid = 'erp.export_control(text, uuid, int)'::regprocedure) !~ 'bi\.(fact_saldos_mes|fact_flujos|control_)', '/control no lee las vistas que calculan todas las demo';
  for c in select * from erp.export_contract where source_function is not null loop
    execute format('with a as (select to_jsonb(x) as j from bi.dim_ejercicio f cross join lateral %s(f.empresa_id, f.ejercicio) x), b as (select to_jsonb(v) as j from %s v)
                    select (select count(*) from (select j from a except all select j from b) x) + (select count(*) from (select j from b except all select j from a) x)', c.source_function, c.source_view) into n;
    assert n = 0, format('%s: %s filas distintas', c.source_function, n);
    execute format('select count(*) from %s(%L, 2026)', c.source_function, public.e('N')) into n;
    assert n = 0, c.source_function || ' no enseña una empresa que no es demo';
  end loop;
end $$;

-- ---------- 5. Páginas de dos en dos, y el cursor ----------
call public.ser('c1');
do $$ declare p int; j json; cur text; otro text; begin
  p := public.recorrer('de2', public.c('todo'), 'fact_apuntes', public.e('D'), null, 2);
  assert p = ceil((select count(*) from public.filas where tanda = 'de2') / 2.0), 'tantas páginas como tocan: ' || p;
  j := erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), null, null, 2);
  cur := j->>'next_cursor';
  assert cur ~ '^[A-Za-z0-9_-]+$', 'se puede poner en una dirección';
  otro := overlay(cur placing 'zz' from 12);
  assert erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), null, otro, 2)->>'error' = 'bad_cursor' and erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), null, 'x', 2)->>'error' = 'bad_cursor'
    and erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), null, '', 2)->>'error' = 'bad_cursor', 'manipulado';
  assert erp.export_page(public.c('todo'), 'fact_apuntes', public.e('B'), null, cur, 2)->>'error' = 'bad_cursor' and erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), 2026, cur, 2)->>'error' = 'bad_cursor'
    and erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), null, cur, 2, '2020-01-01')->>'error' = 'bad_cursor' and erp.export_page(public.c('todo'), 'dim_cuenta', public.e('D'), null, cur, 2)->>'error' = 'bad_cursor', 'de otra consulta';
  assert erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), null, cur, 7)->>'error' is null, 'el tamaño de la página sí se puede cambiar';
end $$;
call public.ser(null);
do $$ begin
  assert (select (count(*), count(distinct r->>'apunte_id'), sum((r->>'debe')::numeric), sum((r->>'haber')::numeric))::text from public.filas where tanda = 'de2')
       = (select (count(*), count(*), sum(debe), sum(haber))::text from bi.fact_apuntes where empresa_id = public.e('D')), 'ninguna repetida, ninguna perdida, el mismo debe y haber';
  -- un cursor con la huella buena y valores que no son del tipo, o sin una de las columnas
  insert into public.clave select 'c1', erp.export_cursor('fact_apuntes|1|' || public.e('D') || '|-|-', '{"registrado_en": "ayer no", "apunte_id": "x"}');
  insert into public.clave select 'c2', erp.export_cursor('fact_apuntes|1|' || public.e('D') || '|-|-', '{"apunte_id": "00000000-0000-0000-0000-000000000000"}');
end $$;
call public.ser('c1');
do $$ begin
  assert erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), null, public.c('c1'))->>'error' = 'bad_cursor' and erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), null, public.c('c2'))->>'error' = 'bad_cursor', 'valores malos';
end $$;

-- ---------- 8. El cuadre (antes de tocar los apuntes) ----------
do $$ declare j json; begin
  j := erp.export_control(public.c('todo'), public.e('D'), 2026);
  assert (j#>>'{apuntes,diferencia}')::numeric = 0 and (j#>>'{apuntes,debe}')::numeric > 0, 'debe = haber';
  assert (select (count(*), sum((r->>'debe')::numeric), sum((r->>'haber')::numeric))::text from public.filas where tanda = 'fact_apuntes' and r->>'ejercicio' = '2026')
       = ((j#>>'{apuntes,filas}')::bigint, (j#>>'{apuntes,debe}')::numeric, (j#>>'{apuntes,haber}')::numeric)::text, 'las páginas suman el control: ' || j::text;
  assert (j#>>'{filas,fact_saldos_mes}')::int = (select count(*) from public.filas where tanda = 'fact_saldos_mes') and (j#>>'{filas,fact_flujos}')::int = (select count(*) from public.filas where tanda = 'fact_flujos')
    and (j#>>'{filas,control_estados}')::int = (select count(*) from public.filas where tanda = 'control_estados'), 'el número de filas';
  assert json_array_length(j->'estados') = 12 and (select bool_and((x->>'activo')::numeric = (x->>'patrimonio_neto_y_pasivo')::numeric) from json_array_elements(j->'estados') x), 'doce meses, y el balance cuadra en todos';
  -- v1.14.0 (AF-158) · los apuntes de cada mes y los dos estados de flujos, para que lo descargado se compare también ahí
  assert (select count(*) = 12 and sum((x->>'filas')::int) = (j#>>'{apuntes,filas}')::int and bool_and((x->>'diferencia')::numeric = 0) from json_array_elements(j->'apuntes_mes') x), 'doce meses de apuntes, y cada uno cuadra';
  assert not exists (select 1 from json_array_elements(j->'apuntes_mes') x where ((x->>'debe')::numeric, (x->>'haber')::numeric) is distinct from
    (select (sum((r->>'debe')::numeric), sum((r->>'haber')::numeric)) from public.filas where tanda = 'fact_apuntes' and r->>'ejercicio' = '2026' and left(r->>'fecha', 7) = left(x->>'fin_mes', 7))), 'los apuntes de cada mes';
  assert (select array_agg(distinct x->>'estado' order by x->>'estado') from json_array_elements(j->'flujos') x) = array['efe_directo', 'efe_indirecto']
    and (select json_agg(json_build_object('estado', r->>'estado', 'clave_linea', r->>'clave_linea', 'importe', (r->>'importe')::numeric) order by r->>'estado', r->>'clave_linea')::text from public.filas where tanda = 'control_estados' and r->>'estado' like 'efe%')
      = (select json_agg(json_build_object('estado', x->>'estado', 'clave_linea', x->>'clave_linea', 'importe', (x->>'importe')::numeric) order by x->>'estado', x->>'clave_linea')::text from json_array_elements(j->'flujos') x), 'los flujos';
  assert erp.export_control(public.c('todo'), public.e('D'), null)->>'error' = 'bad_params' and erp.export_control(public.c('todo'), null, 2026)->>'error' = 'bad_params', 'empresa y ejercicio, los dos';
  insert into public.filas values ('control', 1, j);
end $$;
call public.ser('a1');
do $$ declare j json := (select r from public.filas where tanda = 'control'); u json := j->'estados'->11; begin
  -- el balance de sumas y saldos no cuenta el asiento de cierre (dejaría todo a cero); los apuntes exportados, sí
  assert (select (sum(b.total_debit), sum(b.total_credit))::text from erp.trial_balance(public.e('D'), 2026) b)
       = (select (sum((r->>'debe')::numeric), sum((r->>'haber')::numeric))::text from public.filas where tanda = 'fact_apuntes' and r->>'ejercicio' = '2026' and r->>'tipo_asiento' <> 'closing')
     and (select count(*) from public.filas where tanda = 'fact_apuntes' and r->>'tipo_asiento' = 'closing') > 0, 'el balance de sumas y saldos';
  assert (u->>'activo')::numeric = (select amount from erp.financial_statement(public.e('D'), 2026, 'balance') where code = 'ACT')
     and (u->>'resultado')::numeric = (select amount from erp.financial_statement(public.e('D'), 2026, 'pyg') where code = 'PD'), 'y lo que enseñan el Balance y la PyG';
end $$;

-- ---------- 6. La carga incremental ----------
insert into public.clave values ('marca', clock_timestamp()::text);
do $$ begin insert into public.ctx values ('nuevo', public.asiento(public.e('D'), '2027-12-16', 50)); end $$;
call public.ser('c1');
do $$ declare j json; begin
  j := erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), null, null, 1000, public.c('marca')::timestamptz);
  assert (j->>'count')::int = 2 and (select bool_and(x->>'asiento_id' = public.e('nuevo')::text) from json_array_elements(j->'rows') x), 'solo el asiento nuevo: ' || j::text;
  assert (erp.export_page(public.c('todo'), 'fact_apuntes', public.e('D'), 2026, null, 1000, public.c('marca')::timestamptz)->>'count')::int = 0, 'que es de 2027';
  assert j->>'generated_at' ~ '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z$' and (j->>'generated_at')::timestamptz = now(), 'la marca para la próxima vez';
end $$;
-- un asiento registrado no se puede cambiar: por eso basta con el momento del registro
call public.ser(null);
do $$ begin
  assert public.falla(format('update erp.journal_entries set description = ''x'' where id = %L', public.e('nuevo')), 'cannot be changed') and public.falla(format('update erp.journal_lines set debit = 60 where entry_id = %L and debit > 0', public.e('nuevo')), 'cannot be changed'), 'inmutable';
  assert not exists (select 1 from erp.journal_entries where status = 'posted' and posted_at is null), 'todos con su momento';
end $$;

-- ---------- 7. El registro de borrados ----------
call public.ser('a1');
do $$ begin
  insert into public.ctx values ('n_nuevo', public.asiento(public.e('N'), '2026-12-16', 50));
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description) values (public.e('D'), (select id from erp.fiscal_years where company_id = public.e('D') and year = 2027), '2027-12-17', 'Borrador');
end $$;
call public.ser(null);
do $$ begin
  perform set_config('erp.deleting_company', 'on', true);
  delete from erp.journal_entries where id in (public.e('nuevo'), public.e('n_nuevo'));
  delete from erp.journal_entries where company_id = public.e('D') and status = 'draft';
  perform set_config('erp.deleting_company', 'off', true);
  assert (select array_agg((entity, company_id, record_id)::text) from erp.export_tombstones) = array[('fact_apuntes'::text, public.e('D'), public.e('nuevo'))::text], 'el de la demo; ni el de la que no lo es ni el borrador';
  update erp.companies set is_demo = false where id = public.e('D');
  assert (select count(*) from erp.export_tombstones where entity = 'empresa' and company_id = public.e('D') and record_id = public.e('D')) = 1, 'deja de ser demo';
  update erp.companies set name = name || ' ' where id = public.e('D'); update erp.companies set is_demo = false where id = public.e('D'); update erp.companies set is_demo = true where id = public.e('D');
  assert (select count(*) from erp.export_tombstones where entity = 'empresa') = 1, 'solo una vez, y volver a publicarla no añade nada';
end $$;
-- la dueña borra una demo, por tandas: cada asiento y la empresa
insert into public.clave select 'asientos_B', count(*)::text from erp.journal_entries where company_id = public.e('B') and status = 'posted';
do $$ begin while erp.purge_company_step(public.e('B'), 40) > 0 loop null; end loop; end $$;
do $$ begin
  assert not exists (select 1 from erp.companies where id = public.e('B'));
  assert (select count(*) from erp.export_tombstones where entity = 'fact_apuntes' and company_id = public.e('B')) = public.c('asientos_B')::int and (select count(*) from erp.export_tombstones where entity = 'empresa' and company_id = public.e('B')) = 1, 'todo lo borrado queda apuntado';
end $$;
call public.ser('c1');
do $$ declare j json; cur text; n int := 0; total int := public.c('asientos_B')::int + 3; begin
  loop
    j := erp.export_tombstones_page(public.c('todo'), public.c('marca')::timestamptz, cur, 10);
    assert j->>'error' is null, j::text;
    n := n + (j->>'count')::int; cur := j->>'next_cursor'; exit when cur is null;
  end loop;
  assert n = total, format('todas las páginas: %s de %s', n, total);
  assert (erp.export_tombstones_page(public.c('una'), public.c('marca')::timestamptz)->>'count')::int = 2, 'una clave, sus empresas: el asiento y la empresa D';
  assert (erp.export_tombstones_page(public.c('lenta'), public.c('marca')::timestamptz)->>'count')::int = 2, 'sin permiso sobre los apuntes, solo las empresas';
  assert (erp.export_tombstones_page(public.c('todo'), now() + interval '1 minute')->>'count')::int = 0 and erp.export_tombstones_page(public.c('todo'), null)->>'error' = 'bad_params'
    and erp.export_tombstones_page(public.c('todo'), now() - interval '401 days')->>'error' = 'bad_params' and erp.export_tombstones_page(public.c('todo'), now(), 'x')->>'error' = 'bad_cursor'
    and erp.export_tombstones_page(public.c('todo'), now(), null, 0)->>'error' = 'bad_limit', 'parámetros de los borrados';
end $$;

-- ---------- 10. Parámetros ----------
do $$ declare k text := public.c('todo'); d uuid := public.e('D'); begin
  assert erp.export_page(k, 'dim_empresa', null, null, null, 0)->>'error' = 'bad_limit' and erp.export_page(k, 'dim_empresa', null, null, null, 5001)->>'error' = 'bad_limit'
    and erp.export_page(k, 'dim_empresa', null, null, null, null)->>'error' = 'bad_limit' and erp.export_page(k, 'dim_empresa', null, null, null, 5000)->>'error' is null, 'de 1 a 5.000';
  assert erp.export_page(k, 'dim_fecha', d)->>'error' = 'bad_params' and erp.export_page(k, 'dim_cuenta')->>'error' = 'bad_params' and erp.export_page(k, 'dim_cuenta', d, 2026)->>'error' = 'bad_params'
    and erp.export_page(k, 'fact_saldos_mes', d)->>'error' = 'bad_params' and erp.export_page(k, 'fact_saldos_mes', null, 2026)->>'error' = 'bad_params' and erp.export_page(k, 'dim_ejercicio', null, 2026)->>'error' = 'bad_params'
    and erp.export_page(k, 'dim_fecha', null, 2026)->>'error' = 'bad_params', 'falta o sobra la empresa o el ejercicio';
  assert erp.export_page(k, 'dim_cuenta', d, null, null, 10, now())->>'error' = 'bad_params', 'modified_since en una foto';
  assert (erp.export_page(k, 'dim_ejercicio', d)->>'count')::int = 2 and (erp.export_page(k, 'fact_apuntes', d, 2027)->>'count')::int > 0, 'la empresa como filtro, y los apuntes de un ejercicio';
end $$;

-- ---------- 11. El límite por minuto ----------
do $$ begin   -- «lenta» ya lleva una llamada (la de los borrados)
  assert erp.export_page(public.c('lenta'), 'dim_empresa')->>'error' is null and erp.export_page(public.c('lenta'), 'dim_empresa')->>'error' is null, 'tres caben';
  assert erp.export_page(public.c('lenta'), 'dim_empresa')->>'error' = 'rate_limited' and erp.export_catalog(public.c('lenta'))->>'error' = 'rate_limited', 'la cuarta, no';
end $$;
call public.ser(null);
update erp.export_log set called_at = called_at - interval '61 seconds' where key_id = (select id from erp.export_keys where label = 'Lenta');
call public.ser('c1');
do $$ begin assert erp.export_page(public.c('lenta'), 'dim_empresa')->>'error' is null, 'al minuto siguiente, sí'; end $$;
call public.ser(null);

-- ---------- 12 y 13. La clave en claro no está en ningún sitio, y la lista no enseña la huella ----------
do $$ declare t text; n int; begin
  foreach t in array array['export_keys', 'export_log', 'export_tombstones', 'api_gateways', 'export_contract'] loop
    execute format('select count(*) from erp.%I x, public.clave c where c.v like ''merp%%'' and (strpos(x::text, c.v) > 0 or strpos(x::text, substr(c.v, 15)) > 0)', t) into n;
    assert n = 0, 'la clave en claro está en ' || t;
  end loop;
  assert not exists (select 1 from erp.export_keys_list() l, erp.export_keys k where strpos(l::text, encode(k.key_hash, 'hex')) > 0), 'sin la huella';
  assert (select string_agg(l.label || ' ' || l.status, ', ' order by l.label) from erp.export_keys_list() l) = 'Caducada expired, Lenta active, Revocada revoked, Todo active, Una empresa active', 'el estado de cada una';
  assert (select l.calls_30_days > 0 and l.last_used_at is not null from erp.export_keys_list() l where l.label = 'Todo') and (select l.last_used_at is null from erp.export_keys_list() l where l.label = 'Revocada'), 'el uso';
end $$;

-- ---------- 14. El registro no se puede inundar, y se limpia ----------
call public.ser('d1');
do $$ begin for i in 1 .. 100 loop perform erp.export_catalog('x'); end loop; end $$;
call public.ser(null);
do $$ begin
  assert (select count(*) from erp.export_log where key_id is null) <= 60, 'como mucho 60 líneas sin clave por minuto';
  insert into erp.export_tombstones (entity, company_id, record_id, deleted_at) values ('empresa', public.e('D'), public.e('D'), now() - interval '401 days');
  insert into erp.export_log (endpoint, status, called_at) values ('page', 'ok', now() - interval '401 days');
  assert erp.export_cleanup() = 2 and erp.export_cleanup() = 0, 'lo de más de 400 días';
end $$;
\echo 'FASE 132 OK'
