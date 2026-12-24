-- =====================================================================
-- PRUEBAS FASE 122 · «Cada día es fin de mes» (migración 0138 · v0.99.0 · ADR 0110)
-- ---------------------------------------------------------------------
-- Diseño v0.99.0 (24-12-2026, §6). Con la fábrica de salsas y los cinco casos de negocio:
--   1. las fórmulas puras;  2. preparar los casos no crea asientos ni toca «Presupuesto»;
--   3. Salsas, 15-03-2027: el flash, la cascada y la previsión del margen, exactos (§3);
--   4. los cinco casos, en rojo el día 15 de su mes, y un mes normal todo en verde (§4);
--   5. a mes cerrado, la previsión coincide con lo contabilizado;
--   6. el plan diario suma el del mes;  7. el calendario;  8. los partes y su comprobación;
--   9. errores;  10. RLS;  11. un presupuesto de verdad encima de un plan diario.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'super@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null)
on conflict (user_id) do update set app_role = excluded.app_role, max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create table public.antes (k text primary key, n bigint);
grant all on public.antes to authenticated;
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
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
-- Una métrica del flash: por su clave y su nombre (o su código)
create or replace function public.met(f jsonb, m text, l text default null) returns jsonb language sql immutable as $$
  select x from jsonb_array_elements(f->'metrics') x where x->>'metric' = m and (l is null or l in (x->>'label', x->>'item')) limit 1;
$$;
-- El importe de una causa de la cascada
create or replace function public.causa(f jsonb, m text, l text, c text) returns numeric language sql immutable as $$
  select (y->>'amount')::numeric from jsonb_array_elements(public.met(f, m, l)->'causes') y where y->>'cause' = c limit 1;
$$;
create or replace function public.con(f jsonb, m text, campo text) returns numeric language sql immutable as $$
  select sum((x->>campo)::numeric) from jsonb_array_elements(f->'concepts') x where x->>'metric' = m;
$$;
grant execute on function public.e(text), public.met(jsonb, text, text), public.causa(jsonb, text, text, text), public.con(jsonb, text, text) to authenticated;

\echo '1. Las fórmulas puras'
do $$ declare p jsonb; v record; begin
  p := erp.flash_pace(2000, 850, 9, 11);
  assert p = '{"to_date": 900.00, "compliance": 94.44, "pace": 94.44, "needed": 104.55, "at_pace": 1888.89, "at_plan": 1950.00, "gap": -111.11, "gap_at_plan": -50.00}'::jsonb, p::text;
  p := erp.flash_pace(1000, 480, 9, 11);
  assert (p->>'compliance')::numeric = 106.67 and (p->>'needed')::numeric = 47.27 and (p->>'at_pace')::numeric = 1066.67 and (p->>'at_plan')::numeric = 1030, p::text;
  -- sin días hechos no hay ritmo; sin días que queden no hay ritmo necesario; pasado el plan, hacen falta 0 al día
  p := erp.flash_pace(100, 0, 0, 20); assert p->>'compliance' is null and p->>'pace' is null and (p->>'needed')::numeric = 5, p::text;
  p := erp.flash_pace(100, 90, 20, 0); assert p->>'needed' is null and (p->>'at_plan')::numeric = 90, p::text;
  p := erp.flash_pace(100, 120, 10, 10); assert (p->>'needed')::numeric = 0, p::text;
  -- el semáforo, en sus límites
  assert erp.flash_light('up', 98) = 'green' and erp.flash_light('up', 97.99) = 'amber' and erp.flash_light('up', 90) = 'amber' and erp.flash_light('up', 89.99) = 'red';
  assert erp.flash_light('down', 102) = 'green' and erp.flash_light('down', 110) = 'amber' and erp.flash_light('down', 110.01) = 'red' and erp.flash_light('up', null) = 'none';
  select * into v from erp.flash_variance(1350, 1330, 0.32, 12, 410, 12.5);
  assert v.volume = -76.80 and v.quantity = -187.20 and v.price = 205.00, v::text;
