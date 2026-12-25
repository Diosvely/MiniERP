-- =====================================================================
-- PRUEBAS FASE 126 · Escandallos, «¿Acepto este pedido o reserva?» y los indicadores del hotel (migración 0142 · v1.6.0)
-- ---------------------------------------------------------------------
--   1. la carga del hotel como la web: por meses, con el tope de tiempo de Supabase, y sin asientos nuevos;
--   2. el escandallo del todo incluido (15,00 €) y su desviación de julio (5.980,00 €), en cascada de cinco líneas;
--   3. lo que el escandallo no explica del sobrecoste de la cocina (2.090,66 €), y de dónde sale;
--   4. la reserva de grupo: se acepta (1.948,00 €); con el hotel al 99 %, se rechaza; el coste completo se enseña y no decide;
--   5. la ficha del hotel: TRevPAR, CPOR, coste completo, coste por comensal y habitaciones por hora;
--   6. un obrador de panadería y el pedido especial de la imprenta, con las mismas funciones;
--   7. guardar, corregir, decidir y quitar; errores;
--   8. permisos: quien no es miembro no lee nada.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'hotel@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 9), ('00000000-0000-0000-0000-0000000000b1', 'member', 9)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid, n numeric);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin execute sql; return false;
exception when others then
  if sqlerrm not like '%' || texto || '%' then raise exception 'Error distinto del esperado (%): %', texto, sqlerrm; end if;
  return true;
end $$;
grant execute on function public.falla(text, text) to authenticated;
create or replace function public.kpi(k jsonb, c text) returns jsonb language sql immutable as $$ select x from jsonb_array_elements(k->'kpis') x where x->>'code' = c $$;

-- ---------- 1. La carga, como la hace la web: cada llamada por separado, con el tope de Supabase ----------
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
set statement_timeout = '8s';
insert into public.ctx select 'H', (erp.create_case_company('cardon_azul', 'full')->>'company_id')::uuid;
select erp.case_continue(public.e('H'), 1) from generate_series(1, 1) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
insert into public.ctx select 'asientos', null, count(*) from erp.journal_entries where company_id = public.e('H');
select erp.flash_case_setup(public.e('H')) \g /dev/null
select erp.flash_case_setup(public.e('H')) \g /dev/null
set statement_timeout = 0;
do $$ declare h uuid := public.e('H'); begin
  assert not exists (select 1 from erp.case_loads where company_id = h and next_month <= last_month), 'el año entero, cargado';
  assert (select count(*) from erp.recipes where company_id = h) = 1 and (select count(*) from erp.recipe_lines where company_id = h) = 6 and (select count(*) from erp.recipe_usage where company_id = h) = 6, 'un escandallo con seis componentes y su consumo de julio, aunque se prepare dos veces';
  assert (select count(*) from erp.order_requests where company_id = h) = 1 and (select count(*) from erp.productivity_norms where company_id = h) = 1, 'una petición de grupo y una norma';
  assert (select count(*) from erp.journal_entries where company_id = h) = (select n from public.ctx where k = 'asientos'), 'preparar el escandallo no crea asientos';
end $$;

