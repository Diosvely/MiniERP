-- =====================================================================
-- PRUEBAS FASE 133 · «Pregúntale a tu empresa» (migración 0151 · v1.14.0 · ADR 0126)
-- ---------------------------------------------------------------------
--   1. quién puede: sin permiso de lectura o sin la IA, chat_denied; sin sesión no se puede ejecutar; la función es STABLE;
--   2. consultas que no existen y datos mal puestos; 3. las cifras son las de las pantallas; 4. el mayor y su recorte;
--   5. buscar asientos: igual que la lista de asientos, y «%» es una letra más; 6. la ficha de una cuenta, sin importes;
--   7. el flash de la fábrica; 8. ejercicio cerrado; 9. el tamaño y lo que trae siempre; 10. no escribe nada.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'dueno@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'otro@test.local'), ('00000000-0000-0000-0000-0000000000c1', 'lector@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', 9)
on conflict (user_id) do update set app_role = excluded.app_role, max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
create table public.antes (k text primary key, n bigint);
grant all on public.ctx, public.antes to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin execute sql; return false;
exception when others then
  if sqlerrm not like '%' || texto || '%' then raise exception 'Error distinto del esperado (%): %', texto, sqlerrm; end if;
  return true;
end $$;
-- ¿falla esta petición sobre el hotel de 2026 con este error?
create or replace function public.mal(p_tool text, p_args jsonb, p_error text default 'chat_bad_args') returns boolean language sql as $$
  select public.falla(format('select erp.chat_tool(%L, 2026, %L, %L)', public.e('hotel'), p_tool, p_args), p_error);
$$;
create or replace procedure public.ser(p text) language plpgsql as $$
begin
  if p is null then reset role; perform set_config('request.jwt.claim.sub', '', false); return; end if;
  execute 'set role authenticated'; perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || p, false);
end $$;
grant execute on procedure public.ser(text) to authenticated;

call public.ser('a1');
insert into public.ctx select k, (erp.create_case_company(c, 'full')->>'company_id')::uuid
from (values ('hotel', 'cardon_azul'), ('salsas', 'salsas_laurisilva'), ('taller', 'taller_atlantico')) t(k, c);
select format('select erp.case_continue(%L, 3)', c.v) from public.ctx c, generate_series(1, 5) where c.k <> 'taller' order by c.k \gexec
select erp.flash_case_setup(public.e('salsas')) \g /dev/null
do $$ begin perform erp.grant_company_access(public.e('hotel'), 'lector@test.local', 'viewer'); end $$;
call public.ser(null);
insert into public.antes select 'asientos', count(*) from erp.journal_entries union all select 'apuntes', count(*) from erp.journal_lines;

\echo '1. Quién puede'
do $$ begin
  assert (select p.provolatile = 's' and p.prosecdef and 'search_path=erp, public' = any (p.proconfig) from pg_proc p where p.oid = 'erp.chat_tool(uuid,int,text,jsonb)'::regprocedure), 'de solo lectura y con la ruta fijada';
  assert has_function_privilege('authenticated', 'erp.chat_tool(uuid,int,text,jsonb)', 'execute') and not has_function_privilege('anon', 'erp.chat_tool(uuid,int,text,jsonb)', 'execute')
    and not exists (select 1 from pg_proc p, aclexplode(p.proacl) x where p.oid = 'erp.chat_tool(uuid,int,text,jsonb)'::regprocedure and x.grantee = 0), 'solo con sesión';
end $$;
call public.ser('b1');
do $$ begin
  assert public.mal('saldo_cuenta', '{"cuenta":"572"}', 'chat_denied') and public.mal('contexto', '{}', 'chat_denied'), 'la empresa de otro';
  assert public.mal('no_existe', '{}', 'chat_denied'), 'sin permiso no se dice ni qué consultas hay';
  assert public.falla('select erp.chat_tool(null, 2026, ''ratios'')', 'chat_denied'), 'sin empresa';
end $$;
call public.ser('c1');
do $$ begin
  assert erp.can_read(public.e('hotel')) and not erp.ai_allowed(public.e('hotel')), 'el lector lee, pero no tiene la IA';
  assert public.mal('ratios', '{}', 'chat_denied'), 'sin la IA, tampoco';
end $$;