end $$;

\echo '2. Preparar los casos'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
insert into public.ctx select k, (erp.create_case_company(k, 'full')->>'company_id')::uuid
from unnest(array['tajinaste_rojo', 'malpais_cosmetica', 'cardon_azul', 'mareta_alta', 'jable_oscuro', 'salsas_laurisilva']) k;
do $$ begin
  -- a medio cargar, todavía no
  assert (erp.flash_status(public.e('tajinaste_rojo'))->>'loading')::boolean and not (erp.flash_case_setup(public.e('tajinaste_rojo'))->>'ready')::boolean, 'a medio cargar no se prepara';
end $$;
select format('select erp.case_continue(%L, 3)', c.v) from public.ctx c, generate_series(1, 5) order by c.k \gexec
reset role;
insert into public.antes select 'asientos', count(*) from erp.journal_entries;
set role authenticated;
do $$ declare k text; begin
  foreach k in array array['tajinaste_rojo', 'malpais_cosmetica', 'cardon_azul', 'mareta_alta', 'jable_oscuro', 'salsas_laurisilva'] loop
    assert (erp.flash_status(public.e(k))->>'can_setup')::boolean, k;
    assert (erp.flash_case_setup(public.e(k))->>'ready')::boolean, k;
    assert (erp.flash_case_setup(public.e(k))->>'ready')::boolean, k || ' (dos veces)';
    assert not (erp.flash_status(public.e(k))->>'can_setup')::boolean, k;
  end loop;
end $$;
reset role;
do $$ begin
  assert (select count(*) from erp.journal_entries) = (select n from public.antes where k = 'asientos'), 'preparar el plan diario no crea asientos';
  assert (select count(*) from erp.budget_models where purpose = 'daily') = 5 and not exists (select 1 from erp.budget_cash_lines l join erp.budget_models b on b.id = l.model_id where b.purpose = 'daily');
end $$;
set role authenticated;
do $$ declare g jsonb; begin
  -- «Presupuesto» sigue enseñando solo el de 2027
  g := erp.budget_model_get(public.e('cardon_azul'));
  assert g#>>'{model,year}' = '2027' and jsonb_array_length(g->'years') = 1, g->>'years';
end $$;