-- ---------- 2 y 3. El escandallo, su desviación y lo que no explica ----------
do $$ declare h uuid := public.e('H'); r uuid; v jsonb; l jsonb; g jsonb; begin
  select id into r from erp.recipes where company_id = h and code = 'TI';
  assert erp.recipe_cost(r) = 15.00, 'el escandallo: 15,00 € por persona y día';
  v := erp.recipe_variance(h, '2026-07-15', r);
  assert (v->>'units')::numeric = 2392, 'personas-día de julio';
  assert (v->>'standard')::numeric = 35880.00 and (v->>'real')::numeric = 41860.00 and (v->>'variance')::numeric = 5980.00, 'lo previsto, lo real y la desviación';
  assert (v->>'unit_real')::numeric = 17.50, '17,50 € de verdad por persona y día';
  assert (v->>'quantity_variance')::numeric = 5322.20 and (v->>'price_variance')::numeric = 657.80, 'de cantidad y de precio';
  l := v->'lines';
  assert (l#>>'{0,quantity_variance}')::numeric = 3348.80, 'carne y pescado, cantidad';
  assert (l#>>'{0,price_variance}')::numeric = 657.80, 'carne y pescado, precio';
  assert (l#>>'{1,quantity_variance}')::numeric = 897.00 and (l#>>'{1,price_variance}')::numeric = 0, 'verdura y fruta';
  assert (l#>>'{2,total}')::numeric = 0 and (l#>>'{5,total}')::numeric = 0, 'lácteos y aceites, en su sitio';
  assert (l#>>'{3,quantity_variance}')::numeric = 358.80, 'pan';
  assert (l#>>'{4,quantity_variance}')::numeric = 717.60, 'bebidas';
  assert (select count(*) from jsonb_array_elements(l) x, unnest(array['quantity_variance', 'price_variance']) k where (x->>k)::numeric <> 0) = 5, 'la cascada tiene cinco líneas';
  g := v->'family';
  assert (g->>'overspend')::numeric = 8070.66 and (g->>'explained')::numeric = 5980.00 and (g->>'rest')::numeric = 2090.66, 'lo que el escandallo no explica';
  assert (g->>'package_sales')::numeric = 93600.00 and (g->>'recipe_over_target')::numeric = 7800.00 and (g->>'other_services')::numeric = -5709.34, 'el resto: el escandallo pide más que el 30 % del paquete, y los demás servicios gastaron menos';
  assert (g->>'explained')::numeric + (g->>'recipe_over_target')::numeric + (g->>'other_services')::numeric = (g->>'overspend')::numeric, 'y las tres partes suman el sobrecoste';
  v := erp.recipes_month(h, null);
  assert v->>'month' = '2026-07-01', 'sin elegir mes, el último con consumo';
  assert v#>>'{recipes,0,variance}' = '5980.00' and jsonb_array_length(v#>'{recipes,0,components}') = 6 and v->>'last_month' = '2026-07-01', 'lo que pide la pantalla';
  v := erp.recipe_variance(h, '2026-06-01', r);
  assert not (v->>'has_usage')::boolean and v->>'real' is null and (v->>'standard')::numeric > 0, 'un mes sin apuntar: lo previsto sí, lo real no se inventa';
end $$;

-- ---------- 4. ¿Acepto esta reserva? ----------
do $$ declare h uuid := public.e('H'); p jsonb; v jsonb; begin
  select params || jsonb_build_object('company_id', company_id) into p from erp.order_requests where company_id = h;
  v := erp.accept_order(p);
  assert (v->>'units')::numeric = 40 and (v->>'variable_cost')::numeric = 6.30 and (v->>'unit_margin')::numeric = 48.70 and (v->>'margin')::numeric = 1948.00, 'el margen del grupo';
  assert not (v->>'displaces')::boolean and (v->>'net')::numeric = 1948.00 and v->>'recommendation' = 'accept', 'hay sitio: se acepta';
  assert (v#>>'{month,free}')::numeric = 558 and (v->>'min_price')::numeric = 6.30, 'camas libres del mes y precio mínimo';
  assert (v->>'full_cost')::numeric = 58.13 and (v->>'full_cost_gap')::numeric = -3.13 and v->>'recommendation' = 'accept', 'el coste completo se enseña y no decide';
  v := erp.accept_order(p || '{"expected_pct": 99}');
  assert (v->>'displaced_margin')::numeric = 133.70 and (v->>'free')::numeric = 4 and (v->>'displaced')::numeric = 36, 'con el hotel al 99 %, 36 noches quitan el sitio a otro';
  assert (v->>'net')::numeric = -2865.20 and v->>'recommendation' = 'reject', 'y se rechaza';
  assert not (v->>'entries')::boolean and (select count(*) from erp.journal_entries where company_id = h) = (select n from public.ctx where k = 'asientos'), 'decidir no crea asientos';
  v := erp.accept_order(p || '{"recipe": "TI", "price": 90}');
  assert (v->>'variable_cost')::numeric = 36.30, 'con la comida del grupo: dos personas por habitación';
end $$;

-- ---------- 5. La ficha del hotel ----------
do $$ declare h uuid := public.e('H'); k jsonb := erp.sector_kpis(public.e('H'), 2026, 7); begin
  assert (public.kpi(k, 'trevpar')->>'value')::numeric = 134.39, 'TRevPAR';
  assert (public.kpi(k, 'cpor')->>'value')::numeric = 30.20, 'CPOR';
  assert (public.kpi(k, 'full_room_cost')->>'value')::numeric = 58.13 and (public.kpi(k, 'full_room_cost')#>>'{parts,undistributed_room}')::numeric = 27.93, 'coste completo';
  assert (public.kpi(k, 'guest_cost')->>'value')::numeric = 17.50 and (public.kpi(k, 'guest_cost')#>>'{parts,standard}')::numeric = 15.00, 'coste por comensal';
  assert (public.kpi(k, 'drink_cost')->>'value')::numeric = 3.30, 'bebidas';
  assert (public.kpi(k, 'rooms_hour')->>'value')::numeric = 1.89 and (public.kpi(k, 'rooms_hour')#>>'{parts,norm}')::numeric = 2, 'habitaciones por hora y su norma';
  assert (public.kpi(k, 'fb_cost')->>'value')::numeric = 36.00, 'los de antes, igual';
  k := erp.sector_kpis(h, 2026, 6);
  assert public.kpi(k, 'guest_cost')->>'value' is null and public.kpi(k, 'rooms_hour')->>'value' is null and (public.kpi(k, 'trevpar')->>'value')::numeric > 0, 'sin consumo ni horas apuntadas, se deja vacío';
  perform erp.save_housekeeping_hours(jsonb_build_object('company_id', h, 'year', 2026, 'month', 6, 'hours', 1000));
  assert (public.kpi(erp.sector_kpis(h, 2026, 6), 'rooms_hour')->>'value')::numeric > 0, 'y sale al apuntar las horas';
  assert public.falla(format('select erp.save_housekeeping_hours(%L)', jsonb_build_object('company_id', h, 'year', 2026, 'month', 6, 'hours', 0)), 'hours of the cleaning team'), 'cero horas';
end $$;

-- ---------- 6. Sirve para otros negocios ----------
do $$ declare s uuid; f uuid; r uuid; v jsonb; p jsonb; ids jsonb; begin
  -- una barra de pan: 250 g de masa por pieza, que en el horno pierde el 20 %, y la bolsa
  s := (erp.create_case_company('tajinaste_rojo', 'full')->>'company_id')::uuid;
  r := (erp.save_recipe(jsonb_build_object('company_id', s, 'code', 'barra', 'name', 'Barra de pan', 'service_unit', 'piece', 'lines',
    '[{"name": "Masa", "unit": "kg", "quantity": 0.25, "standard_price": 1.2, "yield_pct": 80}, {"name": "Bolsa", "kind": "other", "unit": "unit", "quantity": 1, "standard_price": 0.02}]'::jsonb))->>'id')::uuid;
  assert erp.recipe_cost(r) = 0.40, 'la barra: 0,375 de masa (con su merma de horno) y 0,02 de bolsa';
  select jsonb_agg(jsonb_build_object('line_id', id, 'purchased_qty', case line_no when 1 then 330 else 1000 end, 'real_price', standard_price) order by line_no) into ids from erp.recipe_lines where recipe_id = r;
  p := jsonb_build_object('company_id', s, 'recipe_id', r, 'month', '2026-01-10', 'lines', ids);
  assert public.falla(format('select erp.save_recipe_usage(%L)', p), 'units served'), 'sin estancias, hay que decir cuántas piezas';
  v := erp.save_recipe_usage(p || '{"units": 1000}');
  assert (v->>'standard')::numeric = 395.00 and (v->>'real')::numeric = 416.00 and (v->>'variance')::numeric = 21.00, 'mil barras: 21 € de masa de más';
  insert into public.ctx values ('S', s), ('barra', r);
  -- el pedido especial de la imprenta: el mismo resultado que en «¿Lo hago o no?»
  f := (erp.create_case_company('imprenta_tabaiba', 'full')->>'company_id')::uuid;
  p := erp.order_requests_list(f)->'example';
  v := erp.accept_order(p || jsonb_build_object('company_id', f));
  assert (v->>'units')::numeric = 2000 and (v->>'income')::numeric = 1800.00 and (v->>'net')::numeric = 1050.00 and v->>'recommendation' = 'accept', 'los 2.000 calendarios a 0,90';
  insert into public.ctx values ('F', f);
  -- un encargo por horas de una asesoría, sin saber qué capacidad queda
  v := erp.accept_order(jsonb_build_object('company_id', f, 'units', 10, 'price', 40, 'variable_costs', '[{"name": "Desplazamiento", "amount": 5}]'::jsonb));
  assert (v->>'net')::numeric = 350 and v->>'free' is null and v->>'recommendation' = 'accept', 'por horas';
  assert erp.accept_order(jsonb_build_object('company_id', f, 'units', 10, 'price', 5, 'variable_costs', '[{"amount": 5}]'::jsonb))->>'recommendation' = 'indifferent', 'da lo mismo';
end $$;

-- ---------- 7. Guardar, corregir, decidir, quitar y errores ----------
do $$ declare h uuid := public.e('H'); r uuid; l jsonb; q uuid; v jsonb; u jsonb; begin
  select id into r from erp.recipes where company_id = h;
  select jsonb_agg(to_jsonb(x) order by line_no) into l from erp.recipe_lines x where recipe_id = r;
  u := jsonb_build_object('company_id', h, 'recipe_id', r, 'code', 'TI', 'name', 'Todo incluido', 'service_unit', 'person_day', 'family', 'COC', 'bundle', 'TI', 'people_per_unit', 2);
  -- cambiar el estándar no cambia la cuenta de julio: guarda el suyo
  perform erp.save_recipe(u || jsonb_build_object('lines', jsonb_set(l, '{0,standard_price}', '15')));
  assert erp.recipe_cost(r) = 15.45 and (erp.recipe_variance(h, '2026-07-01', r)->>'variance')::numeric = 5980.00, 'julio se queda con el estándar de julio';
  perform erp.save_recipe(u || jsonb_build_object('lines', l));
  assert public.falla(format('select erp.save_recipe(%L)', u || jsonb_build_object('lines', l - 0)), 'cannot be removed'), 'un componente con consumo no se quita';
  assert public.falla(format('select erp.save_recipe(%L)', u - 'recipe_id' || jsonb_build_object('lines', l)), 'already exists'), 'código repetido';
  assert public.falla(format('select erp.save_recipe(%L)', u || '{"lines": []}'), 'at least one component'), 'sin componentes';
  assert public.falla(format('select erp.save_recipe(%L)', u || jsonb_build_object('lines', jsonb_set(l, '{0,yield_pct}', '0'))), 'the yield goes'), 'rendimiento cero';
  assert public.falla(format('select erp.save_recipe(%L)', u || jsonb_build_object('lines', jsonb_set(l, '{0,quantity}', '0'))), 'check its quantity'), 'cantidad cero';
  select jsonb_agg(jsonb_build_object('line_id', x.line_id, 'initial_qty', x.initial_qty, 'purchased_qty', x.purchased_qty, 'final_qty', x.final_qty, 'other_qty', x.other_qty, 'real_price', x.real_price)) into l from erp.recipe_usage x where recipe_id = r;
  u := jsonb_build_object('company_id', h, 'recipe_id', r, 'month', '2026-07-01');
  assert public.falla(format('select erp.save_recipe_usage(%L)', u || jsonb_build_object('lines', l - 0)), 'is missing'), 'falta un componente';
  assert public.falla(format('select erp.save_recipe_usage(%L)', u || jsonb_build_object('lines', jsonb_set(l, '{0,final_qty}', '999999'))), 'more is left'), 'queda más de lo que había';
  assert public.falla(format('select erp.save_recipe_usage(%L)', u || jsonb_build_object('lines', jsonb_set(l, '{0,purchased_qty}', '99999'))), 'the count of the family says'), 'más consumo que el recuento';
  assert public.falla(format('select erp.save_recipe_usage(%L)', u || jsonb_build_object('month', '2027-03-01', 'lines', l)), 'Count the goods'), 'un mes sin recuento';
  assert (erp.recipe_variance(h, '2026-07-01', r)->>'real')::numeric = 41860.00, 'ningún error dejó nada a medias';
  -- la petición
  select id into q from erp.order_requests where company_id = h;
  perform erp.decide_order_request(q, 'accepted');
  assert (select status = 'accepted' and (result->>'net')::numeric = 1948.00 from erp.order_requests where id = q), 'aceptada, con la cuenta de ese día';
  assert public.falla(format('select erp.save_order_request(%L)', jsonb_build_object('company_id', h, 'request_id', q, 'name', 'x', 'request_date', '2026-06-15', 'params', '{"units": 1, "price": 1}'::jsonb)), 'already decided'), 'una decidida no se cambia';
  perform erp.decide_order_request(q, 'pending');
  assert (select result is null from erp.order_requests where id = q), 'y se puede reabrir';
  assert public.falla(format('select erp.decide_order_request(%L, %L)', q, 'maybe'), 'accept, reject or pending'), 'estado raro';
  assert public.falla(format('select erp.accept_order(%L)', jsonb_build_object('company_id', h, 'units', 0, 'price', 1)), 'how many units'), 'cero unidades';
  v := erp.save_order_request(jsonb_build_object('company_id', h, 'name', 'Otro grupo (ficticio)', 'request_date', '2026-06-20', 'params', '{"check_in": "2026-08-03", "rooms": 5, "nights": 2, "price": 60}'::jsonb));
  perform erp.delete_order_request((v->>'id')::uuid);
  assert (select count(*) from erp.order_requests where company_id = h) = 1, 'quitar una petición';
  perform erp.delete_recipe(public.e('barra'));
  assert not exists (select 1 from erp.recipe_usage where company_id = public.e('S')), 'quitar un escandallo se lleva su consumo';
  assert (select count(*) from erp.journal_entries where company_id = h) = (select n from public.ctx where k = 'asientos'), 'y sigue sin haber asientos nuevos';
end $$;

-- ---------- 8. Permisos ----------
insert into public.ctx select 'R', id from erp.recipes where company_id = public.e('H');
insert into public.ctx select 'Q', id from erp.order_requests where company_id = public.e('H');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false) \gset
do $$ declare h uuid := public.e('H'); t text; n int; begin
  foreach t in array array['recipes', 'recipe_lines', 'recipe_months', 'recipe_usage', 'order_requests'] loop
    execute format('select count(*) from erp.%I', t) into n;
    assert n = 0, 'otra persona no ve ' || t;
    assert not has_table_privilege('authenticated', 'erp.' || t, 'insert, update, delete') and not has_table_privilege('anon', 'erp.' || t, 'select'), 'solo se escribe con funciones: ' || t;
  end loop;
  assert erp.recipe_cost(public.e('R')) is null, 'ni el coste de un escandallo';
  assert public.falla(format('select erp.recipe_variance(%L, %L, %L)', h, '2026-07-01', public.e('R')), 'no permission'), 'ni su desviación';
  assert public.falla(format('select erp.recipes_month(%L, %L)', h, '2026-07-01'), 'no permission'), 'ni la pantalla';
  assert public.falla(format('select erp.accept_order(%L)', jsonb_build_object('company_id', h, 'units', 1, 'price', 1)), 'no permission'), 'ni la decisión';
  assert public.falla(format('select erp.order_requests_list(%L)', h), 'no permission'), 'ni las peticiones';
  assert public.falla(format('select erp.delete_recipe(%L)', public.e('R')), 'No permission') and public.falla(format('select erp.delete_order_request(%L)', public.e('Q')), 'No permission')
     and public.falla(format('select erp.decide_order_request(%L, %L)', public.e('Q'), 'accepted'), 'No permission') and public.falla(format('select erp.save_housekeeping_hours(%L)', jsonb_build_object('company_id', h, 'year', 2026, 'month', 7, 'hours', 5)), 'No permission'), 'ni cambia nada';
  assert not has_function_privilege('authenticated', 'erp.recipe_case_cardon(uuid)', 'execute') and not has_function_privilege('authenticated', 'erp.recipe_units(uuid, date)', 'execute'), 'las internas, cerradas';
  assert not has_function_privilege('anon', 'erp.accept_order(jsonb)', 'execute'), 'sin sesión, nada';
end $$;
reset role;

\echo 'FASE 126 OK'
