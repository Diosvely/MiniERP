-- =====================================================================
-- PRUEBAS FASE 124 · Borrados con condición (migración 0140 · v1.0.1)
-- ---------------------------------------------------------------------
-- La API de Supabase rechaza un «delete» o un «update» sin «where» («DELETE requires a WHERE clause»), y el PostgreSQL de las
-- pruebas no: por eso el fallo solo se veía en la web. Aquí se lee el código de todas las funciones:
--   1. el buscador ve los casos malos y no se queja de los buenos;
--   2. ninguna función de erp ni de bi borra o cambia una tabla entera sin condición;
--   3. la caja del día se puede registrar dos veces en la misma transacción, sin mezclar las líneas.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

-- Las sentencias «delete from X» y «update X set» sin «where» de un texto, sin contar los comentarios.
-- «for update», «on conflict do update set» y «before update on» no son sentencias de este tipo: no llevan tabla y «set» detrás.
create or replace function public.sin_condicion(codigo text) returns setof text language sql immutable as $$
  select btrim(regexp_replace(s, '\s+', ' ', 'g'))
  from regexp_split_to_table(regexp_replace(regexp_replace(codigo, '/\*.*?\*/', ' ', 'g'), '--[^\n]*', '', 'g'), ';') t
  cross join lateral (select substring(t from '(?i)\m(?:delete\s+from\s+.*|update\s+(?!set\M)(?:only\s+)?[\w.%"]+(?:\s+(?:as\s+)?(?!set\M)\w+)?\s+set\M.*)$') as s) x
  where s is not null and s !~* '\mwhere\M';
$$;

do $$ declare v text; begin
  assert (select count(*) from public.sin_condicion('begin delete from tmp_a; end')) = 1, 've el borrado sin condición';
  assert (select count(*) from public.sin_condicion(E'delete from tmp_a; -- where true\n')) = 1, 'un where en un comentario no cuenta';
  assert (select count(*) from public.sin_condicion('update erp.a x set b = 1;')) = 1, 've el cambio sin condición';
  assert (select count(*) from public.sin_condicion('delete from tmp_a where true; update erp.a set b = 1 where id = 2;')) = 0, 'con condición, nada';
  assert (select count(*) from public.sin_condicion('insert into a values (1) on conflict (id) do update set b = 1; select 1 from a for update;')) = 0, 'esto no es un cambio sin condición';

  select string_agg(p.oid::regprocedure::text || ' → ' || left(s, 80), E'\n') into v
  from pg_proc p cross join lateral public.sin_condicion(p.prosrc) s
  where p.pronamespace in (select oid from pg_namespace where nspname in ('erp', 'bi'));
  assert v is null, E'FAIL: desde la web fallan (DELETE/UPDATE requires a WHERE clause):\n' || v;
end $$;

-- Dos cajas en la misma transacción: la tabla de trabajo se vacía entre una y otra
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'super@test.local');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare e uuid; r jsonb; begin
  e := (erp.create_case_company('tajinaste_rojo', 'until_closing')->>'company_id')::uuid;
  assert (select count(*) from erp.daily_sales where company_id = e) > 20, 'enero tiene una caja por día';
  assert not exists (select 1 from erp.daily_sales d where d.company_id = e
    and d.total_base <> (select sum(l.base + l.shipping) from erp.daily_sales_lines l where l.daily_sales_id = d.id)), 'cada caja, con sus líneas y no las de otra';
end $$;
reset role;
\echo 'FASE 124 OK'
