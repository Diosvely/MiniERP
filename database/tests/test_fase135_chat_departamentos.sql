-- =====================================================================
-- PRUEBAS FASE 135 · El chat lee el resultado por departamentos (migración 0153 · v1.16.0 · ADR 0128)
-- ---------------------------------------------------------------------
--   1. permisos: la interna no se puede llamar y la consulta pide lo mismo que las demás; 2. peticiones mal hechas;
--   3. julio del hotel: las cifras son las del informe USALI, y solo se desvía la comida; 4. por qué: el escandallo;
--   5. el acumulado, un mes sin desviaciones y el inglés; 6. sin hotel o sin presupuesto, se dice; 7. tamaño y no escribe nada.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'dueno@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', 9)
on conflict (user_id) do update set app_role = excluded.app_role, max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
create or replace function public.pide(p_args jsonb, p_company text default 'hotel', p_year int default 2026) returns jsonb language sql stable as $$ select erp.chat_tool(public.e(p_company), p_year, 'real_contra_presupuesto', p_args) $$;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin execute sql; return false;
exception when others then
  if sqlerrm not like '%' || texto || '%' then raise exception 'Error distinto del esperado (%): %', texto, sqlerrm; end if;
  return true;
end $$;
create or replace procedure public.ser(p text) language plpgsql as $$
begin
  if p is null then reset role; perform set_config('request.jwt.claim.sub', '', false); return; end if;
  execute 'set role authenticated'; perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || p, false);
end $$;
grant execute on procedure public.ser(text) to authenticated;

call public.ser('a1');
insert into public.ctx select k, (erp.create_case_company(c, 'full')->>'company_id')::uuid from (values ('hotel', 'cardon_azul'), ('taller', 'taller_atlantico')) t(k, c);
select format('select erp.case_continue(%L, 3)', public.e('hotel')) from generate_series(1, 5) \gexec
do $$ begin perform erp.flash_case_setup(public.e('hotel')); end $$;   -- lo que hace la web al terminar de cargar: el presupuesto y el escandallo

\echo '1. Permisos'
do $$ begin
  assert not has_function_privilege('authenticated', 'erp.chat_departments(uuid,date,boolean,boolean)', 'execute') and not has_function_privilege('anon', 'erp.chat_departments(uuid,date,boolean,boolean)', 'execute'), 'la interna, solo desde chat_tool';
  assert (select p.provolatile = 's' from pg_proc p where p.oid = 'erp.chat_departments(uuid,date,boolean,boolean)'::regprocedure), 'de solo lectura';
end $$;
call public.ser('b1');
do $$ begin assert public.falla('select public.pide(''{}'')', 'chat_denied'), 'la empresa de otro'; end $$;
call public.ser('a1');

\echo '2. Peticiones mal hechas'
do $$ declare q text; begin
  foreach q in array array['{"mes":"julio"}', '{"mes":"2026-13"}', '{"mes":"2026-7"}', '{"mes":"2025-07"}', '{"mes":"2027-01"}', '{"periodo":"trimestre"}'] loop
    assert public.falla(format('select public.pide(%L)', q), 'chat_bad_args'), q;
  end loop;
end $$;

