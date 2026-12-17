-- =====================================================================
-- PRUEBAS FASE 107 · Costes X: decisiones a corto plazo (simuladores) (migración 0123 · v0.84.0 · ADR 0095)
-- ---------------------------------------------------------------------
-- Diseño v0.84.0 (17-12-2026), §5:
--   1. pedido especial: relevante 750; ganancia 1.050; con el coste completo, 225;
--   2. precio mínimo: 750 con capacidad; sin capacidad, 750 + el margen del pedido desplazado (caso propio);
--   3. recurso escaso: márgenes por hora 209,78 / 198,89 / 305,81; P 150 / R 420 / V 243 con 35.271,09; por caja
--      35.172,30; diferencia 98,79;
--   4. cerrar el verde: −10.329;
--   5. hacer o comprar: +729 a favor de fabricar; con oportunidad de prueba, el resultado cambia de signo;
--   6. hundido: los 200 € de planchas no cambian ningún resultado;
--   7. sin asientos: el número de asientos del caso no cambia;
--   8. parámetros que no valen se rechazan;
--   9. RLS: otra empresa no puede pedir los cálculos.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'decide@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null)
on conflict (user_id) do update set app_role = excluded.app_role, max_companies = excluded.max_companies;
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
grant execute on function public.falla(text, text) to authenticated;
-- El importe de una línea de la tabla (por columna y clave; con producto si hace falta)
create or replace function public.lin(r jsonb, col text, k text, prod text default null) returns numeric language sql immutable as $$
  select (l->>'amount')::numeric from jsonb_array_elements(r->'lines') l
  where l->>'column' = col and l->>'key' = k and (prod is null or l->>'product' = prod);
