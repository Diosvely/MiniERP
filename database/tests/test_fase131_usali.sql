-- =====================================================================
-- PRUEBAS FASE 131 · Informe USALI del hotel (migración 0147 · v1.11.0 · ADR 0122)
-- ---------------------------------------------------------------------
--   1. a qué línea y a qué tipo de gasto va cada cuenta;
--   2. el hotel, cargado como la web (8 s por llamada): las cifras de julio y del año, al céntimo;
--   3. EBITDA − amortización − intereses − impuesto = la PyG, los doce meses, el acumulado y con el impuesto contabilizado;
--   4. el GOP es el de «Cuenta por departamentos» más el no-show, y nada más; los indicadores, los de la ficha;
--   5. los anexos: los bloques suman el resultado y cada anexo da la línea del resumen;
--   6. las columnas: sin 2025 no hay año anterior; en 2027, sí;
--   7. la corrección a mano y el presupuesto sin repartir; 8. no crea asientos; 9. una empresa sin departamentos;
--  10. permisos; 11. borrar la empresa.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'hotel@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 9), ('00000000-0000-0000-0000-0000000000b1', 'member', 9)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin execute sql; return false;
exception when others then
  if sqlerrm not like '%' || texto || '%' then raise exception 'Error distinto del esperado (%): %', texto, sqlerrm; end if;
  return true;
