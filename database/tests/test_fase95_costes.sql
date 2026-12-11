-- =====================================================================
-- PRUEBAS FASE 95 · Costes I: el coste de un frasco, fase a fase (migración 0111 · v0.72.0 · ADR 0083)
-- ---------------------------------------------------------------------
-- Diseño v0.72.0 (aprobado por Diosvely el 09-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» cargado:
--   1. el coste por caja (32,175 / 33,85 / 34,75), el coste de producción (29.975), lo no incorporable (2.300), la
--      merma (250 / 240 / 160) y el cuadre con el grupo 6 (32.275, diferencia 0);
--   2. el cierre contabiliza 350 D 4.023,25 / 712 H 4.023,25 y la PyG de enero da 20.608,25;
--   3. reabrir deja el asiento anulado y el mes en borrador;
--   4. no se cierra si el cuadre no da 0, ni dos veces, ni con el inventario del cierre contabilizado;
--   5. un asiento manual a la 350 o a la 712 lo rechaza el control de cuentas;
--   6. otro usuario no lee ni escribe (RLS);
--   7. el modo «completo» carga enero ya cerrado (v0.73.0: también febrero, que prueba la fase 96); el borrado completo de la empresa deja 0 filas.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'fabrica@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 5)
on conflict (user_id) do update set max_companies = excluded.max_companies;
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
-- Un asiento manual contabilizado (el control de cuentas salta al final de la transacción: se prueba con un bloque)
create or replace function public.manual(e uuid, a text, b text, x numeric) returns void language plpgsql as $$
declare j uuid;
begin
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-31', 'Manual') returning id into j;
  insert into erp.journal_lines (entry_id, line_no, gl_account_id, debit, credit) values
    (j, 1, (select id from erp.gl_accounts where company_id = e and account_no = a), x, 0),
    (j, 2, (select id from erp.gl_accounts where company_id = e and account_no = b), 0, x);
  perform erp.post_entry(j);
  set constraints all immediate;   -- el disparador diferido del control de cuentas, ahora
end $$;
grant execute on function public.manual(uuid, text, text, numeric) to authenticated;
-- La PyG de un periodo, de los apuntes contabilizados (ingresos − gastos)
create or replace function public.pyg(e uuid, d1 date, d2 date) returns numeric language sql as $$
  select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between d1 and d2
    and (g.account_no like '6%' or g.account_no like '7%');
$$;
grant execute on function public.pyg(uuid, date, date) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, hasta el cierre: el parte de enero en borrador ----------
do $$ declare r jsonb; e uuid; m uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'until_closing');
  e := (r->>'company_id')::uuid;
  assert r->>'name' = 'Salsas Laurisilva, S. L. (ficticia)', 'el nombre lleva «(ficticia)»';
  m := (select id from erp.cost_months where company_id = e and year = 2026 and month = 1);
  insert into public.ctx values ('E', e), ('M', m);
  assert (select status from erp.cost_months where id = m) = 'draft', 'el parte queda en borrador';
  assert (select count(*) from erp.cost_centers where company_id = e) = 7, '7 centros (01-05, 47, 90)';
  assert (select count(*) from erp.cost_products where company_id = e) = 3, '3 productos';
  assert (select industry from erp.companies where id = e) = 'manufacturing', 'es una fábrica';
end $$;

