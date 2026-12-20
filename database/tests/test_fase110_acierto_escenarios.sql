-- =====================================================================
-- PRUEBAS FASE 110 · Pronóstico II: ¿acertó la previsión? Acierto y escenarios
-- (migración 0126 · v0.87.0 · ADR 0098)
-- ---------------------------------------------------------------------
-- Diseño v0.87.0 (20-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo» (la foto del
-- 15-05-2026 ya guardada, las ventas del 16 al 31 de mayo y la nómina de mayo contabilizada):
--   1. el cierre real de mayo: ventas 49.440; coste variable 15.120,00; margen 34.320,00; fijos 15.669,41; finiquito
--      2.956,93; resultado 15.693,66;
--   2. el acierto de la foto del 15-05: error +276,93 (1,76 %); por partidas +408,00 / +131,07; por tipo real 0,
--      comprometido 0, estimado +276,93; por producto −6 / +9 / +3;
--   3. la foto no cambia después de medirla; medirla dos veces da lo mismo;
--   4. escenarios: 14.124,52 / 15.970,59 / 17.683,34; lo real y lo comprometido iguales en los tres; con ritmo −50 % el
--      estimado queda en 0 (nunca negativo); guardar un escenario como foto;
--   5. no se mide una foto de un mes sin cerrar;
--   6. sin asientos nuevos por medir o simular;
--   7. RLS: otra empresa no ve el acierto ni los escenarios; el borrado completo deja 0 filas.
-- El error por tipo y el escenario como funciones puras los comprueba Vitest (tests/forecastAccuracy.test.js).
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
create table public.num (k text primary key, v numeric);
grant all on public.num to authenticated;
create table public.txt (k text primary key, v text);
grant all on public.txt to authenticated;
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
-- Un producto de una lista
create or replace function public.prod(a jsonb, c text) returns jsonb language sql as $$
  select x from jsonb_array_elements(a) x where x->>'product' = c;
$$;
-- Un escenario
create or replace function public.esc(r jsonb, k text) returns jsonb language sql as $$
  select x from jsonb_array_elements(r->'scenarios') x where x->>'key' = k;
$$;
-- Un tipo del reparto del error
create or replace function public.tipo(r jsonb, k text) returns jsonb language sql as $$
  select x from jsonb_array_elements(r->'kinds') x where x->>'kind' = k;
$$;
-- La huella de una foto: sus líneas, tal como están
create or replace function public.huella(run uuid) returns text language sql as $$
  select md5(string_agg(concat_ws('|', line_no, section, concept, account, product, quantity, amount, kind, source), ';' order by line_no))
         || (select md5(concat_ws('|', result, budget_result, summary::text, cutoff_date)) from erp.forecast_runs where id = run)
  from erp.forecast_lines where run_id = run;
$$;
grant execute on function public.prod(jsonb, text), public.esc(jsonb, text), public.tipo(jsonb, text), public.huella(uuid) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, completo ----------
do $$ declare r jsonb; e uuid; run uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  select id into run from erp.forecast_runs where company_id = e and cutoff_date = date '2026-05-15';
  insert into public.ctx values ('E', e), ('F', run);
  insert into public.num values ('entries', (select count(*) from erp.journal_entries where company_id = e));
  insert into public.txt values ('huella', public.huella(run));
  assert run is not null, 'la foto del 15-05 está guardada en el caso';
  assert (select result from erp.forecast_runs where id = run) = 15970.59 and (select scenario from erp.forecast_runs where id = run) = 'base',
    'la foto: 15.970,59, escenario base';
  assert (select sum(quantity) from erp.invoice_lines where company_id = e and product_id is not null) = 800, 'mayo: 800 cajas facturadas';
  assert exists (select 1 from erp.payroll_runs where company_id = e and period = '2026-05-31' and kind = 'monthly' and status = 'posted'),
    'la nómina de mayo, contabilizada';
  assert exists (select 1 from erp.case_entries where company_id = e and n = 36) and exists (select 1 from erp.case_entries where company_id = e and n = 37),
    'pasos 36 y 37 del caso';
  -- cargar otra vez el cierre no duplica nada
  perform erp.forecast_close_case_salsas(e);
  assert (select sum(quantity) from erp.invoice_lines where company_id = e and product_id is not null) = 800
     and (select count(*) from erp.forecast_runs where company_id = e) = 1, 'se puede cargar dos veces';
end $$;

-- ---------- 1. El cierre real de mayo en formato de gestión (§3.1) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.management_close(e, '2026-05-01');
  assert (r->>'closed')::boolean and r->>'state' = 'closed', 'mayo, cerrado';
  assert (public.prod(r->'products', 'R')->>'boxes')::numeric = 440 and (public.prod(r->'products', 'V')->>'boxes')::numeric = 270
     and (public.prod(r->'products', 'P')->>'boxes')::numeric = 90 and (r->>'boxes')::numeric = 800, 'R 440 · V 270 · P 90 = 800 cajas';
  assert (r#>>'{rows,sales}')::numeric = 49440, 'ventas 49.440';
  assert (r#>>'{rows,variable}')::numeric = 15120.00, 'coste variable estándar 15.120,00';
  assert (r#>>'{rows,margin}')::numeric = 34320.00, 'margen 34.320,00';
  assert (r#>>'{rows,fixed}')::numeric = 15669.41, 'fijos reales 15.669,41';
  assert (r#>>'{payroll,total}')::numeric = 14019.41 and (r#>>'{payroll,monthly}')::numeric = 11928.74
     and (r#>>'{payroll,termination}')::numeric = 5047.60, 'la nómina contabilizada 14.019,41 = 11.928,74 + 5.047,60 − 2.956,93 (igual que el borrador)';
  assert (r#>>'{payroll,total}')::numeric = (erp.payroll_preview(e, '2026-05-01')->>'employer_cost')::numeric, 'coincide con el borrador';
  assert (r#>>'{rows,extraordinary}')::numeric = 2956.93, 'finiquito de Luis 2.956,93';
  assert (r#>>'{rows,result}')::numeric = 15693.66, 'resultado real 15.693,66';
  assert not (r#>>'{costing,has_costing}')::boolean, 'mayo no tiene cálculo de costes: se dice';
  -- un mes sin cerrar se puede ver, pero dice que no está cerrado
  r := erp.management_close(e, '2026-06-01');
  assert not (r->>'closed')::boolean and r->>'state' = 'payroll', 'junio: sin nómina, sin cerrar';
end $$;

-- ---------- 2. El acierto de la foto del 15-05 (§3.1 y §3.2) ----------
do $$ declare run uuid := (select v from public.ctx where k = 'F'); r jsonb; begin
  r := erp.forecast_accuracy_calc(run);
  assert (r->>'forecast_result')::numeric = 15970.59 and (r->>'actual_result')::numeric = 15693.66, 'previsión 15.970,59 · real 15.693,66';
  assert (r->>'error')::numeric = 276.93 and (r->>'abs_error')::numeric = 276.93 and (r->>'error_pct')::numeric = 1.76, 'error +276,93 (1,76 %)';
  assert r->>'direction' = 'optimistic', 'la previsión fue algo optimista';
  -- por partidas
  assert (r#>>'{rows,sales,forecast}')::numeric = 49848 and (r#>>'{rows,sales,real}')::numeric = 49440 and (r#>>'{rows,sales,error}')::numeric = 408,
    'ventas +408,00';
  assert (r#>>'{rows,variable,forecast}')::numeric = 15251.07 and (r#>>'{rows,variable,real}')::numeric = 15120 and (r#>>'{rows,variable,error}')::numeric = 131.07,
    'coste variable +131,07';
  assert (r#>>'{rows,margin,error}')::numeric = 276.93 and (r#>>'{rows,fixed,error}')::numeric = 0 and (r#>>'{rows,extraordinary,error}')::numeric = 0,
    'margen +276,93; fijos y finiquito 0';
  assert (r#>>'{rows,result,error_pct}')::numeric = 1.76 and (r#>>'{rows,result,abs_error}')::numeric = 276.93, 'resultado: absoluto y %';
  -- por tipo
  assert (public.tipo(r, 'actual')->>'forecast')::numeric = 16740.45 and (public.tipo(r, 'actual')->>'error')::numeric = 0, 'real 16.740,45: error 0';
  assert (public.tipo(r, 'committed')->>'forecast')::numeric = 10810.50 and (public.tipo(r, 'committed')->>'error')::numeric = 0, 'comprometido 10.810,50: error 0';
  assert (public.tipo(r, 'estimated')->>'forecast')::numeric = 7045.98 and (public.tipo(r, 'estimated')->>'real')::numeric = 6769.05
     and (public.tipo(r, 'estimated')->>'error')::numeric = 276.93 and (public.tipo(r, 'estimated')->>'share')::numeric = 100, 'estimado +276,93: el 100 % del error';
  assert (public.tipo(r, 'fixed')->>'error')::numeric = 0, 'fijos y finiquito, iguales';
  assert (select sum((x->>'error')::numeric) from jsonb_array_elements(r->'kinds') x) = 276.93, 'los tipos suman el error';
  assert r->>'main_kind' = 'estimated', 'el error viene de lo estimado';
  -- partida × tipo
  assert (r#>>'{matrix,sales,estimated,forecast}')::numeric = 10148 and (r#>>'{matrix,sales,estimated,real}')::numeric = 9740,
    'ventas estimadas 10.148 frente a 9.740';
  assert (r#>>'{matrix,variable,estimated,forecast}')::numeric = 3102.02 and (r#>>'{matrix,variable,estimated,real}')::numeric = 2970.95,
    'coste variable 3.102,02 frente a 2.970,95';
  assert (r#>>'{matrix,sales,actual,error}')::numeric = 0 and (r#>>'{matrix,sales,committed,error}')::numeric = 0
     and (r#>>'{matrix,fixed,actual,error}')::numeric = 0 and (r#>>'{matrix,fixed,committed,error}')::numeric = 0, 'lo real y lo comprometido, al céntimo';
  -- por producto (cajas del estimado)
  assert (public.prod(r->'products', 'R')#>>'{forecast,estimated,boxes}')::numeric = 104 and (public.prod(r->'products', 'R')#>>'{real,estimated,boxes}')::numeric = 110
     and (public.prod(r->'products', 'R')->>'estimated_boxes_error')::numeric = -6, 'R: 104 frente a 110 (−6)';
  assert (public.prod(r->'products', 'V')#>>'{forecast,estimated,boxes}')::numeric = 54 and (public.prod(r->'products', 'V')#>>'{real,estimated,boxes}')::numeric = 45
     and (public.prod(r->'products', 'V')->>'estimated_boxes_error')::numeric = 9, 'V: 54 frente a 45 (+9)';
  assert (public.prod(r->'products', 'P')#>>'{forecast,estimated,boxes}')::numeric = 8 and (public.prod(r->'products', 'P')#>>'{real,estimated,boxes}')::numeric = 5
     and (public.prod(r->'products', 'P')->>'estimated_boxes_error')::numeric = 3, 'P: 8 frente a 5 (+3)';
  assert (public.prod(r->'products', 'R')#>>'{real,committed,boxes}')::numeric = 120 and (public.prod(r->'products', 'V')#>>'{real,committed,boxes}')::numeric = 90
     and (public.prod(r->'products', 'P')#>>'{real,committed,boxes}')::numeric = 40, 'los pedidos, entregados completos';
end $$;

-- ---------- 3. Medir no cambia la foto; medir dos veces da lo mismo ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); run uuid := (select v from public.ctx where k = 'F'); m1 jsonb; m2 jsonb; s jsonb; begin
  m1 := erp.measure_forecast(jsonb_build_object('run_id', run));
  assert (m1->>'new')::boolean and (m1->>'error')::numeric = 276.93 and (m1->>'error_pct')::numeric = 1.76, 'la medición se guarda: +276,93 (1,76 %)';
  assert (select actual_result from erp.forecast_accuracy where id = (m1->>'id')::uuid) = 15693.66
     and (select forecast_result from erp.forecast_accuracy where id = (m1->>'id')::uuid) = 15970.59, 'con la previsión y el real';
  assert public.huella(run) = (select v from public.txt where k = 'huella'), 'la foto no cambia después de medirla';
  m2 := erp.measure_forecast(jsonb_build_object('run_id', run));
  assert not (m2->>'new')::boolean and m2->>'id' = m1->>'id' and (m2->>'error')::numeric = 276.93, 'medirla dos veces da lo mismo';
  assert erp.forecast_accuracy_calc(run) = (select detail from erp.forecast_accuracy where id = (m1->>'id')::uuid), 'y el cálculo, igual al guardado';
  assert (select count(*) from erp.forecast_accuracy where run_id = run) = 1, 'una sola medición en el historial';
  s := (select x from jsonb_array_elements(erp.forecast_snapshots(e)->'snapshots') x where x->>'id' = run::text);
  assert s->>'month_state' = 'closed' and (s#>>'{measured,error}')::numeric = 276.93 and (s#>>'{measured,count}')::int = 1, 'la lista de fotos dice su acierto';
end $$;

-- ---------- 4. Escenarios (§3.3) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; k text; b jsonb; x jsonb; f jsonb; s jsonb; run uuid; begin
  r := erp.forecast_scenarios(e, '2026-05-15', '{}');
  assert (r#>>'{params,pace_pct}')::numeric = 10 and (r#>>'{params,price_pct}')::numeric = 0, 'por defecto, ritmo ±10 % y el mismo precio';
  assert (public.esc(r, 'pessimistic')#>>'{rows,result,total}')::numeric = 14124.52, 'pesimista 14.124,52';
  assert (public.esc(r, 'base')#>>'{rows,result,total}')::numeric = 15970.59, 'base 15.970,59';
  assert (public.esc(r, 'optimistic')#>>'{rows,result,total}')::numeric = 17683.34, 'optimista 17.683,34';
  -- ritmo y estimado por producto
  assert (public.prod(public.esc(r, 'pessimistic')->'products', 'R')->>'pace_boxes')::numeric = 201
     and (public.prod(public.esc(r, 'pessimistic')->'products', 'V')->>'pace_boxes')::numeric = 129
     and (public.prod(public.esc(r, 'pessimistic')->'products', 'P')->>'pace_boxes')::numeric = 43, 'pesimista: ritmo 201 / 129 / 43';
  assert (public.prod(public.esc(r, 'pessimistic')->'products', 'R')->>'estimated_boxes')::numeric = 81
     and (public.prod(public.esc(r, 'pessimistic')->'products', 'V')->>'estimated_boxes')::numeric = 39
     and (public.prod(public.esc(r, 'pessimistic')->'products', 'P')->>'estimated_boxes')::numeric = 3, 'pesimista: estimado 81 / 39 / 3';
  assert (public.prod(public.esc(r, 'optimistic')->'products', 'R')->>'pace_boxes')::numeric = 246
     and (public.prod(public.esc(r, 'optimistic')->'products', 'V')->>'pace_boxes')::numeric = 158
     and (public.prod(public.esc(r, 'optimistic')->'products', 'P')->>'pace_boxes')::numeric = 52, 'optimista: ritmo 246 / 158 / 52';
  assert (public.prod(public.esc(r, 'optimistic')->'products', 'R')->>'estimated_boxes')::numeric = 126
     and (public.prod(public.esc(r, 'optimistic')->'products', 'V')->>'estimated_boxes')::numeric = 68
     and (public.prod(public.esc(r, 'optimistic')->'products', 'P')->>'estimated_boxes')::numeric = 12, 'optimista: estimado 126 / 68 / 12';
  assert (public.esc(r, 'pessimistic')#>>'{rows,sales,estimated}')::numeric = 7488 and (public.esc(r, 'base')#>>'{rows,sales,estimated}')::numeric = 10148
     and (public.esc(r, 'optimistic')#>>'{rows,sales,estimated}')::numeric = 12616, 'ventas estimadas 7.488 / 10.148 / 12.616';
  assert (public.esc(r, 'pessimistic')#>>'{rows,margin,estimated}')::numeric = 5199.91 and (public.esc(r, 'base')#>>'{rows,margin,estimated}')::numeric = 7045.98
     and (public.esc(r, 'optimistic')#>>'{rows,margin,estimated}')::numeric = 8758.73, 'margen estimado 5.199,91 / 7.045,98 / 8.758,73';
  -- lo real y lo comprometido no cambian
  b := public.esc(r, 'base');
  foreach k in array array['pessimistic', 'optimistic'] loop
    x := public.esc(r, k);
    assert x#>'{rows,sales,actual}' = b#>'{rows,sales,actual}' and x#>'{rows,sales,committed}' = b#>'{rows,sales,committed}'
       and x#>'{rows,variable,actual}' = b#>'{rows,variable,actual}' and x#>'{rows,variable,committed}' = b#>'{rows,variable,committed}'
       and x#>'{rows,fixed}' = b#>'{rows,fixed}' and x#>'{rows,extraordinary}' = b#>'{rows,extraordinary}', 'real y comprometido iguales: ' || k;
  end loop;
  -- la base es la previsión, tal cual
  f := erp.forecast_month(e, '2026-05-15');
  assert b->'rows' = f->'rows' and b->'products' = f->'products', 'la base es la previsión de la v0.86';
  -- el cierre real, para marcarlo en el abanico: entre el pesimista y la base
  assert r->>'state' = 'closed' and (r#>>'{close,result}')::numeric = 15693.66, 'el cierre real, 15.693,66';
  assert (r#>>'{close,result}')::numeric between (public.esc(r, 'pessimistic')#>>'{rows,result,total}')::numeric and (b#>>'{rows,result,total}')::numeric,
    'cae entre el pesimista y la base';
  -- ritmo −50 %: el estimado queda en 0, nunca negativo
  r := erp.forecast_scenarios(e, '2026-05-15', '{"pace_pct": 50}');
  assert not exists (select 1 from jsonb_array_elements(public.esc(r, 'pessimistic')->'products') p where (p->>'estimated_boxes')::numeric <> 0),
    'con ritmo −50 % el estimado queda en 0';
  assert (public.esc(r, 'pessimistic')#>>'{rows,sales,estimated}')::numeric = 0
     and (public.esc(r, 'pessimistic')#>>'{rows,result,total}')::numeric = 15970.59 - 7045.98, 'resultado sin estimado: 8.924,61';
  assert not exists (select 1 from jsonb_array_elements(r->'scenarios') s2, jsonb_array_elements(s2->'products') p where (p->>'estimated_boxes')::numeric < 0),
    'nunca negativo';
  -- el precio medio de lo estimado: +10 % en el optimista, −10 % en el pesimista
  r := erp.forecast_scenarios(e, '2026-05-15', '{"pace_pct": 0, "price_pct": 10}');
  assert (public.esc(r, 'optimistic')#>>'{rows,sales,estimated}')::numeric = 11162.80 and (public.esc(r, 'pessimistic')#>>'{rows,sales,estimated}')::numeric = 9133.20,
    'precio ±10 %: ventas estimadas 11.162,80 / 9.133,20 (mismas cajas)';
  assert public.falla(format('select erp.forecast_scenarios(%L, %L, %L)', e, '2026-05-15', '{"pace_pct": 120}'), 'between 0'), 'ritmo entre 0 y 100 %';
  assert public.falla(format('select erp.forecast_scenarios(%L, %L, %L)', e, '2026-05-15', '{"price_pct": 60}'), 'between 0'), 'precio entre 0 y 50 %';
  -- un escenario no es una foto, salvo que se guarde
  assert (select count(*) from erp.forecast_runs where company_id = e) = 1, 'simular no guarda fotos';
  s := erp.save_forecast(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15', 'scenario', 'pessimistic', 'pace_pct', 10));
  run := (s->>'id')::uuid;
  assert (s->>'result')::numeric = 14124.52 and s->>'scenario' = 'pessimistic', 'foto del pesimista: 14.124,52';
  assert (select sum(amount) from erp.forecast_lines where run_id = run and section = 'sales' and kind = 'estimated') = 7488, 'con sus líneas del estimado';
  assert (select sum(amount * case when section = 'sales' then 1 else -1 end) from erp.forecast_lines where run_id = run) = 14124.52, 'las líneas suman el resultado';
  assert (erp.forecast_accuracy_calc(run)->>'error')::numeric = 14124.52 - 15693.66, 'y se mide: −1.569,14 (pesimista de más)';
  assert erp.forecast_accuracy_calc(run)->>'direction' = 'pessimistic', 'la foto del pesimista fue pesimista';
  assert public.falla(format('select erp.save_forecast(%L::jsonb)', jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15', 'scenario', 'raro')), 'Unknown scenario'),
    'escenario desconocido';
end $$;

-- ---------- 5. No se mide una foto de un mes sin cerrar ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); s jsonb; begin
  s := erp.save_forecast(jsonb_build_object('company_id', e, 'cutoff_date', '2026-06-15'));
  insert into public.ctx values ('J', (s->>'id')::uuid);
  assert public.falla(format('select erp.forecast_accuracy_calc(%L)', s->>'id'), 'not closed'), 'junio sin nómina: no se mide';
  assert public.falla(format('select erp.measure_forecast(%L::jsonb)', jsonb_build_object('run_id', s->>'id')), 'not closed'), 'ni se guarda la medición';
  assert (select x->>'month_state' from jsonb_array_elements(erp.forecast_snapshots(e)->'snapshots') x where x->>'id' = s->>'id') = 'payroll',
    'la lista dice por qué';
  -- y deja la fecha de corte del caso
  perform erp.save_forecast(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15'));
end $$;

-- ---------- 6. Sin asientos nuevos ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert (select count(*) from erp.journal_entries where company_id = e) = (select v from public.num where k = 'entries'),
    'medir y simular no crean asientos';
end $$;

-- ---------- 7. RLS y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); run uuid := (select v from public.ctx where k = 'F'); begin
  assert not exists (select 1 from erp.forecast_accuracy where company_id = e), 'RLS: otra empresa no ve el acierto';
  assert public.falla(format('select erp.forecast_accuracy_calc(%L)', run), 'not found'), 'ni lo calcula';
  assert public.falla(format('select erp.forecast_scenarios(%L, %L, %L)', e, '2026-05-15', '{}'), 'not found'), 'ni los escenarios';
  assert public.falla(format('select erp.management_close(%L, %L)', e, '2026-05-01'), 'not found'), 'ni el cierre real';
  assert public.falla(format('select erp.measure_forecast(%L::jsonb)', jsonb_build_object('run_id', run)), 'permission'), 'ni mide';
  assert public.falla('insert into erp.forecast_accuracy (run_id, company_id, year, month, cutoff_date, forecast_result, actual_result, error, abs_error, detail)
                       values (gen_random_uuid(), gen_random_uuid(), 2026, 5, current_date, 0, 0, 0, 0, ''{}'')', 'permission denied'), 'sin escritura directa';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; t text; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  foreach t in array array['forecast_runs', 'forecast_lines', 'forecast_accuracy'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'borrado: ' || t;
  end loop;
  assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
end $$;

\echo 'FASE 110 OK · acierto de la previsión y escenarios'