\echo '3. Julio: las cifras del informe USALI'
do $$ declare r jsonb := public.pide('{"mes":"2026-07"}'); s jsonb := erp.usali_statement(public.e('hotel'), '2026-07-01'); x jsonb; begin
  assert public.pide('{}') = r, 'sin mes, el que abre la pantalla: ' || (public.pide('{}')->>'mes');
  assert r->>'pantalla' = 'hotel_usali/2026-07' and r->>'fuente' = 'Informe USALI, 07/2026', r::text;
  assert not exists (select (y#>>'{values,m}')::numeric, (y#>>'{values,mb}')::numeric from jsonb_array_elements(s->'rows') y where (y#>>'{values,m}')::numeric <> 0 or (y#>>'{values,mb}')::numeric <> 0
    except select (f->>'real')::numeric, (f->>'presupuesto')::numeric from jsonb_array_elements(r->'filas') f), 'todas las líneas del informe';
  assert not exists (select 1 from jsonb_array_elements(r->'filas') f where (f->>'diferencia')::numeric <> (f->>'real')::numeric - (f->>'presupuesto')::numeric), 'la diferencia';
  assert jsonb_array_length(r->'indicadores') = 10 and not exists (select (y#>>'{values,m}')::numeric, (y#>>'{values,mb}')::numeric from jsonb_array_elements(s->'kpis') y
    except select (f->>'real')::numeric, (f->>'presupuesto')::numeric from jsonb_array_elements(r->'indicadores') f), 'los indicadores';
  -- la única desviación del caso en julio es la comida: ni falta ni sobra
  assert r->'departamentos_que_se_desvian' = '["Alimentos y bebidas"]' and jsonb_array_length(r->'desviaciones') = 1 and r->>'nota' ~ 'desvían: 1\..*no hay más', r::text;
  x := r#>'{desviaciones,0}';
  assert x->>'cuenta' = '60000001' and (x->>'real')::numeric = 48423.95 and (x->>'presupuesto')::numeric = 40353.29 and (x->>'efecto_en_el_resultado')::numeric = -8070.66, x::text;
  select f into x from jsonb_array_elements(r->'indicadores') f where f->>'indicador' = 'Coste de comida y bebida';
  assert x->>'va' = 'peor' and (x->>'real')::numeric = 36, 'más coste es peor: ' || x::text;
end $$;

\echo '4. Por qué: cantidad o precio'
do $$ declare x jsonb := public.pide('{"mes":"2026-07"}')#>'{por_que_la_comida,0}'; begin
  assert (x->>'de_mas')::numeric = 5980 and (x->>'por_cantidad')::numeric + (x->>'por_precio')::numeric = 5980 and (x->>'por_precio')::numeric = 657.80, x::text;
  assert (select sum((i->>'de_mas')::numeric) from jsonb_array_elements(x->'ingredientes') i) = 5980 and x#>>'{ingredientes,0,nombre}' = 'Carne y pescado', 'del que más pesa al que menos';
  assert (x->>'resto_que_el_escandallo_no_explica')::numeric = 2090.66, 'y lo que no explica: 8.070,66 - 5.980,00';
end $$;

\echo '5. El acumulado, un mes sin desviaciones y el inglés'
do $$ declare r jsonb; s jsonb := erp.usali_statement(public.e('hotel'), '2026-07-01'); begin
  r := public.pide('{"mes":"2026-07","periodo":"acumulado"}');
  assert (select (f->>'real')::numeric from jsonb_array_elements(r->'filas') f where f->>'linea' like 'GOP%') = (select (y#>>'{values,ytd}')::numeric from jsonb_array_elements(s->'rows') y where y->>'code' = 'gop') and r->>'fuente' ~ 'de enero a 07/2026', r::text;
  assert not r ? 'por_que_la_comida', 'el escandallo es de un mes';
  r := public.pide('{"mes":"2026-03"}');
  assert r->'departamentos_que_se_desvian' = '[]' and r->'desviaciones' = '[]' and r->>'nota' = 'Nada se desvía del presupuesto.', 'el céntimo del redondeo no es una desviación: ' || r::text;
  r := public.pide('{"mes":"2026-07","idioma":"en"}');
  assert r->'departamentos_que_se_desvian' = '["Food and beverage"]' and r#>>'{por_que_la_comida,0,ingredientes,0,nombre}' = 'Meat and fish' and r->>'nota' ~ 'no more deviations', r::text;
end $$;

\echo '6. Sin hotel o sin presupuesto'
do $$ declare r jsonb; begin
  r := public.pide('{}', 'taller');
  assert (r->>'sin_datos')::boolean and r->>'motivo' ~ 'solo existe para los hoteles', r::text;
end $$;
call public.ser(null);
begin;
delete from erp.budget_models where company_id = public.e('hotel');
call public.ser('a1');
do $$ declare r jsonb := public.pide('{"mes":"2026-07"}'); begin
  assert r->>'nota' ~ 'No hay presupuesto' and not r ? 'desviaciones' and not r ? 'departamentos_que_se_desvian' and not (r->'filas'->0) ? 'presupuesto' and (r->'filas'->0) ? 'real', r::text;
end $$;
call public.ser(null);
rollback;
call public.ser('a1');

\echo '7. Tamaño'
do $$ declare m int; p text; i text; r jsonb; begin
  for m in 1..12 loop foreach p in array array['mes', 'acumulado'] loop foreach i in array array['es', 'en'] loop
    r := public.pide(jsonb_build_object('mes', format('2026-%s', lpad(m::text, 2, '0')), 'periodo', p, 'idioma', i));
    assert length(r::text) <= 6000 and not r ? 'truncated', format('%s %s: %s', m, p, length(r::text));
  end loop; end loop; end loop;
end $$;
\echo 'FASE 135 OK'