\echo '2. Peticiones mal hechas'
call public.ser('a1');
do $$ declare h uuid := public.e('hotel'); begin
  assert public.mal('borrar_todo', '{}', 'chat_unknown_tool') and public.falla(format('select erp.chat_tool(%L, 2026, null)', h), 'chat_unknown_tool'), 'consulta que no existe';
  assert public.mal('saldo_cuenta', '{"cuenta":"57a"}') and public.mal('saldo_cuenta', '{}') and public.mal('saldo_cuenta', '{"cuenta":"12345678901"}') and public.mal('saldo_cuenta', '{"cuenta":"5%"}'), 'la cuenta, solo cifras';
  assert public.mal('explicar_cuenta', '{"cuenta":"57"}') and public.mal('explicar_cuenta', '{"cuenta":"999"}'), 'la ficha, de una cuenta que exista';
  assert public.mal('saldo_cuenta', '{"cuenta":"572","fecha":"2025-12-31"}') and public.mal('mayor_cuenta', '{"cuenta":"572","hasta":"2027-01-01"}'), 'fechas de otro año';
  assert public.mal('saldo_cuenta', '{"cuenta":"572","fecha":"2026-02-30"}') and public.mal('saldo_cuenta', '{"cuenta":"572","fecha":"ayer"}') and public.mal('mayor_cuenta', '{"cuenta":"572","desde":"2026-05-01","hasta":"2026-04-01"}'), 'fechas imposibles';
  assert public.mal('mayor_cuenta', '{"cuenta":"572","limite":500}') and public.mal('mayor_cuenta', '{"cuenta":"572","limite":0}') and public.mal('mayor_cuenta', '{"cuenta":"572","limite":-1}')
    and public.mal('buscar_asientos', '{"texto":"pago","limite":21}') and public.mal('buscar_asientos', '{"texto":"pago","limite":"99999999999999"}'), 'límites';
  assert public.mal('buscar_asientos', '{"texto":"a"}') and public.mal('buscar_asientos', '{"texto":" a "}') and public.mal('buscar_asientos', jsonb_build_object('texto', repeat('a', 61))), 'textos cortos y largos';
  assert public.mal('estado_financiero', '{"tipo":"efe"}') and public.mal('estado_financiero', '{}'), 'solo balance y pyg';
  assert public.mal('ratios', '[1]') and public.mal('ratios', '"x"'), 'los datos, en un objeto';
  assert public.falla(format('select erp.chat_tool(%L, 1999, ''ratios'')', h), 'chat_bad_args') and public.falla(format('select erp.chat_tool(%L, null, ''ratios'')', h), 'chat_bad_args'), 'un ejercicio que no existe';
end $$;

\echo '3. Las cifras son las de las pantallas'
do $$ declare h uuid := public.e('hotel'); r jsonb; d date; q text; x numeric; begin
  foreach d in array array[date '2026-03-31', date '2026-12-31'] loop
    foreach q in array array['572', '4', '700', '7', '100'] loop
      r := erp.chat_tool(h, 2026, 'saldo_cuenta', jsonb_build_object('cuenta', q, 'fecha', d));
      select coalesce(sum(t.debit_balance - t.credit_balance), 0) into x from erp.trial_balance(h, 2026, null, d) t where t.account_no like q || '%';
      assert (r->>'saldo')::numeric = abs(x) and r->>'lado' = case when x > 0 then 'deudor' when x < 0 then 'acreedor' else 'cero' end, format('saldo de %s a %s: %s / %s', q, d, r, x);
    end loop;
  end loop;
  r := erp.chat_tool(h, 2026, 'saldo_cuenta', '{"cuenta":"572"}');
  assert (r->>'saldo')::numeric > 0 and r->>'lado' = 'deudor' and r->>'pantalla' like 'reports/mayor/572%/2026', r::text;
  r := erp.chat_tool(h, 2026, 'saldo_cuenta', '{"cuenta":"999"}');
  assert (r->>'saldo')::numeric = 0 and r->>'nota' ~ 'no existe', 'una cuenta que no existe, se dice: ' || r::text;
  r := erp.chat_tool(h, 2026, 'saldo_cuenta', '{"cuenta":"430","fecha":"2026-01-01"}');
  assert (r->>'saldo')::numeric = 0 and r->>'nota' ~ 'no tiene movimientos', 'y una sin movimientos, también: ' || r::text;

  foreach q in array array['balance', 'pyg'] loop
    r := erp.chat_tool(h, 2026, 'estado_financiero', jsonb_build_object('tipo', q));
    assert jsonb_array_length(r->'filas') > 8 and not r ? 'truncated', r::text;
    assert not exists (select f.label, f.amount from erp.financial_statement(h, 2026, q) f where f.amount <> 0 except select y->>'linea', (y->>'importe')::numeric from jsonb_array_elements(r->'filas') y), 'faltan líneas: ' || q;
    assert not exists (select y->>'linea', (y->>'importe')::numeric from jsonb_array_elements(r->'filas') y except select f.label, f.amount from erp.financial_statement(h, 2026, q) f), 'sobran líneas: ' || q;
    assert not (r->'filas'->0) ? 'anterior' and r ? 'nota', 'el hotel no tiene año anterior, y se dice';
  end loop;
  r := erp.chat_tool(public.e('salsas'), 2027, 'estado_financiero', '{"tipo":"balance"}');
  assert (r->>'ejercicio_anterior')::int = 2026 and not exists (select f.label, f.amount, f.amount_prev from erp.financial_statement(public.e('salsas'), 2027, 'balance') f where f.amount <> 0 or f.amount_prev <> 0
    except select y->>'linea', (y->>'importe')::numeric, (y->>'anterior')::numeric from jsonb_array_elements(r->'filas') y), 'con el año anterior: ' || r::text;

  r := erp.chat_tool(h, 2026, 'ratios');
  assert not r ? 'truncated' and not exists (select f.label, case f.unit when 'pct' then round(f.value * 100, 1) when 'days' then round(f.value) else round(f.value, 2) end from erp.financial_ratios(h, 2026) f except select y->>'ratio', (y->>'valor')::numeric from jsonb_array_elements(r->'filas') y), 'los ratios: ' || r::text;
  r := erp.chat_tool(h, 2026, 'ratios', '{"idioma":"en"}');
  assert r::text like '%Current ratio%', 'en inglés';