\echo '3. Salsas, 15 de marzo de 2027: exacto'
do $$ declare f jsonb; c jsonb; m jsonb; x jsonb; begin
  f := erp.daily_flash(public.e('salsas_laurisilva'));   -- la fecha del caso
  assert f->>'date' = '2027-03-15' and f->>'data_date' = '2027-03-14' and f->>'month' = '2027-03-01' and f->>'engine' = 'factory', f->>'date';
  assert f->'days' @> '{"done": 9, "left": 11}'::jsonb and (f#>>'{days,elapsed}')::numeric = 9, f->>'days';
  x := public.met(f, 'boxes', 'Mojo rojo');
  assert x->>'light' = 'amber' and (x->>'plan')::numeric = 2000 and (x->>'actual')::numeric = 850, x::text;
  assert x->'pace' = '{"to_date": 900.00, "compliance": 94.44, "pace": 94.44, "needed": 104.55, "at_pace": 1888.89, "at_plan": 1950.00, "gap": -111.11, "gap_at_plan": -50.00}'::jsonb, x->>'pace';
  x := public.met(f, 'boxes', 'Mojo verde');
  assert x->>'light' = 'green' and x->'pace' @> '{"to_date": 450.00, "compliance": 106.67, "pace": 53.33, "needed": 47.27, "at_pace": 1066.67, "at_plan": 1030.00, "gap": 66.67}'::jsonb, x::text;
  x := public.met(f, 'fixed', 'Publicidad'); assert x->>'light' = 'red' and (x->>'ratio')::numeric = 120, x::text;
  x := public.met(f, 'hours'); assert x->>'light' = 'green' and (x->>'actual')::numeric = 410 and (x#>>'{pace,to_date}')::numeric = 432, x::text;
  -- la pimienta: menos kilos que el plan, pero más cara. Manda la peor lectura
  x := public.met(f, 'material', 'Pimienta'); assert x->>'light' = 'amber' and (x->>'ratio')::numeric = 97.22 and (x->>'eur_ratio')::numeric = 102.08, x::text;
  -- lo rojo, primero
  assert f#>>'{metrics,0,light}' = 'red' and f#>>'{metrics,6,light}' = 'green' and f->'lights' = '{"red": 1, "amber": 4, "green": 2, "none": 0}'::jsonb, f->>'lights';

  c := erp.flash_cascade(public.e('salsas_laurisilva'), '2027-03-15');
  assert public.causa(c, 'hours', null, 'volume') = -76.80 and public.causa(c, 'hours', null, 'productivity') = -187.20 and public.causa(c, 'hours', null, 'rate') = 205.00 and (public.met(c, 'hours')->>'total')::numeric = -59.00, public.met(c, 'hours')::text;
  assert public.causa(c, 'material', 'Pimienta', 'volume') = -240 and public.causa(c, 'material', 'Pimienta', 'quantity') = 120 and public.causa(c, 'material', 'Pimienta', 'price') = 210 and (public.met(c, 'material', 'Pimienta')->>'total')::numeric = 90;
  assert public.causa(c, 'material', 'Hierbas', 'volume') = 90 and public.causa(c, 'material', 'Hierbas', 'quantity') = 10 and public.causa(c, 'material', 'Hierbas', 'price') = 0 and (public.met(c, 'material', 'Hierbas')->>'total')::numeric = 100;
  assert public.causa(c, 'variable', 'Energía', 'volume') = -10 and public.causa(c, 'variable', 'Energía', 'spending') = 35;
  assert public.causa(c, 'fixed', 'Publicidad', 'spent') = 900 and public.causa(c, 'fixed', 'Publicidad', 'committed') = 300 and (public.met(c, 'fixed', 'Publicidad')->>'total')::numeric = 200;

  m := erp.flash_margin_forecast(public.e('salsas_laurisilva'), '2027-03-15');
  assert public.con(m, 'sales', 'forecast') = 33700 and public.con(m, 'sales', 'gap') = -300, m::text;
  assert public.con(m, 'labour', 'plan') = 11520 and public.con(m, 'labour', 'forecast') = 11461 and public.con(m, 'labour', 'gap') = -59;
  assert public.con(m, 'materials', 'forecast') = 12790 and public.con(m, 'materials', 'gap') = 190;
  assert public.con(m, 'variable', 'forecast') = 1525 and public.con(m, 'fixed', 'forecast') = 1200;
  assert (m->>'plan')::numeric = 7380 and (m->>'forecast')::numeric = 6724 and (m->>'gap')::numeric = -656, m->>'forecast';
end $$;

\echo '4. Los cinco casos: en rojo el día 15 de su mes; un mes normal, todo en verde'
do $$ declare f jsonb; m jsonb; r record; x jsonb; begin
  for r in select * from (values
      ('tajinaste_rojo', date '2026-08-15', 'shrinkage', 'FRE', date '2026-03-15'), ('cardon_azul', '2026-07-15', 'food_cost', 'all', '2026-06-15'), ('malpais_cosmetica', '2026-11-15', 'contribution', 'all', '2026-04-15'),
      ('mareta_alta', '2026-02-15', 'overdue', 'all', '2026-06-15'), ('jable_oscuro', '2026-09-15', 'expected_cost', 'OBRAB', '2026-05-15')) t(k, dia, metrica, que, normal) loop
    f := erp.daily_flash(public.e(r.k));
    assert (f->>'date')::date = r.dia and public.met(f, r.metrica, r.que)->>'light' = 'red', r.k || ': ' || coalesce(public.met(f, r.metrica, r.que)::text, 'sin métrica');
    assert (erp.flash_margin_forecast(public.e(r.k), r.dia)->>'gap')::numeric < 0, r.k;
    f := erp.daily_flash(public.e(r.k), r.normal);
    assert (f#>>'{lights,red}')::int = 0 and (f#>>'{lights,amber}')::int = 0 and (f#>>'{lights,none}')::int = 0 and (f#>>'{lights,green}')::int > 0, r.k || ' en un mes normal: ' || (f->>'lights');
  end loop;
  -- las cifras del ADR 0110, tal como salen
  x := public.met(erp.daily_flash(public.e('tajinaste_rojo')), 'shrinkage', 'FRE'); assert (x->>'actual')::numeric = 6000 and (x#>>'{pace,to_date}')::numeric = 1239.88 and (x->>'ratio')::numeric = 483.92, x::text;
  -- el coste de la comida solo se sabe con el recuento del 31: sale marcado como dato posterior
  x := public.met(erp.daily_flash(public.e('cardon_azul')), 'food_cost'); assert (x->>'actual')::numeric = 36 and (x->>'plan')::numeric = 30 and x->>'data_date' = '2026-07-31' and (x->>'late')::boolean, x::text;
  x := public.met(erp.daily_flash(public.e('malpais_cosmetica')), 'contribution'); assert (x->>'plan')::numeric = 10.13 and (x->>'actual')::numeric = 6.79 and not (x->>'late')::boolean, x::text;
  -- la revisión: 9.000 de 9.900 es el 90,91 %, ámbar con los umbrales del diseño. Lo rojo es el cliente que no paga
  f := erp.daily_flash(public.e('mareta_alta'));
  assert (public.met(f, 'overdue')->>'actual')::numeric = 963 and public.met(f, 'realization', 'REVIS')->>'light' = 'amber' and (public.met(f, 'realization', 'REVIS')->>'actual')::numeric = 90.91, f::text;
  x := public.met(erp.daily_flash(public.e('jable_oscuro')), 'expected_cost', 'OBRAB'); assert (x->>'actual')::numeric = 320000 and (x->>'plan')::numeric = 270000 and (x->>'ratio')::numeric = 118.52, x::text;
  assert (erp.flash_margin_forecast(public.e('tajinaste_rojo'), '2026-08-15')->>'forecast')::numeric = 15280.43 and (erp.flash_margin_forecast(public.e('cardon_azul'), '2026-07-15')->>'forecast')::numeric = 100481.57
     and (erp.flash_margin_forecast(public.e('malpais_cosmetica'), '2026-11-15')->>'forecast')::numeric = 44626.46 and (erp.flash_margin_forecast(public.e('mareta_alta'), '2026-02-15')->>'forecast')::numeric = -6563.00
     and (erp.flash_margin_forecast(public.e('jable_oscuro'), '2026-09-15')->>'forecast')::numeric = -25152.78, 'las previsiones del ADR 0110';
end $$;

\echo '5. A mes cerrado, la previsión es lo contabilizado (hotel, julio y agosto; asesoría, febrero)'
reset role;
do $$ declare r record; v numeric; begin
  for r in select * from (values ('cardon_azul', 7), ('cardon_azul', 8), ('mareta_alta', 2)) t(k, m) loop
    select sum(l.credit - l.debit) into v from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where j.company_id = public.e(r.k) and j.status = 'posted' and j.entry_type = 'normal' and g.account_no ~ '^[67]' and g.account_no !~ '^630' and date_trunc('month', j.posting_date) = make_date(2026, r.m, 1);
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', true);
    assert (erp.flash_margin_forecast(public.e(r.k), make_date(2026, r.m + 1, 1))->>'forecast')::numeric = v, format('%s, mes %s: contabilizado %s', r.k, r.m, v);
  end loop;
end $$;
set role authenticated;

\echo '6. El plan diario suma el del mes'
do $$ declare p jsonb; r record; x jsonb; n int; begin
  for r in select * from (values ('salsas_laurisilva', date '2027-03-15'), ('tajinaste_rojo', '2026-08-15'), ('cardon_azul', '2026-07-01'), ('malpais_cosmetica', '2026-11-30'), ('mareta_alta', '2026-02-15'), ('jable_oscuro', '2026-09-15')) t(k, dia) loop
    p := erp.daily_plan(public.e(r.k), r.dia); n := 0;
    assert p->>'month' = to_char(r.dia, 'YYYY-MM-01'), p->>'month';
    for x in select * from jsonb_array_elements(p->'rows') loop
      n := n + 1;
      assert (select sum(v::numeric) from jsonb_array_elements_text(x->'days') v) = (x->>'plan')::numeric, r.k || ' ' || (x->>'metric') || ' no suma el mes';
    end loop;
    assert n > 0, r.k;
  end loop;
  p := erp.daily_plan(public.e('salsas_laurisilva'), '2027-03-15');
  select y into x from jsonb_array_elements(p->'rows') y where y->>'metric' = 'boxes' and y->>'label' = 'Mojo rojo';
  assert (x->'days'->>0)::numeric = 0 and (x->'days'->>1)::numeric = 100 and (x->'days'->>5)::numeric = 0 and (x->'days'->>24)::numeric = 0, x::text;
  -- el último día laborable absorbe el redondeo: 9.600 ÷ 31 días de julio no es exacto
  select y into x from jsonb_array_elements(erp.daily_plan(public.e('cardon_azul'), '2026-07-15')->'rows') y where y->>'metric' = 'food_beverage' and y->>'kind' = 'metric';
  assert (x->'days'->>30)::numeric <> (x->'days'->>0)::numeric and abs((x->'days'->>30)::numeric - (x->'days'->>0)::numeric) < 1, x::text;
end $$;

\echo '7. El calendario'
do $$ declare c jsonb; f jsonb; begin
  -- las plantillas: el sábado del comercio vale 1,3; el domingo de la asesoría, 0; el hotel, todos los días
  assert (select weight from erp.calendar_template('retail', 2026) where day = '2026-08-08') = 1.3 and (select weight from erp.calendar_template('retail', 2026) where day = '2026-12-25') = 0;
  assert (select weight from erp.calendar_template('services', 2026) where day = '2026-08-09') = 0 and (select count(*) from erp.calendar_template('hotel', 2026) where weight = 1) = 365;
  assert (select not working and note = 'Jueves Santo' from erp.calendar_template('factory', 2027) where day = '2027-03-25');
  c := erp.calendar_year(public.e('salsas_laurisilva'), 2027);
  assert jsonb_array_length(c->'days') = 365 and c->>'template' = 'factory' and (select sum((x->>'weight')::numeric) from jsonb_array_elements(c->'days') x where x->>'day' like '2027-03%') = 20, 'marzo de 2027 tiene 20 días de trabajo';
  -- un día con peso 0 no cuenta ni como hecho ni como día que queda
  perform erp.save_calendar_day(jsonb_build_object('company_id', public.e('salsas_laurisilva'), 'date', '2027-03-22', 'weight', 0, 'note', 'Puente'));
  assert erp.daily_flash(public.e('salsas_laurisilva'), '2027-03-15')->'days' @> '{"done": 9, "left": 10}'::jsonb;
  -- medio día: pesa la mitad
  perform erp.save_calendar_day(jsonb_build_object('company_id', public.e('salsas_laurisilva'), 'date', '2027-03-22', 'weight', 0.5));
  f := erp.daily_flash(public.e('salsas_laurisilva'), '2027-03-15');
  assert f->'days' @> '{"done": 9, "left": 11}'::jsonb and (f#>>'{days,remaining}')::numeric = 10.5, f->>'days';
  perform erp.save_calendar_day(jsonb_build_object('company_id', public.e('salsas_laurisilva'), 'date', '2027-03-22', 'weight', 1));
  -- el día 1 del mes siguiente se ve el mes cerrado
  assert erp.daily_flash(public.e('salsas_laurisilva'), '2027-04-01')->>'month' = '2027-03-01' and (erp.daily_flash(public.e('salsas_laurisilva'), '2027-04-01')#>>'{days,left}')::int = 0;
  -- poner la plantilla de un año sustituye lo que hubiera
  c := erp.calendar_default(public.e('mareta_alta'), 2026);
  assert c->>'template' = 'services' and (c->>'working_days')::int = 252, c::text;
  assert (erp.calendar_default(public.e('mareta_alta'), 2026)->>'working_days')::int = 252;
  -- los umbrales son un parámetro
  perform erp.save_flash_settings(jsonb_build_object('company_id', public.e('mareta_alta'), 'green_min', 98, 'amber_min', 92, 'cost_green', 102, 'cost_red', 110));
  assert public.met(erp.daily_flash(public.e('mareta_alta')), 'realization', 'REVIS')->>'light' = 'red', 'con el ámbar en 92, la revisión sale en rojo';
  perform erp.save_flash_settings(jsonb_build_object('company_id', public.e('mareta_alta'), 'green_min', 98, 'amber_min', 90, 'cost_green', 102, 'cost_red', 110));
end $$;

\echo '8. Los partes: sin asientos, con su aviso y su comprobación'
do $$ declare s uuid := public.e('salsas_laurisilva'); r uuid; v uuid; p uuid; x jsonb; c jsonb; begin
  select id into r from erp.cost_products where company_id = s and code = 'R'; select id into v from erp.cost_products where company_id = s and code = 'V'; select id into p from erp.cost_products where company_id = s and code = 'P';
  -- un parte en un día no laborable avisa, no falla
  x := erp.save_production_report(jsonb_build_object('company_id', s, 'date', '2027-03-20', 'products', jsonb_build_array(jsonb_build_object('product_id', r, 'boxes', 10, 'hours', 3, 'hour_cost', 12.5)), 'costs', '[{"concept": "Publicidad", "amount": 300}]'::jsonb));
  assert x->'warnings' = '["non_working_day"]'::jsonb, x::text;
  x := erp.save_production_report(jsonb_build_object('company_id', s, 'date', '2027-03-20', 'products', jsonb_build_array(jsonb_build_object('product_id', p, 'boxes', 10)), 'costs', '[{"concept": "Publicidad", "amount": 300}]'::jsonb));
  assert x->'warnings' = '["non_working_day", "not_in_plan"]'::jsonb and (select count(*) from erp.production_reports where company_id = s and report_date = '2027-03-20') = 1, 'el segundo parte sustituye al primero';
  perform erp.delete_production_report(s, '2027-03-20');
  -- enero de 2026: el parte mensual de costes dice las cajas; los partes diarios, si no suman lo mismo, avisan
  select jsonb_object_agg(z->>'label', (z->>'erp')::numeric) into c from jsonb_array_elements(erp.production_reports_check(s, 2026, 1)->'rows') z where z->>'kind' = 'boxes';
  perform erp.save_production_report(jsonb_build_object('company_id', s, 'date', '2026-01-15', 'products', jsonb_build_array(
    jsonb_build_object('product_id', r, 'boxes', c->'Mojo rojo', 'hours', 100, 'materials', '[{"concept": "Aceite", "kg": 50, "price": 4}]'::jsonb), jsonb_build_object('product_id', v, 'boxes', c->'Mojo verde'), jsonb_build_object('product_id', p, 'boxes', c->'Mojo picón'))));
  x := erp.production_reports_check(s, 2026, 1);
  assert (select count(*) from jsonb_array_elements(x->'rows') z where z->>'kind' = 'boxes' and z->>'status' = 'ok') = 3 and (x->>'warnings')::int = 0, x::text;
  perform erp.save_production_report(jsonb_build_object('company_id', s, 'date', '2026-01-15', 'products', jsonb_build_array(jsonb_build_object('product_id', r, 'boxes', (c->>'Mojo rojo')::numeric - 5), jsonb_build_object('product_id', v, 'boxes', c->'Mojo verde'), jsonb_build_object('product_id', p, 'boxes', c->'Mojo picón'))));
  x := erp.production_reports_check(s, 2026, 1);
  assert (x->>'warnings')::int = 1 and (select (z->>'difference')::numeric from jsonb_array_elements(x->'rows') z where z->>'status' = 'warning') = -5, x::text;
  -- marzo de 2027 aún no tiene cierre de costes, nómina ni vales: no se puede comprobar todavía
  x := erp.production_reports_check(s, 2027, 3);
  assert (x->>'warnings')::int = 0 and (select bool_and(z->>'status' = 'pending') from jsonb_array_elements(x->'rows') z), x::text;
  -- la hoja del mes
  x := erp.production_reports_month(s, 2027, 3);
  assert jsonb_array_length(x->'reports') = 18 and jsonb_array_length(x->'plan') = 7 and jsonb_array_length(x->'days') = 31, x::text;
end $$;
-- las horas con la nómina de abril y los kilos con los vales del almacén
do $$ declare s uuid := public.e('salsas_laurisilva'); r uuid; x jsonb; q record; begin
  select id into r from erp.cost_products where company_id = s and code = 'R';
  select date_trunc('month', m.move_date)::date as mes, z.name, sum(-m.qty) as kg into q from erp.stock_moves m join erp.materials z on z.id = m.material_id where m.company_id = s and m.kind in ('issue', 'return') group by 1, 2 limit 1;
  assert q.kg > 0, 'el caso tiene vales de almacén';
  perform erp.save_production_report(jsonb_build_object('company_id', s, 'date', q.mes + 14, 'products', jsonb_build_array(jsonb_build_object('product_id', r, 'boxes', 1, 'hours', 1, 'materials', jsonb_build_array(jsonb_build_object('concept', q.name, 'kg', q.kg, 'price', 1))))));
  x := erp.production_reports_check(s, extract(year from q.mes)::int, extract(month from q.mes)::int);
  assert (select z->>'status' from jsonb_array_elements(x->'rows') z where z->>'kind' = 'material') = 'ok' and (select z->>'status' from jsonb_array_elements(x->'rows') z where z->>'kind' = 'hours') = 'warning', x::text;
end $$;
reset role;
do $$ begin assert (select count(*) from erp.journal_entries) = (select n from public.antes where k = 'asientos'), 'los partes no crean asientos'; end $$;
set role authenticated;

\echo '9. Errores'
do $$ declare s uuid := public.e('salsas_laurisilva'); begin
  assert public.falla(format('select erp.daily_flash(%L, %L)', s, '2028-05-10'), 'There is no plan for 05/2028');
  assert public.falla(format('select erp.daily_plan(%L, %L)', public.e('cardon_azul'), '2025-05-10'), 'There is no plan for 05/2025');
  assert public.falla(format('select erp.save_production_report(%L)', jsonb_build_object('company_id', s, 'date', '2027-03-15', 'products', '[]'::jsonb)), 'at least one product');
  assert public.falla(format('select erp.save_production_report(%L)', jsonb_build_object('company_id', s, 'products', '[{}]'::jsonb)), 'Choose the day');
  assert public.falla(format('select erp.save_production_report(%L)', jsonb_build_object('company_id', s, 'date', '2027-03-15', 'products', jsonb_build_array(jsonb_build_object('product_id', public.e('cardon_azul'), 'boxes', 1)))), 'not of this company');
  assert public.falla(format('select erp.save_production_report(%L)', jsonb_build_object('company_id', s, 'date', '2027-03-15', 'products', jsonb_build_array(jsonb_build_object('product_id', (select id from erp.cost_products where company_id = s and code = 'R'), 'boxes', -1)))), 'cannot be negative');
  assert public.falla(format('select erp.delete_production_report(%L, %L)', s, '2027-03-31'), 'no report for that day');
  assert public.falla(format('select erp.save_calendar_day(%L)', jsonb_build_object('company_id', s, 'date', '2027-03-15', 'weight', 11)), 'from 0 to 10');
  assert public.falla(format('select erp.calendar_default(%L, 2027, %L)', s, 'otra'), 'Unknown calendar template');
  assert public.falla(format('select erp.save_flash_settings(%L)', jsonb_build_object('company_id', s, 'green_min', 90, 'amber_min', 98, 'cost_green', 102, 'cost_red', 110)), 'not in order');
end $$;

\echo '10. RLS: quien no es de la empresa no ve ni toca nada'
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare s uuid := public.e('salsas_laurisilva'); q text; begin
  assert (select count(*) from erp.production_reports) = 0 and (select count(*) from erp.operating_plan_lines) = 0 and (select count(*) from erp.daily_costs) = 0 and (select count(*) from erp.work_calendars) = 0 and (select count(*) from erp.flash_settings) = 0;
  foreach q in array array['select erp.daily_flash(%L)', 'select erp.flash_cascade(%L, ''2027-03-15'')', 'select erp.flash_margin_forecast(%L, ''2027-03-15'')', 'select erp.daily_plan(%L, ''2027-03-15'')', 'select erp.calendar_year(%L, 2027)',
                           'select erp.production_reports_month(%L, 2027, 3)', 'select erp.production_reports_check(%L, 2027, 3)', 'select erp.flash_status(%L)'] loop
    assert public.falla(format(q, s), 'no permission'), q;
  end loop;
  assert public.falla(format('select erp.flash_case_setup(%L)', s), 'No permission') and public.falla(format('select erp.calendar_default(%L, 2027)', s), 'No permission') and public.falla(format('select erp.delete_production_report(%L, %L)', s, '2027-03-02'), 'No permission');
  assert public.falla(format('select erp.save_production_report(%L)', jsonb_build_object('company_id', s, 'date', '2027-03-15')), 'No permission') and public.falla(format('select erp.save_calendar_day(%L)', jsonb_build_object('company_id', s, 'date', '2027-03-15', 'weight', 1)), 'No permission');
  assert public.falla(format('insert into erp.daily_costs (company_id, cost_date, concept, amount) values (%L, %L, %L, 1)', s, '2027-03-15', 'x'), 'permission denied');
  assert public.falla(format('select erp.flash_case_fill(%L)', s), 'permission denied') and public.falla(format('select erp.flash_model_lines(%L, 2026, 1)', s), 'permission denied');
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

\echo '11. Guardar un presupuesto de verdad en un año que solo tenía plan diario'
do $$ declare h jsonb; g jsonb; begin
  select assumptions into h from erp.budget_models where company_id = public.e('cardon_azul') and year = 2026;
  perform erp.save_budget_model(jsonb_build_object('company_id', public.e('cardon_azul'), 'year', 2026, 'engine', 'hotel', 'assumptions', h));
  g := erp.budget_model_get(public.e('cardon_azul'), 2026);
  assert g#>>'{model,purpose}' = 'budget' and jsonb_array_length(g->'years') = 2, g->>'years';
  assert public.met(erp.daily_flash(public.e('cardon_azul')), 'food_cost')->>'light' = 'red', 'el plan diario sigue saliendo del presupuesto';
end $$;
reset role;
\echo 'FASE 122 OK'