$$;
grant execute on function public.lin(jsonb, text, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$ declare r jsonb; e uuid; n_entries int; n_lines int; begin
  r := erp.create_case_company('imprenta_tabaiba', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  n_entries := (select count(*) from erp.journal_entries where company_id = e);
  n_lines := (select count(*) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id where j.company_id = e);

  -- ---------- 1. Pedido especial ----------
  r := erp.decide_special_order(e);
  assert (r->>'relevant_cost')::numeric = 750, format('relevante 750 (sale %s)', r->>'relevant_cost');
  assert (r->>'result')::numeric = 1050, format('ganancia 1.050 (sale %s)', r->>'result');
  assert (r->>'full_cost_gain')::numeric = 225 and (r->>'full_cost')::numeric = 1575, format('con el coste completo 225 (sale %s)', r->>'full_cost_gain');
  assert public.lin(r, 'differential', 'material') = -600 and public.lin(r, 'differential', 'variable_overhead') = -150, 'material 600 e indirectos variables 150';
  assert public.lin(r, 'excluded', 'labour') = 375 and public.lin(r, 'excluded', 'fixed_overhead') = 450, 'no cuentan: 375 de sueldos y 450 de fijos';
  assert (select l->>'reason' from jsonb_array_elements(r->'lines') l where l->>'key' = 'labour') = 'fixed_salary', 'motivo: sueldo fijo';
  assert public.lin(r, 'opportunity', 'displaced') = 0 and (select l->>'reason' from jsonb_array_elements(r->'lines') l where l->>'key' = 'displaced') = 'free_capacity', 'oportunidad 0: sobra capacidad';
  assert (r#>>'{totals,differential}')::numeric = 1050 and (r#>>'{totals,opportunity}')::numeric = 0 and (r#>>'{totals,excluded}')::numeric = 825, 'totales de las tres columnas';
  assert r->>'recommendation' = 'accept', 'recomendación: aceptar';
  -- con la mano de obra evitable (horas extra, por ejemplo), cuenta
  assert (erp.decide_special_order(e, '{"labour_avoidable": true}')->>'result')::numeric = 675, 'con mano de obra evitable: 1.800 − 1.125 = 675';
  -- un precio por debajo del coste relevante: rechazar
  assert erp.decide_special_order(e, '{"price": 700}')->>'recommendation' = 'reject', 'a 700 €: rechazar';

  -- ---------- 2. Precio mínimo ----------
  r := erp.decide_min_price(e);
  assert (r->>'min_price')::numeric = 750 and r->>'recommendation' = 'min_free', format('mínimo con capacidad 750 (sale %s)', r->>'min_price');
  assert (r->>'short_term_only')::boolean, 'vale solo a corto plazo';
  -- caso de prueba propio: solo quedan 10 h libres; faltan 20 h y lo que se deja deja 25 €/h → 500 € de oportunidad
  r := erp.decide_min_price(e, '{"free_machine_hours": 10, "displaced_margin_per_hour": 25}');
  assert (r->>'opportunity')::numeric = 500 and (r->>'min_price')::numeric = 1250 and r->>'recommendation' = 'min_busy',
    format('sin capacidad: 750 + 500 = 1.250 (sale %s)', r->>'min_price');
  assert (select l->>'reason' from jsonb_array_elements(r->'lines') l where l->>'key' = 'displaced') = 'displaced_margin', 'motivo: margen desplazado';
  -- el pedido especial con esa misma falta de capacidad: la ganancia baja en lo mismo
  assert (erp.decide_special_order(e, '{"free_machine_hours": 10, "displaced_margin_per_hour": 25}')->>'result')::numeric = 550, 'pedido especial sin capacidad: 1.050 − 500 = 550';

  -- ---------- 3. Recurso escaso ----------
  r := erp.decide_scarce_resource(e);
  assert (select (x->>'margin_per_hour')::numeric from jsonb_array_elements(r->'products') x where x->>'code' = 'R') = 209.78, 'R 209,78 por hora';
  assert (select (x->>'margin_per_hour')::numeric from jsonb_array_elements(r->'products') x where x->>'code' = 'V') = 198.89, 'V 198,89 por hora';
  assert (select (x->>'margin_per_hour')::numeric from jsonb_array_elements(r->'products') x where x->>'code' = 'P') = 305.81, 'P 305,81 por hora';
  assert r#>'{by_hour,order}' = '["P", "R", "V"]'::jsonb and r#>'{by_box,order}' = '["P", "V", "R"]'::jsonb, 'órdenes P, R, V y P, V, R';
  assert r#>'{by_hour,boxes}' = '{"P": 150, "R": 420, "V": 243}'::jsonb, format('por hora P 150 / R 420 / V 243 (sale %s)', r#>>'{by_hour,boxes}');
  assert (r#>>'{by_hour,margin}')::numeric = 35271.09 and (r#>>'{by_hour,hours}')::numeric = 159.84, format('por hora 35.271,09 en 159,84 h (sale %s)', r#>>'{by_hour,margin}');
  assert r#>'{by_box,boxes}' = '{"P": 150, "R": 360, "V": 300}'::jsonb and (r#>>'{by_box,margin}')::numeric = 35172.30 and (r#>>'{by_box,hours}')::numeric = 160,
    format('por caja P 150 / R 360 / V 300 con 35.172,30 (sale %s)', r#>>'{by_box,margin}');
  assert (r->>'difference')::numeric = 98.79 and (r->>'result')::numeric = 98.79 and r->>'recommendation' = 'by_hour', 'diferencia 98,79';
  assert public.lin(r, 'differential', 'more_boxes', 'R') = 2517.30 and public.lin(r, 'opportunity', 'fewer_boxes', 'V') = -2418.51, 'tres columnas: +2.517,30 del rojo y −2.418,51 del verde';
  assert (r#>>'{totals,result}')::numeric = 98.79, 'el total de la tabla es la diferencia';
  assert (r->>'food_chain')::boolean, 'aviso de alimentos';
  -- con horas de sobra, los dos órdenes dan lo mismo
  r := erp.decide_scarce_resource(e, '{"hours": 500}');
  assert (r->>'difference')::numeric = 0 and r->>'recommendation' = 'same', 'con horas de sobra no hay diferencia';

  -- ---------- 4. Cerrar el verde ----------
  r := erp.decide_drop_line(e);
  assert (r->>'contribution')::numeric = 12729 and public.lin(r, 'differential', 'lost_margin') = -12729, 'el verde aporta 12.729';
  assert public.lin(r, 'differential', 'avoided_fixed') = 2400, 'fijos evitables 2.400';
  assert (r->>'result')::numeric = -10329 and r->>'recommendation' = 'keep', format('cerrar el verde: −10.329 (sale %s)', r->>'result');
  assert (select l->>'reason' from jsonb_array_elements(r->'lines') l where l->>'key' = 'common_fixed') = 'common_fixed_stay', 'los comunes se quedan';

  -- ---------- 5. Hacer o comprar ----------
  r := erp.decide_make_or_buy(e);
  assert (r->>'purchase')::numeric = 9000 and (r->>'avoided')::numeric = 8271, 'comprar 9.000; se evitan 8.271';
  assert (r->>'result')::numeric = -729 and r->>'recommendation' = 'make', format('comprar cuesta 729 más (sale %s)', r->>'result');
  -- con oportunidad de prueba: las horas liberadas venden más rojo y dejan 1.000 € → comprar gana 271
  r := erp.decide_make_or_buy(e, '{"freed_capacity_margin": 1000}');
  assert (r->>'result')::numeric = 271 and r->>'recommendation' = 'buy', format('con oportunidad cambia de signo: +271 (sale %s)', r->>'result');

  -- ---------- 6. Hundido: los 200 € de planchas no cambian nada ----------
  assert public.lin(erp.decide_min_price(e), 'excluded', 'sunk') = 200, 'el hundido sale en «no cuenta»';
  assert (erp.decide_min_price(e, '{"sunk": 0}')->>'min_price')::numeric = 750 and (erp.decide_min_price(e, '{"sunk": 5000}')->>'min_price')::numeric = 750, 'el mínimo no cambia';
  assert (erp.decide_special_order(e, '{"sunk": 200}')->>'result')::numeric = 1050, 'la ganancia no cambia';
  assert (select (l->>'reason') from jsonb_array_elements(erp.decide_min_price(e)->'lines') l where l->>'key' = 'sunk') = 'sunk', 'motivo: hundido';

  -- ---------- 7. Sin asientos ----------
  assert (select count(*) from erp.journal_entries where company_id = e) = n_entries, 'ningún asiento nuevo';
  assert (select count(*) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id where j.company_id = e) = n_lines, 'ninguna línea nueva';

  -- ---------- 8. Parámetros que no valen ----------
  assert public.falla(format('select erp.decide_special_order(%L, %L::jsonb)', e, '{"price": -1}'), 'cannot be negative'), 'precio negativo';
  assert public.falla(format('select erp.decide_make_or_buy(%L, %L::jsonb)', e, '{"buy_price": "abc"}'), 'must be a number'), 'precio que no es número';
  assert public.falla(format('select erp.decide_scarce_resource(%L, %L::jsonb)', e, '{"products": []}'), 'at least one product'), 'sin productos';
  assert public.falla(format('select erp.decide_scarce_resource(%L, %L::jsonb)', e, '{"products": [{"code": "R", "margin": 1, "kg": 1, "demand": 1}, {"code": "R", "margin": 1, "kg": 1, "demand": 1}]}'), 'repeated'), 'producto repetido';
  -- los valores del caso para «volver al caso»
  assert (erp.decide_case('make_or_buy')->>'buy_price')::numeric = 30 and erp.decide_make_or_buy(e)->'case_params' = erp.decide_case('make_or_buy'), 'los valores del caso';
end $$;

-- ---------- 9. RLS: otra empresa no puede pedir los cálculos ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert public.falla(format('select erp.decide_special_order(%L)', e), 'no permission'), 'RLS: pedido especial';
  assert public.falla(format('select erp.decide_min_price(%L)', e), 'no permission'), 'RLS: precio mínimo';
  assert public.falla(format('select erp.decide_scarce_resource(%L)', e), 'no permission'), 'RLS: recurso escaso';
  assert public.falla(format('select erp.decide_drop_line(%L)', e), 'no permission'), 'RLS: cerrar una línea';
  assert public.falla(format('select erp.decide_make_or_buy(%L)', e), 'no permission'), 'RLS: hacer o comprar';
end $$;
reset role;
do $$ begin
  assert not has_function_privilege('anon', 'erp.decide_special_order(uuid, jsonb)', 'execute'), 'anon no ejecuta';
end $$;

select 'FASE 107 OK' as resultado;