-- ---------- 1. El cálculo: las cifras del §4 ----------
do $$ declare c jsonb; m uuid := (select v from public.ctx where k = 'M'); s jsonb; begin
  c := erp.cost_month_calc(m);
  assert jsonb_path_query_array(c, '$.products[*].product') = '["R", "V", "P"]', 'productos en su orden';
  assert (c#>>'{products,0,per_box}')::numeric = 32.175, 'R: 32,175 € por caja';
  assert (c#>>'{products,1,per_box}')::numeric = 33.85,  'V: 33,85 € por caja';
  assert (c#>>'{products,2,per_box}')::numeric = 34.75,  'P: 34,75 € por caja';
  assert (c#>>'{products,0,cost}')::numeric = 12870 and (c#>>'{products,1,cost}')::numeric = 10155
     and (c#>>'{products,2,cost}')::numeric = 6950, 'coste de producción por producto';
  assert round((c#>>'{products,0,per_jar}')::numeric, 5) = 2.68125 and round((c#>>'{products,1,per_jar}')::numeric, 5) = 2.82083
     and round((c#>>'{products,2,per_jar}')::numeric, 5) = 2.89583, 'coste por frasco';
  assert (c#>>'{totals,production}')::numeric = 29975, 'coste de producción del mes 29.975';
  assert (c#>>'{totals,materials}')::numeric = 16255 and (c#>>'{totals,conversion}')::numeric = 11470
     and (c#>>'{totals,overhead}')::numeric = 2250, 'materiales 16.255 + conversión 11.470 + generales 2.250';
  assert (c#>>'{totals,outside}')::numeric = 2300, 'no incorporable 2.300';
  assert (c#>>'{totals,analytic}')::numeric = 32275 and (c#>>'{totals,financial}')::numeric = 32275
     and (c#>>'{totals,difference}')::numeric = 0, 'cuadre: 32.275 frente a 32.275';
  assert (c->>'balanced')::boolean, 'el cuadre da 0';
  assert (select jsonb_object_agg(b->>'account', (b->>'financial')::numeric) from jsonb_array_elements(c->'balance') b)
       = '{"601": 11935, "602": 4320, "64": 13100, "628": 1270, "681": 900, "625": 450, "623": 300}'::jsonb, 'el grupo 6 por cuenta (§4.5)';
  -- fase a fase (§4.4): R
  select jsonb_agg((x->>'accumulated')::numeric order by (x->>'step')::int) into s
  from jsonb_array_elements(c->'steps') x where x->>'product' = 'R';
  assert s = '[2500, 7630, 10510, 11870, 12870]'::jsonb, 'R fase a fase: ' || s::text;
  select jsonb_agg((x->>'accumulated')::numeric order by (x->>'step')::int) into s
  from jsonb_array_elements(c->'steps') x where x->>'product' = 'V';
  assert s = '[2400, 6225, 8385, 9405, 10155]'::jsonb, 'V fase a fase: ' || s::text;
  select jsonb_agg((x->>'accumulated')::numeric order by (x->>'step')::int) into s
  from jsonb_array_elements(c->'steps') x where x->>'product' = 'P';
  assert s = '[1600, 4330, 5770, 6450, 6950]'::jsonb, 'P fase a fase: ' || s::text;
  assert (select (x->>'materials')::numeric = 3330 and (x->>'conversion')::numeric = 1800 and (x->>'received')::numeric = 2500
          from jsonb_array_elements(c->'steps') x where x->>'product' = 'R' and x->>'center' = '02'), 'R en el 02: 2.500 + 3.330 + 1.800';
  -- la merma (informativa)
  assert (select jsonb_object_agg(x->>'product', (x->>'cost')::numeric) from jsonb_array_elements(c->'scrap') x)
       = '{"R": 250, "V": 240, "P": 160}'::jsonb, 'merma 250 / 240 / 160';
  assert (select sum((x->>'qty')::numeric) from jsonb_array_elements(c->'scrap') x) = 110, '110 kg de merma';
end $$;

-- ---------- 4a. No se cierra si el cuadre no da 0 ----------
do $$ declare m uuid := (select v from public.ctx where k = 'M'); begin
  reset role;
  update erp.cost_inputs set amount = amount + 10 where month_id = m and description = 'Gestoría';
  set role authenticated;
  assert public.falla(format('select erp.close_cost_month(%L)', m), 'does not balance'), 'con descuadre no se cierra';
  assert (erp.cost_month_calc(m)#>>'{totals,difference}')::numeric = 10, 'el descuadre se ve: 10';
  assert (select (b->>'difference')::numeric from jsonb_array_elements(erp.cost_month_calc(m)->'balance') b where b->>'account' = '623') = 10,
    'la cuenta que descuadra: 623';
  reset role;
  update erp.cost_inputs set amount = amount - 10 where month_id = m and description = 'Gestoría';
  set role authenticated;
end $$;

-- ---------- 2. El cierre: 350 / 712 por 4.023,25 y la PyG de enero ----------
do $$ declare m uuid := (select v from public.ctx where k = 'M'); e uuid := (select v from public.ctx where k = 'E');
  r jsonb; j uuid; begin
  assert public.pyg(e, '2026-01-01', '2026-01-31') = 16585, 'antes del cierre: ventas 48.860 − grupo 6 32.275';
  r := erp.close_cost_month(m);
  assert (r->>'amount')::numeric = 4023.25, 'variación de existencias 4.023,25';
  assert (select status from erp.cost_months where id = m) = 'closed', 'el mes queda cerrado';
  j := (select close_entry_id from erp.cost_months where id = m);
  assert (select sum(l.debit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
          where l.entry_id = j and g.account_no like '350%') = 4023.25, '350 al Debe 4.023,25';
  assert (select sum(l.credit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
          where l.entry_id = j and g.account_no like '712%') = 4023.25, '712 al Haber 4.023,25';
  assert (select count(*) from erp.journal_lines where entry_id = j) = 2, 'dos líneas';
  assert (select posting_date from erp.journal_entries where id = j) = '2026-01-31' and (select status from erp.journal_entries where id = j) = 'posted',
    'contabilizado el 31-01-2026';
  assert public.pyg(e, '2026-01-01', '2026-01-31') = 20608.25, 'la PyG de enero da 20.608,25';
  assert (select jsonb_object_agg(p.code, v.closing_value) from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = m)
       = '{"R": 1608.75, "V": 677.00, "P": 1737.50}'::jsonb, 'existencias finales a precio medio ponderado';
  assert (select jsonb_object_agg(p.code, v.closing_boxes) from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = m)
       = '{"R": 50, "V": 20, "P": 50}'::jsonb, '120 cajas en el almacén';
  assert (select status from erp.case_progress(e) where n = 9) = 'done', 'el paso 9 del caso, hecho';
  -- 4b. no se cierra dos veces; no se cambia el parte cerrado
  assert public.falla(format('select erp.close_cost_month(%L)', m), 'already closed'), 'no se cierra dos veces';
  assert public.falla(format('select erp.save_cost_month(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 1, 'sales', '[]'::jsonb)),
    'closed'), 'un mes cerrado no se cambia';
  -- el asiento no se anula a mano
  assert public.falla(format('select erp.reverse_entry(%L, %L, %L)', j, '2026-01-31', 'x'), 'costing month'), 'no se anula a mano';
end $$;

reset role;
do $$ begin
  assert (select erp.entry_source(x) from erp.journal_entries x
          where x.id = (select close_entry_id from erp.cost_months where id = (select v from public.ctx where k = 'M'))) = 'costs',
    'el asiento sale con su origen: costes';
  assert not erp.entry_is_manual((select close_entry_id from erp.cost_months where id = (select v from public.ctx where k = 'M'))),
    'el asiento del cierre no es manual';
end $$;
set role authenticated;

-- ---------- 5. Un asiento manual a la 350 o a la 712: lo rechaza el control de cuentas ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert (select modules from erp.control_rules where account_prefix = '35') = '{inventory,costs}', 'la 35: existencias y costes';
  assert (select modules from erp.control_rules where account_prefix = '712') = '{inventory,costs}', 'la 712: existencias y costes';
  assert public.falla(format('select public.manual(%L, %L, %L, 100)', e, '35000001', '57200001'), 'controlled'), 'manual a la 350: rechazado';
  assert public.falla(format('select public.manual(%L, %L, %L, 100)', e, '57200001', '71200001'), 'controlled'), 'manual a la 712: rechazado';
end $$;

-- ---------- 3. Reabrir: el asiento anulado y el mes en borrador ----------
do $$ declare m uuid := (select v from public.ctx where k = 'M'); e uuid := (select v from public.ctx where k = 'E'); j uuid; begin
  j := (select close_entry_id from erp.cost_months where id = m);
  perform erp.reopen_cost_month(m);
  assert (select status from erp.cost_months where id = m) = 'draft', 'el mes vuelve a borrador';
  assert (select reversed_by from erp.journal_entries where id = j) is not null, 'el asiento queda anulado';
  assert (select reverse_entry_id from erp.cost_months where id = m) = (select reversed_by from erp.journal_entries where id = j), 'con su contrario';
  assert public.pyg(e, '2026-01-01', '2026-01-31') = 16585, 'la PyG vuelve a la de antes del cierre';
  assert not exists (select 1 from erp.cost_valuations where month_id = m), 'sin valoración';
  assert (select status from erp.case_progress(e) where n = 9) = 'pending', 'el paso 9, pendiente otra vez';
  assert public.falla(format('select erp.reopen_cost_month(%L)', m), 'not closed'), 'no se reabre un borrador';
  -- se puede cerrar otra vez
  perform erp.close_cost_month(m);
  assert public.pyg(e, '2026-01-01', '2026-01-31') = 20608.25, 'cerrado otra vez: 20.608,25';
  perform erp.reopen_cost_month(m);
end $$;

-- ---------- 4c. No se cierra con el inventario del cierre del ejercicio contabilizado ----------
do $$ declare m uuid := (select v from public.ctx where k = 'M'); e uuid := (select v from public.ctx where k = 'E'); begin
  perform erp.post_inventory(jsonb_build_object('company_id', e, 'count_date', '2026-12-31',
    'lines', '[{"account_no": "35000001", "final_value": 1000}]'::jsonb));
  assert public.falla(format('select erp.close_cost_month(%L)', m), 'inventory count'), 'con el inventario contabilizado, no';
  perform erp.cancel_inventory((select id from erp.inventory_counts where company_id = e and status = 'posted'), '2026-12-31');
  perform erp.close_cost_month(m);
  assert (select status from erp.cost_months where id = m) = 'closed', 'deshecho el inventario, se cierra';
end $$;

-- ---------- 6. Otro usuario no lee ni escribe ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare m uuid := (select v from public.ctx where k = 'M'); e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.cost_centers where company_id = e), 'RLS: centros';
  assert not exists (select 1 from erp.cost_products where company_id = e), 'RLS: productos';
  assert not exists (select 1 from erp.cost_months where company_id = e), 'RLS: meses';
  assert not exists (select 1 from erp.cost_inputs where company_id = e), 'RLS: parte';
  assert not exists (select 1 from erp.cost_flows where company_id = e), 'RLS: flujos';
  assert not exists (select 1 from erp.cost_sales where company_id = e), 'RLS: ventas';
  assert not exists (select 1 from erp.cost_valuations where company_id = e), 'RLS: valoración';
  assert public.falla(format('select erp.cost_month_calc(%L)', m), 'not found'), 'no calcula lo de otro';
  assert public.falla(format('select erp.reopen_cost_month(%L)', m), 'not found'), 'no reabre lo de otro';
  assert public.falla(format('select erp.close_cost_month(%L)', m), 'not found'), 'no cierra lo de otro';
  assert public.falla(format('select erp.save_cost_setup(%L::jsonb)', jsonb_build_object('company_id', e, 'products', '[]'::jsonb)), 'permission'),
    'no escribe datos maestros';
  assert public.falla(format('select erp.save_cost_month(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 2)), 'permission'),
    'no escribe partes';
  assert public.falla('insert into erp.cost_sales (month_id, company_id, product_id, boxes) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 1)',
    'permission denied'), 'sin escritura directa';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 7. El modo completo: el mes ya cerrado ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('F', e);
  -- v0.73.0: el caso trae también febrero; en «completo» los dos meses quedan cerrados
  assert (select status from erp.cost_months where company_id = e and year = 2026 and month = 1) = 'closed', 'completo: enero cerrado';
  assert public.pyg(e, '2026-01-01', '2026-01-31') = 20608.25, 'completo: PyG 20.608,25';
  assert (select count(*) from erp.case_progress(e) where status = 'done' and n <= 9) = 9, 'completo: los 9 pasos de enero hechos';
  -- y el caso de siempre sigue cargando
  r := erp.create_case_company('taller_atlantico', 'until_closing');
  assert (r->>'entries')::int > 0, 'el Taller Atlántico sigue cargando';
end $$;

-- ---------- 7b. El borrado completo deja 0 filas ----------
reset role;
do $$ declare e uuid; n int; t text; begin
  foreach e in array array[(select v from public.ctx where k = 'E'), (select v from public.ctx where k = 'F')] loop
    while erp.purge_company_step(e, 5000) > 0 loop end loop;
    perform erp.purge_company_step(e, 5000);
    foreach t in array array['cost_centers', 'cost_products', 'cost_months', 'cost_inputs', 'cost_flows', 'cost_sales', 'cost_valuations'] loop
      execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
      assert n = 0, 'borrado: ' || t;
    end loop;
    assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
  end loop;
end $$;

\echo 'FASE 95 OK · Costes I'