end $$;

\echo '4. El mayor'
do $$ declare h uuid := public.e('hotel'); r jsonb; q text; n int; x numeric; begin
  select g.account_no into q from erp.gl_accounts g where g.company_id = h and g.account_no like '572%' and g.account_type = 'posting' order by 1 limit 1;
  select count(*) into n from erp.general_ledger(h, 2026, q);
  assert n > 30, 'el banco del hotel tiene más de 30 movimientos';
  r := erp.chat_tool(h, 2026, 'mayor_cuenta', jsonb_build_object('cuenta', q));
  assert jsonb_array_length(r->'filas') = 30 and (r->>'truncated')::boolean and (r->>'movimientos')::int = n, 'recortado a 30: ' || r::text;
  select l.running_balance into x from erp.general_ledger(h, 2026, q) with ordinality l(d, e, doc, c, de, ha, running_balance, o) order by l.o desc limit 1;
  assert (r->>'saldo_final')::numeric = x, 'el saldo final del mayor';
  -- un tramo: saldo inicial + debe - haber = saldo final
  r := erp.chat_tool(h, 2026, 'mayor_cuenta', jsonb_build_object('cuenta', q, 'desde', '2026-03-01', 'hasta', '2026-03-31', 'limite', 5));
  assert (r->>'saldo_inicial')::numeric + (r->>'debe')::numeric - (r->>'haber')::numeric = (r->>'saldo_final')::numeric and jsonb_array_length(r->'filas') = 5, r::text;
  assert (r->>'movimientos')::int = (select count(*) from erp.general_ledger(h, 2026, q, '2026-03-31') l where l.posting_date >= '2026-03-01')
    and (r->>'saldo_inicial')::numeric = (select sum(l.debit - l.credit) from erp.general_ledger(h, 2026, q, '2026-02-28') l), 'el tramo: ' || r::text;
end $$;

\echo '5. Buscar asientos'
do $$ declare h uuid := public.e('hotel'); r jsonb; n int; begin
  r := erp.chat_tool(h, 2026, 'buscar_asientos', '{"texto":"NOMINA"}');
  select count(*) into n from erp.entries_list(h, '2026-01-01', '2026-12-31', 100000) l where l.status = 'posted' and l.description || ' ' || coalesce(l.document_no, '') ilike '%nómina%';
  assert n > 20 and (r->>'encontrados')::int = n and jsonb_array_length(r->'filas') = 20 and (r->>'truncated')::boolean, format('sin tildes ni mayúsculas: %s / %s', n, r);
  assert not exists (select (y->>'asiento')::int, y->>'concepto', (y->>'importe')::numeric from jsonb_array_elements(r->'filas') y
    except select l.entry_no, l.description, l.total_debit from erp.entries_list(h, '2026-01-01', '2026-12-31', 100000) l), 'lo mismo que la lista de asientos';
  assert (erp.chat_tool(h, 2026, 'buscar_asientos', '{"texto":"%%"}')->>'encontrados')::int = 0 and (erp.chat_tool(h, 2026, 'buscar_asientos', '{"texto":"__"}')->>'encontrados')::int = 0
    and (erp.chat_tool(h, 2026, 'buscar_asientos', '{"texto":"\\%"}')->>'encontrados')::int = 0, '«%» no trae todo';
  assert not exists (select 1 from jsonb_array_elements(erp.chat_tool(h, 2026, 'buscar_asientos', '{"texto":"pago","desde":"2026-02-01","hasta":"2026-02-28"}')->'filas') y where (y->>'fecha') not like '2026-02-%'), 'el tramo de fechas';
end $$;

