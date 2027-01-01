-- =====================================================================
-- PRUEBAS FASE 139 · Las fichas del PGC (migración 0157 · v1.21.2 · ADR 0133)
-- ---------------------------------------------------------------------
-- Lo esperado sale de la norma (PGC, quinta parte y normas 10.ª, 13.ª y 14.ª; Ley 20/1991, art. 18; LSC, art. 4.1), no del código:
--   1. una provisión nunca acaba en una cuenta de otra cosa, ni en una cambiada de nombre que usa otro tipo;
--   2. lo que recibe Lopi de cada ficha corregida; 3. la 4309 y la 4109, con ficha propia, y de dónde sale la de una subcuenta;
--   4. los ejemplos: la 606 dice lo que se paga y la 436, qué es la cuota; 5. el Glosario.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null);
create or replace function public.nueva(p_nombre text, p_cuentas text[] default '{}') returns uuid language plpgsql as $$
declare x uuid; begin
  insert into erp.companies (name, industry, tax_territory, created_by) values (p_nombre || ' (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into x;
  perform erp.create_fiscal_year(x, 2026);
  perform erp.create_posting_account(x, '67800001', 'Gastos excepcionales');
  perform erp.create_posting_account(x, split_part(c, ':', 1), split_part(c, ':', 2)) from unnest(p_cuentas) c;
  return x;
end $$;
create or replace function public.dota(p_empresa uuid, p_tipo text) returns text language plpgsql as $$
declare p uuid; begin
  select provision_id into p from erp.create_provision(jsonb_build_object('company_id', p_empresa, 'kind', p_tipo, 'term', 'short', 'description', 'Prueba (ficticia)',
    'amount', 100, 'provision_date', '2026-06-30', 'expense_account_no', '67800001'));
  return (select g.account_no || ' · ' || h.account_no from erp.provisions v join erp.gl_accounts g on g.id = v.provision_account_id join erp.gl_accounts h on h.id = v.excess_account_id where v.id = p);
end $$;
grant execute on all functions in schema public to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

\echo '1. Cada provisión, en una cuenta suya'
do $$ declare x uuid; v text; begin
  x := public.nueva('Ocupada', array['52920001:Provisión a corto plazo para impuestos', '52920002:Fianzas de un cliente', '79520001:Exceso de provisión para impuestos', '79520002:Otro ingreso']);
  v := public.dota(x, 'liabilities');
  assert v = '52920003 · 79520003', 'la …2 es de otra cosa: ' || v;
  assert public.dota(x, 'liabilities') = v, 'la segunda provisión, en la misma cuenta';
  -- la cuenta de impuestos, con otro nombre, sigue siendo de impuestos
  x := public.nueva('Renombrada');
  assert public.dota(x, 'taxes') = '52910001 · 79510001', 'impuestos';
  update erp.gl_accounts set name = 'Mis impuestos' where company_id = x and account_no = '52910001';
  assert public.dota(x, 'taxes') = '52910001 · 79510001', 'cambiar el nombre no cambia la cuenta';
  x := public.nueva('Sin nada');
  assert public.dota(x, 'liabilities') = '52920001 · 79520001', 'una empresa nueva, como siempre';
end $$;
reset role;
do $$ declare x uuid; begin   -- una provisión de impuestos anterior a la v1.21.1, en la 5292, con la cuenta cambiada de nombre
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', true);
  x := public.nueva('Antigua', array['52920001:Impuestos de 2025', '79520001:Sobrante de impuestos']);
  insert into erp.provisions (company_id, code, kind, term, description, provision_account_id, expense_account_id, excess_account_id)
  select x, 'PRV-0001', 'taxes', 'short', 'Acta (ficticia)', a.id, b.id, c.id from erp.gl_accounts a, erp.gl_accounts b, erp.gl_accounts c
  where a.company_id = x and a.account_no = '52920001' and b.company_id = x and b.account_no = '67800001' and c.company_id = x and c.account_no = '79520001';
  assert public.dota(x, 'liabilities') = '52920002 · 79520002', 'un litigio no se mezcla con impuestos';
  assert not has_function_privilege('authenticated', 'erp.provision_subaccount(uuid,text,text)', 'execute'), 'crear cuentas, solo desde el módulo';
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
\echo '2. Lo que recibe Lopi'
do $$ declare x uuid := (select id from erp.companies where name like 'Sin nada%'); r record; v jsonb; begin
  for r in select * from (values
    ('430', 'al_debe', 'se entrega el bien o se presta el servicio', 'emitir la factura'), ('430', 'ojo', 'nace al cobrar ese anticipo', 'nace con la factura'),
    ('407', 'ojo', 'el impuesto nace al pagarlo', 'si así lo dice'), ('438', 'ojo', 'nace al cobrarlo', 'nace con la factura'), ('477', 'al_haber', 'prestación del servicio', 'emitir facturas'),
    ('4751', 'ojo', 'hasta que lo ingresas', 'siempre al Haber'),
    ('400', 'para_que_sirve', 'proceso productivo', 'solo'), ('400', 'ojo', '4009', 'Solo para existencias'), ('410', 'ojo', 'va a la 400', 'solo para existencias'),
    ('173', 'ojo', 'proceso productivo', 'solo para existencias'), ('523', 'ojo', 'proceso productivo', 'es para existencias'),
    ('626', 'ojo', 'gestión de cobro', 'comisiones bancarias están exentas'), ('6300', 'al_debe', 'deducciones', 'fiscales\) × tipo'),
    ('112', 'ojo', '20 % del beneficio', 'art\.'), ('624', 'ojo', 'para qué es el transporte', 'va en la factura'), ('600', 'al_debe', 'recibir la mercancía', 'recibir la factura'),
    ('211', 'para_que_sirve', 'dentro de la actividad', 'destino\.$'), ('520', 'para_que_sirve', 'un año o menos', 'menos de un año'), ('523', 'para_que_sirve', 'un año o menos', 'menos de un año'),
    ('4700', 'para_que_sirve', 'soportado deducible', 'impuesto soportado supera'), ('4750', 'ojo', 'modelo 417', 'trimestre'),
    ('700', 'al_haber', 'entregar la mercancía', 'emitir la factura'), ('705', 'al_haber', 'prestar el servicio', 'facturar'), ('681', 'ojo', 'en condiciones de funcionar', 'entra en funcionamiento')
  ) t(cuenta, campo, dice, no_dice) loop
    v := erp.chat_tool(x, 2026, 'explicar_cuenta', jsonb_build_object('cuenta', r.cuenta));
    assert v->>r.campo ~ r.dice and v->>r.campo !~ r.no_dice, r.cuenta || ' ' || r.campo || ': ' || (v->>r.campo);
  end loop;
end $$;

\echo '3. Las facturas pendientes, con su ficha; y de dónde sale la de una subcuenta'
do $$ declare x uuid := (select id from erp.companies where name like 'Sin nada%'); v jsonb; begin
  v := erp.chat_tool(x, 2026, 'explicar_cuenta', '{"cuenta":"4309"}');
  assert v->>'al_debe' ~ 'sin facturar' and v->>'al_haber' ~ 'emitir la factura' and v->>'fuente' = 'Ficha del plan contable, cuenta 4309', v::text;
  v := erp.chat_tool(x, 2026, 'explicar_cuenta', '{"cuenta":"4109"}');
  assert v->>'al_debe' ~ 'recibir la factura' and v->>'al_haber' ~ 'sin factura' and v->>'validacion' = 'pendiente de validar', v::text;
  v := erp.chat_tool(x, 2026, 'explicar_cuenta', '{"cuenta":"4304"}');
  assert v->>'fuente' = 'Ficha del plan contable, cuenta 430, la general de la 4304', v->>'fuente';
  v := erp.chat_tool(x, 2026, 'explicar_cuenta', '{"cuenta":"4304","idioma":"en"}');
  assert v->>'fuente' = 'Chart of accounts card 430, the general one for 4304', v->>'fuente';
  v := erp.chat_tool(x, 2026, 'explicar_cuenta', '{"cuenta":"4708"}');   -- sin ficha propia ni general
  assert v->>'fuente' = 'Ficha del plan contable, cuenta 4708' and not v ? 'para_que_sirve', v::text;
end $$;
reset role;

\echo '4. Los ejemplos'
do $$ declare c erp.pgc_cards; d numeric; begin
  select * into c from erp.pgc_cards where code = '606';
  d := (select (l->>'haber')::numeric from jsonb_array_elements(c.example_lines) l where l->>'subcuenta' like '572%');
  assert d = 9255.50 - round(8650 * 0.02, 2) - round(8650 * 0.02 * 0.07, 2) and c.example_text ~ 'deuda de 9\.255,50 €.*pagamos 9\.070,39 €', c.example_text;
  select * into c from erp.pgc_cards where code = '436';
  assert c.example_text ~ '5\.000 € \+ 350 € de IGIC' and c.example_text ~ 'solo si se recuperan', c.example_text;
  assert (select count(*) from erp.pgc_cards where jsonb_array_length(example_lines) > 0) = 25 and not exists (select 1 from erp.pgc_cards k
    where (select sum((l->>'debe')::numeric - (l->>'haber')::numeric) from jsonb_array_elements(k.example_lines) l) <> 0), 'los 25 ejemplos cuadran';
  assert not exists (select 1 from erp.pgc_cards where validated), 'las valida Diosvely';
end $$;

\echo '5. El Glosario'
do $$ begin
  assert (select definition ~ 'devolución mensual' and example ~ '417' and definition_en ~ 'monthly refund' from erp.concepts where key = 'settlement'), 'la periodicidad depende del régimen';
  assert (select definition ~ 'puede motivar una comprobación' and definition_en ~ 'may lead to a review' from erp.concepts where key = 'thirdPartyReturn'), 'una diferencia en el 347 no es automática';
end $$;