end $$;
-- un valor del resumen (línea y columna), de un indicador, de un bloque del anexo y de una cuenta del anexo
create or replace function public.val(j jsonb, k text, c text default 'm') returns numeric language sql immutable as $$ select (x#>>array['values', c])::numeric from jsonb_array_elements(j->'rows') x where x->>'code' = k $$;
create or replace function public.ind(j jsonb, k text, c text default 'm') returns numeric language sql immutable as $$ select (x#>>array['values', c])::numeric from jsonb_array_elements(j->'kpis') x where x->>'code' = k $$;
create or replace function public.blo(j jsonb, k text, c text default 'm') returns numeric language sql immutable as $$ select (x#>>array['values', c])::numeric from jsonb_array_elements(j->'sections') x where x->>'code' = k $$;
create or replace function public.pct(j jsonb, k text, c text default 'm') returns numeric language sql immutable as $$ select (x#>>array['pct', c])::numeric from jsonb_array_elements(j->'sections') x where x->>'code' = k $$;
create or replace function public.sitio(j jsonb, a text) returns text language sql immutable as $$ select concat_ws('/', x->>'line', x->>'section', x->>'manual') from jsonb_array_elements(j->'accounts') x where x->>'account_no' = a $$;
create or replace function public.ficha(j jsonb, k text) returns numeric language sql immutable as $$ select (x->>'value')::numeric from jsonb_array_elements(j->'kpis') x where x->>'code' = k $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. La clasificación ----------
do $$ declare r record; begin
  for r in select * from (values ('64000003', 'undistributed', 'property_maintenance', 'property_maintenance', 'labor'), ('60000001', 'operating', 'food_beverage', 'food_beverage', 'cogs'), ('60200001', 'operating', 'rooms', 'rooms', 'other'),
    ('70500001', 'operating', 'rooms', 'rooms', 'revenue'), ('75900001', 'below_gop', null, 'misc_income', 'revenue'), ('62500001', 'below_gop', null, 'non_operating', 'other'), ('63100001', 'below_gop', null, 'non_operating', 'other'),
    ('62100001', null, null, 'non_operating', 'other'), ('68100001', 'operating', 'rooms', 'depreciation', 'other'), ('66230001', 'below_gop', null, 'interest', 'other'), ('63000000', null, null, 'income_tax', 'other'),
    ('62900001', 'undistributed', null, 'admin_general', 'other'), ('60000001', 'operating', null, 'other_operated', 'cogs'), ('62900001', null, null, 'unassigned', 'other')) z(a, k, l, line, sec) loop
    assert erp.usali_line_of(r.a, r.k, r.l) = r.line and erp.usali_section(r.a, r.line) = r.sec, format('%s: %s %s', r.a, erp.usali_line_of(r.a, r.k, r.l), erp.usali_section(r.a, r.line));
  end loop;
end $$;

-- ---------- 2. El hotel, cargado como la web ----------
set statement_timeout = '8s';
insert into public.ctx select 'H', (erp.create_case_company('cardon_azul', 'full')->>'company_id')::uuid;
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.flash_case_setup(public.e('H')) \g /dev/null
select erp.flash_case_setup(public.e('H')) \g /dev/null
create temp table asientos as select count(*) as n, coalesce(sum(l.debit), 0) as d from erp.journal_entries j join erp.journal_lines l on l.entry_id = j.id where j.company_id = public.e('H');
create temp table usali as select m, erp.usali_statement(public.e('H'), make_date(2026, m, 1)) as s from generate_series(1, 12) m;
create temp table anexos as select l.code, erp.usali_schedule(public.e('H'), '2026-07-01', l.code) as s from erp.usali_lines() l;
set statement_timeout = 0;

do $$ declare h uuid := public.e('H'); s jsonb; r record; begin
  s := erp.usali_statement(h);
  assert s->>'month' = '2026-07-01' and (s->>'ready')::boolean, 'el caso se abre en julio de 2026';
  assert s = (select u.s from usali u where m = 7), 'sin decir el mes, el mismo informe';
  assert (select string_agg(x->>'code', ',' order by o) from jsonb_array_elements(s->'rows') with ordinality z(x, o)) = 'revenue,rooms,food_beverage,other_operated,misc_income,departmental,admin_general,info_telecom,sales_marketing,property_maintenance,utilities,gop,management_fees,non_operating,ebitda,reserve,ebitda_after,depreciation,interest,income_tax,result', 'el orden del sector, sin nada por clasificar';
  -- julio: las cifras del diseño, reales y de presupuesto
  for r in select * from (values ('revenue', 416594.71, 416594.71), ('rooms', 205307.15, 205307.15), ('food_beverage', 10863.01, 18933.67), ('departmental', 216170.16, 224240.82), ('gop', 145182.16, 153252.82), ('non_operating', -3000, -3000),
    ('ebitda', 142182.16, 150252.82), ('reserve', -16663.79, -16663.79), ('ebitda_after', 125518.37, 133589.03), ('depreciation', -40000, -40000), ('interest', -8000, -8000), ('result', 94182.16, 102252.82)) z(k, m, b) loop
    assert public.val(s, r.k) = r.m and public.val(s, r.k, 'mb') = r.b, format('%s: %s y %s', r.k, public.val(s, r.k), public.val(s, r.k, 'mb'));
  end loop;
  assert public.val(s, 'admin_general') + public.val(s, 'info_telecom') + public.val(s, 'sales_marketing') + public.val(s, 'property_maintenance') + public.val(s, 'utilities') = -70988, 'los no distribuidos';
  assert (select (x#>>'{pct,m}')::numeric from jsonb_array_elements(s->'rows') x where x->>'code' = 'gop') = 34.85;
  -- el año
  s := (select u.s from usali u where m = 12);
  for r in select * from (values ('revenue', 4859584.70), ('misc_income', 252.00), ('gop', 1711052.87), ('ebitda', 1675052.87), ('reserve', -194383.40), ('ebitda_after', 1480669.47), ('result', 1099052.87)) z(k, y) loop
    assert public.val(s, r.k, 'ytd') = r.y, format('año, %s: %s', r.k, public.val(s, r.k, 'ytd'));
  end loop;
end $$;

-- ---------- 3 y 4. Contra la PyG, la cuenta por departamentos y la ficha ----------
do $$ declare h uuid := public.e('H'); r record; d jsonb; y jsonb; k jsonb; v_pyg numeric; v_noshow numeric; c text; begin
  for r in select * from usali order by m loop
    d := erp.departmental_pl(h, 2026, r.m); k := erp.hotel_kpis(h, 2026, r.m);
    assert (r.s#>>'{check,m,ok}')::boolean and (r.s#>>'{check,ytd,ok}')::boolean, 'cuadra: ' || (r.s->'check')::text;
    assert public.val(r.s, 'ebitda') + public.val(r.s, 'depreciation') + public.val(r.s, 'interest') + public.val(r.s, 'income_tax') = public.val(r.s, 'result') and public.val(r.s, 'result') = (d#>>'{totals,pyg}')::numeric, 'el resultado del mes ' || r.m;
    -- el no-show del mes, leído del diario
    select coalesce(sum(l.credit - l.debit), 0) into v_noshow from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
      where j.company_id = h and j.status = 'posted' and g.account_no like '75%' and j.posting_date >= make_date(2026, r.m, 1) and j.posting_date < make_date(2026, r.m, 1) + interval '1 month';
    assert public.val(r.s, 'misc_income') = v_noshow and (r.s#>>'{moved,m}')::numeric = v_noshow and public.val(r.s, 'gop') = (d#>>'{totals,gop}')::numeric + v_noshow, 'el GOP del mes ' || r.m;
    foreach c in array array['occupancy', 'adr', 'revpar', 'cpor', 'fb_cost'] loop assert public.ind(r.s, c) is not distinct from public.ficha(k, c), format('%s del mes %s: %s y %s', c, r.m, public.ind(r.s, c), public.ficha(k, c)); end loop;
    if v_noshow = 0 then assert public.ind(r.s, 'goppar') = public.ficha(k, 'goppar') and public.ind(r.s, 'trevpar') = public.ficha(k, 'trevpar'), 'GOPPAR y TRevPAR de la ficha'; end if;
  end loop;
  select f.amount into v_pyg from erp.financial_statement(h, 2026, 'pyg') f where f.code = 'PD';
  select u.s into y from usali u where m = 12;
  assert public.val(y, 'result', 'ytd') = v_pyg and v_pyg = 1099052.87, 'el año, como la PyG: ' || v_pyg;
  assert public.val(y, 'gop', 'ytd') - (erp.departmental_pl(h, 2026, null)#>>'{totals,gop}')::numeric = 252, 'en el año, solo el no-show';
  assert (select sum(public.val(u.s, 'result')) = v_pyg from usali u), 'los doce meses suman el año';
end $$;

-- ---------- 5. Los anexos ----------
do $$ declare s jsonb := (select u.s from usali u where m = 7); x jsonb; r record; c text; begin
  select a.s into x from anexos a where code = 'rooms';
  assert (public.blo(x, 'revenue'), public.blo(x, 'labor'), public.blo(x, 'other')) = (282083.75, 57728.00, 19048.60) and public.blo(x, 'cogs') is null and (x#>>'{result,values,m}')::numeric = 205307.15, 'Habitaciones: ' || (x->'result')::text;
  select a.s into x from anexos a where code = 'food_beverage';
  assert (public.blo(x, 'cogs'), public.pct(x, 'cogs'), public.blo(x, 'cogs', 'mb'), public.pct(x, 'cogs', 'mb')) = (48423.95, 36.00, 40353.29, 30.00), 'la comida: 36 % frente a 30 %';
  assert public.blo(x, 'labor') = 73224 and public.blo(x, 'other') = 2000 and (x->>'families')::int = 1 and (x->>'recipes')::boolean, 'una familia y su escandallo';
  select a.s into x from anexos a where code = 'property_maintenance';
  assert public.blo(x, 'labor') > 0 and x->'sections' @> '[{"code": "labor", "lines": [{"account_no": "64000005"}]}]', 'los sueldos de Mantenimiento, en su personal: ' || (x->'sections')::text;
  for r in select * from anexos where code not in ('unassigned') loop
    foreach c in array array['m', 'mb', 'ytd', 'yb'] loop
      assert coalesce((r.s#>>array['result', 'values', c])::numeric, 0) = coalesce(public.val(s, r.code, c), 0), format('%s, %s: %s y %s', r.code, c, r.s#>>array['result', 'values', c], public.val(s, r.code, c));
      assert coalesce((r.s#>>array['result', 'values', c])::numeric, 0) = coalesce(public.blo(r.s, 'revenue', c), 0) - coalesce(public.blo(r.s, 'cogs', c), 0) - coalesce(public.blo(r.s, 'labor', c), 0) - coalesce(public.blo(r.s, 'other', c), 0), 'los bloques suman: ' || r.code;
    end loop;
  end loop;
  assert not exists (select 1 from anexos a, jsonb_array_elements(a.s->'sections') b where (b#>>'{values,m}')::numeric <> (select sum(coalesce((l#>>'{values,m}')::numeric, 0)) from jsonb_array_elements(b->'lines') l)), 'cada bloque es la suma de sus cuentas';
  assert public.falla(format('select erp.usali_schedule(%L, null, %L)', public.e('H'), 'nada'), 'Unknown line of the USALI statement');
end $$;

-- ---------- 6. Las columnas ----------
do $$ declare h uuid := public.e('H'); s jsonb; begin
  assert (select u.s->'columns' from usali u where m = 7) = '["m", "mb", "ytd", "yb"]', 'sin 2025, sin su columna';
  s := erp.usali_statement(h, '2027-03-01');
  assert s->'columns' @> '["mp", "yp"]' and public.val(s, 'gop', 'yp') = (select public.val(u.s, 'gop', 'ytd') from usali u where m = 3), 'en 2027, el año anterior es 2026: ' || (s->'columns')::text;
  assert not (erp.usali_statement(h, '2027-03-01', false)->'columns' @> '["yp"]'), 'y se puede quitar';
end $$;

-- ---------- 7. Lo que cambia la persona ----------
do $$ declare h uuid := public.e('H'); a jsonb := (select u.s from usali u where m = 7); s jsonb; p jsonb := jsonb_build_object('company_id', h); begin
  assert public.sitio(a, '62900001') = 'rooms/other/false' and public.sitio(a, '64000005') = 'property_maintenance/labor/false', 'de serie';
  perform erp.save_usali_account(p || '{"account_no": "62900001", "line": "property_maintenance", "section": "labor"}');
  s := erp.usali_statement(h);
  assert public.sitio(s, '62900001') = 'property_maintenance/labor/true' and public.val(s, 'rooms') = 211307.15 and public.val(s, 'property_maintenance') = public.val(a, 'property_maintenance') - 6000
     and public.val(s, 'gop') = public.val(a, 'gop') and public.val(s, 'result') = public.val(a, 'result') and (s#>>'{check,m,ok}')::boolean, 'cambia de línea, y el GOP y el resultado no se mueven';
  assert public.val(s, 'rooms', 'mb') = public.val(a, 'rooms', 'mb') + 6000, 'el presupuesto va detrás de su cuenta';
  perform erp.save_usali_account(p || '{"account_no": "62900001"}');
  assert erp.usali_statement(h) = a, 'de vuelta a su sitio';
  assert public.falla(format('select erp.save_usali_account(%L::jsonb)', p || '{"account_no": "57200001", "line": "rooms"}'), 'Choose an income or expense account')
     and public.falla(format('select erp.save_usali_account(%L::jsonb)', p || '{"account_no": "62900001", "line": "unassigned"}'), 'Unknown line')
     and public.falla(format('select erp.save_usali_account(%L::jsonb)', p || '{"account_no": "62900001", "section": "nada"}'), 'Unknown kind of cost')
     and public.falla(format('select erp.save_usali_account(%L::jsonb)', p || '{"account_no": "70500001", "section": "labor"}'), 'has no kind of cost');
  -- una línea del presupuesto sin repartir: se dice, y el resultado del presupuesto no cambia
  perform erp.save_usali_budget(p || '{"concept": "Lavandería", "parts": []}');
  s := erp.usali_statement(h);
  assert jsonb_array_length(a->'budget_free') = 0 and s->'budget_free' @> '[{"concept": "Lavandería"}]' and public.val(s, 'unassigned', 'mb') = -6000 and public.val(s, 'result', 'mb') = public.val(a, 'result', 'mb'), 'sin repartir: ' || (s->'budget_free')::text;
  perform erp.save_usali_budget(p || '{"concept": "Lavandería", "parts": [{"account_no": "62900001", "weight": 1}, {"account_no": "62900002", "weight": 2}]}');
  s := erp.usali_statement(h);
  assert public.val(s, 'rooms', 'mb') = public.val(a, 'rooms', 'mb') + 4000 and public.val(s, 'food_beverage', 'mb') = public.val(a, 'food_beverage', 'mb') - 4000, 'un tercio y dos tercios';
  perform erp.save_usali_budget(p || '{"concept": "Lavandería", "parts": [{"account_no": "62900001"}]}');
  assert erp.usali_statement(h) = a, 'como estaba';
  assert public.falla(format('select erp.save_usali_budget(%L::jsonb)', p || '{"concept": "Nada", "parts": []}'), 'not in the budget')
     and public.falla(format('select erp.save_usali_budget(%L::jsonb)', p || '{"concept": "Lavandería", "parts": [{"account_no": "62900001", "weight": 0}]}'), 'greater than zero');
end $$;

-- ---------- 8. No crea asientos ----------
do $$ begin assert (select format('%s %s', count(*), coalesce(sum(l.debit), 0)) from erp.journal_entries j join erp.journal_lines l on l.entry_id = j.id where j.company_id = public.e('H')) = (select format('%s %s', n, d) from asientos), 'ni un asiento'; end $$;

-- con el impuesto contabilizado (al dotar la RIC se cierra 2026), sigue cuadrando
begin;
do $$ declare h uuid := public.e('H'); s jsonb; begin
  perform erp.hotel_ric_case(h);
  s := erp.usali_statement(h, '2026-12-01');
  assert public.val(s, 'income_tax', 'ytd') < 0 and (s#>>'{check,ytd,ok}')::boolean and public.val(s, 'ebitda', 'ytd') = 1675052.87, 'el impuesto, debajo del EBITDA: ' || (s->'check')::text;
end $$;
rollback;

-- ---------- 9. Una empresa sin departamentos ----------
insert into erp.companies (name, industry, tax_territory, legal_form, control_mode, created_by) values ('Taller de prueba, S. L. (ficticia)', 'services', 'canary_islands', 'sl', 'guided', auth.uid());
insert into public.ctx select 'E', id from erp.companies where name like 'Taller de prueba%';
do $$ begin assert not (erp.usali_statement(public.e('E'))->>'ready')::boolean, 'se dice que faltan los departamentos'; end $$;

-- ---------- 10. Permisos ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false) \gset
do $$ declare h uuid := public.e('H'); begin
  assert (select count(*) from erp.usali_budget_accounts) = 0 and (select count(*) from erp.account_usali_overrides) = 0, 'otra persona no ve nada';
  assert public.falla(format('select erp.usali_statement(%L)', h), 'Company not found') and public.falla(format('select erp.usali_schedule(%L)', h), 'Company not found');
  assert public.falla(format('select erp.save_usali_account(%L::jsonb)', jsonb_build_object('company_id', h, 'account_no', '62900001', 'line', 'rooms')), 'No permission') and public.falla(format('select erp.save_usali_budget(%L::jsonb)', jsonb_build_object('company_id', h)), 'No permission');
  assert public.falla('insert into erp.account_usali_overrides (company_id, gl_account_id) values (gen_random_uuid(), gen_random_uuid())', 'permission denied') and public.falla('update erp.usali_budget_accounts set weight = 1 where true', 'permission denied')
     and public.falla('select erp.usali_case_cardon(null)', 'permission denied') and public.falla('select erp.usali_cells(null, null, false)', 'permission denied');
end $$;
reset role;
do $$ declare v text[] := array['usali_lines', 'usali_line_of', 'usali_section', 'save_usali_account', 'save_usali_budget', 'usali_cells', 'usali_nights', 'usali_month', 'usali_statement', 'usali_schedule', 'usali_case_cardon']; begin
  assert (select count(*) from pg_proc p where p.pronamespace = 'erp'::regnamespace and p.proname = any (v)) = cardinality(v);
  assert not exists (select 1 from pg_proc p where p.pronamespace = 'erp'::regnamespace and p.proname = any (v) and has_function_privilege('anon', p.oid, 'execute')), 'anon no ejecuta nada';
  assert not exists (select 1 from pg_proc p where p.pronamespace = 'erp'::regnamespace and p.proname = any (v) and coalesce(array_to_string(p.proconfig, ','), '') not like '%search_path%'), 'search_path fijo en todas';
  assert (select count(*) from pg_class c where c.relnamespace = 'erp'::regnamespace and c.relname in ('account_usali_overrides', 'usali_budget_accounts') and c.relrowsecurity) = 2, 'RLS';
end $$;

-- ---------- 11. Borrar las empresas ----------
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare c uuid; n int; begin
  foreach c in array array[public.e('E'), public.e('H')] loop
    loop n := erp.delete_company_step(c, 5000); exit when n = 0; end loop;
    assert not exists (select 1 from erp.companies where id = c), 'la empresa se borra';
  end loop;
end $$;
\echo 'FASE 131: OK'