\echo '6. La ficha de una cuenta'
do $$ declare r jsonb; begin
  r := erp.chat_tool(public.e('hotel'), 2026, 'explicar_cuenta', '{"cuenta":"572"}');
  assert r->>'nombre' ~ 'Bancos' and r ? 'para_que_sirve' and r->>'subgrupo' ~ 'Tesorería' and r->'en_las_cuentas_anuales'->>0 ~ 'Efectivo' and r->>'pantalla' = 'pgc/572', r::text;
  assert not r ?| array['saldo', 'debe', 'haber', 'filas'], 'sin importes';
  assert r->>'validacion' = 'pendiente de validar', 'las fichas están sin validar, y se dice';
  assert not exists (select 1 from erp.pgc_cards k, lateral erp.chat_tool(public.e('hotel'), 2026, 'explicar_cuenta', jsonb_build_object('cuenta', k.code)) c where c::text ~ 'NRV'), 'sin números de norma';
end $$;

\echo '7. El flash'
do $$ declare s uuid := public.e('salsas'); r jsonb; m jsonb; begin
  r := erp.chat_tool(s, 2027, 'flash_del_dia', '{"fecha":"2027-03-15"}');
  select y into m from jsonb_array_elements(r->'filas') y where y->>'medida' = 'Cajas de Mojo rojo';
  assert (m->>'avance')::numeric = 94.44 and (m->>'necesario_al_dia')::numeric = 104.55 and m->>'semaforo' = 'ámbar' and (m->'causas'->0->>'euros')::numeric = -600, r::text;
  assert erp.chat_tool(s, 2027, 'flash_del_dia')->>'fecha' = '2027-03-15', 'sin fecha, el día del caso';
  r := erp.chat_tool(public.e('taller'), 2026, 'flash_del_dia', '{"fecha":"2026-06-15"}');
  assert (r->>'sin_datos')::boolean and r ? 'motivo' and r ? 'fuente', 'sin plan se dice, no falla: ' || r::text;
end $$;

\echo '8. Un ejercicio cerrado'
do $$ declare t uuid := public.e('taller'); r jsonb; begin
  assert exists (select 1 from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id where e.company_id = t and y.year = 2026 and e.entry_type = 'closing_pl'), 'el taller cierra 2026';
  r := erp.chat_tool(t, 2026, 'saldo_cuenta', '{"cuenta":"7"}');
  assert (r->>'saldo')::numeric = 0 and r->>'nota' ~ 'regularizado', 'el cero de los ingresos tras el cierre se explica: ' || r::text;
  r := erp.chat_tool(t, 2026, 'mayor_cuenta', '{"cuenta":"572"}');
  assert (r->>'saldo_final')::numeric = 0 and r->>'nota' ~ 'cierre', 'y el del mayor: ' || r::text;
  assert (erp.chat_tool(t, 2026, 'saldo_cuenta', '{"cuenta":"572"}')->>'saldo')::numeric > 0, 'sumas y saldos, sin el asiento de cierre';
end $$;

\echo '9. El tamaño y lo que trae siempre'
do $$ declare r jsonb; v record; begin
  for v in select c.k, c.v as id, t.tool, t.args from public.ctx c, (values ('explicar_cuenta', '{"cuenta":"430"}'), ('saldo_cuenta', '{"cuenta":"4"}'), ('saldo_cuenta', '{"cuenta":"6"}'), ('mayor_cuenta', '{"cuenta":"572"}'),
      ('estado_financiero', '{"tipo":"balance"}'), ('estado_financiero', '{"tipo":"pyg"}'), ('ratios', '{}'), ('flash_del_dia', '{"fecha":"2026-07-15"}'), ('buscar_asientos', '{"texto":"de"}')) t(tool, args) loop
    r := erp.chat_tool(v.id, 2026, v.tool, v.args::jsonb);
    assert length(r::text) <= 6000 and coalesce(jsonb_array_length(r->'filas'), 0) <= 40, format('%s %s: %s caracteres', v.k, v.tool, length(r::text));
    assert length(r->>'fuente') between 5 and 80 and r->>'pantalla' ~ '^(pgc|reports|balance|pyg|ratios|today|entries)(/[0-9a-z/-]+)?$', format('%s %s: %s · %s', v.k, v.tool, r->>'fuente', r->>'pantalla');
  end loop;
  r := erp.chat_tool(public.e('hotel'), 2026, 'contexto');
  assert r->>'impuesto' = 'IGIC' and r->>'empresa' ~ 'ficticio' and jsonb_array_length(r->'ejercicios') = 1 and r->>'dia_flash' = '2026-07-15', r::text;
end $$;

\echo '10. No escribe nada'
call public.ser(null);
do $$ begin
  assert (select n from public.antes where k = 'asientos') = (select count(*) from erp.journal_entries) and (select n from public.antes where k = 'apuntes') = (select count(*) from erp.journal_lines), 'los asientos, como estaban';
end $$;
\echo 'FASE 133 OK'
