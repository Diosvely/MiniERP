-- =====================================================================
-- PRUEBAS FASE 106 · Costes IX: costes ABC (por actividades) en la imprenta (migración 0122 · v0.83.0 · ADR 0094)
-- ---------------------------------------------------------------------
-- Diseño v0.83.0 (17-12-2026). Con el caso «Imprenta Tabaiba Azul, S. L. (ficticia)», mayo de 2026:
--   1. coste por inductor: 100 / 10 / 10 / 150;
--   2. asignado: P-101 2.450 · P-102 1.450 · P-103 2.750 (6.650); capacidad no usada 1.300; cuadre 7.950;
--   3. pedidos con ABC: 6.700 / 3.850 / 8.100; márgenes 2.800 (29,5 %) y 950 (19,8 %); quién está sobre o subcosteado;
--   4. conciliación: 19.950 con los dos métodos;
--   5. sin asientos nuevos: la 330 sigue en 8.550 y el resultado contable en 1.400;
--   6. una actividad con más consumo que el normal: se calcula sobre la real y su capacidad no usada es 0;
--   7. aviso: actividades que no suman los indirectos reales;
--   8. rechazos al guardar; «hasta el cierre» también trae el ABC;
--   9. RLS: otra empresa no ve el ABC;
--  10. las funciones puras.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'abc@test.local'),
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
-- Un dato de un pedido o de una actividad en el ABC del mes
create or replace function public.ped(m jsonb, c text, campo text) returns numeric language sql immutable as $$
  select (o->>campo)::numeric from jsonb_array_elements(m->'orders') o where o->>'code' = c;
$$;
create or replace function public.act(m jsonb, c text, campo text) returns numeric language sql immutable as $$
  select (a->>campo)::numeric from jsonb_array_elements(m->'activities') a where a->>'code' = c;
$$;
grant execute on function public.ped(jsonb, text, text), public.act(jsonb, text, text) to authenticated;
create or replace function public.saldo(e uuid, p text) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = e and j.status = 'posted' and g.account_no like p || '%';
$$;
grant execute on function public.saldo(uuid, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1 a 4. Coste por inductor, asignado, capacidad no usada, pedidos y conciliación ----------
do $$ declare r jsonb; e uuid; m jsonb; n_entries int; begin
  r := erp.create_case_company('imprenta_tabaiba', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  n_entries := (select count(*) from erp.journal_entries where company_id = e);
  m := erp.abc_month(e, 2026, 5);
  -- 1. coste por inductor
  assert public.act(m, 'PLANCHAS', 'rate') = 100 and public.act(m, 'IMPRIMIR', 'rate') = 10
     and public.act(m, 'ACABADO', 'rate') = 10 and public.act(m, 'GESTION', 'rate') = 150, 'coste por inductor 100 / 10 / 10 / 150';
  -- 2. asignado y capacidad no usada
  assert public.ped(m, 'P-101', 'overhead_abc') = 2450 and public.ped(m, 'P-102', 'overhead_abc') = 1450
     and public.ped(m, 'P-103', 'overhead_abc') = 2750, 'asignado 2.450 / 1.450 / 2.750';
  assert (m#>>'{totals,assigned}')::numeric = 6650 and (m#>>'{totals,unused}')::numeric = 1300, 'asignado 6.650 y no usada 1.300';
  assert public.act(m, 'PLANCHAS', 'unused') = 400 and public.act(m, 'IMPRIMIR', 'unused') = 400
     and public.act(m, 'ACABADO', 'unused') = 200 and public.act(m, 'GESTION', 'unused') = 300, 'no usada 400 / 400 / 200 / 300';
  assert (m#>>'{totals,assigned}')::numeric + (m#>>'{totals,unused}')::numeric = 7950
     and (m#>>'{totals,real_overhead}')::numeric = 7950 and (m#>>'{totals,matches_real}')::boolean and m->>'warning' is null, 'cuadre 7.950';
  assert (m#>>'{orders,1,activities,PLANCHAS,amount}')::numeric = 600, 'P-102: 6 preparaciones × 100';
  -- 3. pedidos con ABC frente al tradicional
  assert public.ped(m, 'P-101', 'overhead_traditional') = 2800 and public.ped(m, 'P-102', 'overhead_traditional') = 1200
     and public.ped(m, 'P-103', 'overhead_traditional') = 3200, 'tradicional 2.800 / 1.200 / 3.200';
  assert public.ped(m, 'P-101', 'cost_abc') = 6700 and public.ped(m, 'P-102', 'cost_abc') = 3850 and public.ped(m, 'P-103', 'cost_abc') = 8100, 'pedidos con ABC 6.700 / 3.850 / 8.100';
  assert public.ped(m, 'P-101', 'margin_abc') = 2800 and public.ped(m, 'P-101', 'margin_abc_pct') = 29.5, 'P-101: margen 2.800 (29,5 %)';
  assert public.ped(m, 'P-102', 'margin_abc') = 950 and public.ped(m, 'P-102', 'margin_abc_pct') = 19.8, 'P-102: margen 950 (19,8 %)';
  assert public.ped(m, 'P-101', 'margin_traditional_pct') = 25.8 and public.ped(m, 'P-102', 'margin_traditional_pct') = 25.0, 'tradicional 25,8 % y 25,0 %';
  assert public.ped(m, 'P-103', 'margin_abc') is null, 'P-103 sin terminar: sin margen';
  assert (select o->>'verdict' from jsonb_array_elements(m->'orders') o where o->>'code' = 'P-102') = 'under'
     and (select o->>'verdict' from jsonb_array_elements(m->'orders') o where o->>'code' = 'P-101') = 'over'
     and (select o->>'verdict' from jsonb_array_elements(m->'orders') o where o->>'code' = 'P-103') = 'over', 'P-102 subcosteado; P-101 y P-103 sobrecosteados';
  assert m#>>'{lesson,code}' = 'P-102' and m#>>'{lesson,activity}' = 'PLANCHAS', 'la lección: los carteles y las planchas';
  -- 4. conciliación
  assert (m#>>'{reconciliation,abc,sold}')::numeric = 10550 and (m#>>'{reconciliation,abc,unused}')::numeric = 1300
     and (m#>>'{reconciliation,abc,wip}')::numeric = 8100 and (m#>>'{reconciliation,abc,total}')::numeric = 19950, 'ABC: 10.550 + 1.300 + 8.100 = 19.950';
  assert (m#>>'{reconciliation,traditional,sold}')::numeric = 10650 and (m#>>'{reconciliation,traditional,idle}')::numeric = 610
     and (m#>>'{reconciliation,traditional,remainder}')::numeric = 140 and (m#>>'{reconciliation,traditional,wip}')::numeric = 8550
     and (m#>>'{reconciliation,traditional,total}')::numeric = 19950, 'tradicional: 10.650 + 610 + 140 + 8.550 = 19.950';
  assert (m#>>'{reconciliation,equal}')::boolean, 'los dos métodos concilian';
  -- 5. sin asientos nuevos
  assert (select count(*) from erp.journal_entries where company_id = e) = n_entries, 'el ABC no crea asientos';
  assert public.saldo(e, '330') = 8550, 'la 330 sigue en 8.550';
  assert (m#>>'{accounting,result}')::numeric = 1400 and (m#>>'{accounting,wip_booked}')::numeric = 8550, 'resultado contable 1.400 y curso contabilizado 8.550';
  assert (m#>>'{accounting,wip_abc}')::numeric = 8100 and (m#>>'{accounting,abc_result}')::numeric = 950, 'con ABC el curso valdría 8.100 y el resultado analítico 950';
end $$;

-- ---------- 6. Una actividad con más consumo que el normal ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m jsonb; begin
  -- los carteles necesitan 18 preparaciones más: real 34 > normal 20
  perform erp.save_abc_usage(jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'order', 'P-102', 'lines', jsonb_build_array(
    jsonb_build_object('activity', 'PLANCHAS', 'qty', 24), jsonb_build_object('activity', 'IMPRIMIR', 'qty', 60),
    jsonb_build_object('activity', 'ACABADO', 'qty', 10), jsonb_build_object('activity', 'GESTION', 'qty', 1))));
  m := erp.abc_month(e, 2026, 5);
  assert public.act(m, 'PLANCHAS', 'actual') = 34 and (select (a->>'over_normal')::boolean from jsonb_array_elements(m->'activities') a where a->>'code' = 'PLANCHAS'), 'planchas: 34 por encima de 20';
  assert public.act(m, 'PLANCHAS', 'rate') = round(2000 / 34.0, 6), 'coste por inductor sobre la real: 2.000 / 34';
  assert public.act(m, 'PLANCHAS', 'unused') = 0 and public.act(m, 'PLANCHAS', 'assigned') = 2000, 'sin capacidad no usada: todo asignado';
  assert (select sum((o#>>'{activities,PLANCHAS,amount}')::numeric) from jsonb_array_elements(m->'orders') o) = 2000, 'el redondeo cuadra: 2.000';
  assert (m#>>'{totals,assigned}')::numeric + (m#>>'{totals,unused}')::numeric = 7950, 'el cuadre sigue en 7.950';
  assert (m#>>'{reconciliation,abc,total}')::numeric = 19950, 'y la conciliación también';
  -- se deja como estaba
  perform erp.save_abc_usage(jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'order', 'P-102', 'lines', jsonb_build_array(
    jsonb_build_object('activity', 'PLANCHAS', 'qty', 6), jsonb_build_object('activity', 'IMPRIMIR', 'qty', 60),
    jsonb_build_object('activity', 'ACABADO', 'qty', 10), jsonb_build_object('activity', 'GESTION', 'qty', 1))));
  assert public.ped(erp.abc_month(e, 2026, 5), 'P-102', 'overhead_abc') = 1450, 'de vuelta: 1.450';
end $$;

-- ---------- 7. Aviso: las actividades no suman los indirectos reales ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m jsonb; begin
  perform erp.save_abc_activities(jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'activities', jsonb_build_array(
    jsonb_build_object('code', 'PLANCHAS', 'name', 'Preparar planchas', 'driver', 'n.º de preparaciones', 'cost', 2000, 'normal', 20),
    jsonb_build_object('code', 'IMPRIMIR', 'name', 'Imprimir', 'driver', 'horas de máquina', 'cost', 3800, 'normal', 400),
    jsonb_build_object('code', 'ACABADO', 'name', 'Acabado', 'driver', 'horas de acabado', 'cost', 1200, 'normal', 120),
    jsonb_build_object('code', 'GESTION', 'name', 'Gestionar el pedido', 'driver', 'n.º de pedidos', 'cost', 750, 'normal', 5))));
  m := erp.abc_month(e, 2026, 5);
  assert m->>'warning' = 'not_real_overhead' and (m#>>'{totals,difference}')::numeric = -200 and not (m#>>'{totals,matches_real}')::boolean, 'aviso: 7.750 frente a 7.950';
  assert (m#>>'{totals,balanced}')::boolean, 'el reparto entre pedidos sigue cuadrando con lo que hay';
  assert (select count(*) from erp.abc_driver_usage where company_id = e) = 12, 'cambiar una actividad no borra sus consumos';
  perform erp.save_abc_activities(jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'activities', jsonb_build_array(
    jsonb_build_object('code', 'PLANCHAS', 'name', 'Preparar planchas', 'driver', 'n.º de preparaciones', 'cost', 2000, 'normal', 20),
    jsonb_build_object('code', 'IMPRIMIR', 'name', 'Imprimir', 'driver', 'horas de máquina', 'cost', 4000, 'normal', 400),
    jsonb_build_object('code', 'ACABADO', 'name', 'Acabado', 'driver', 'horas de acabado', 'cost', 1200, 'normal', 120),
    jsonb_build_object('code', 'GESTION', 'name', 'Gestionar el pedido', 'driver', 'n.º de pedidos', 'cost', 750, 'normal', 5))));
  assert erp.abc_month(e, 2026, 5)->>'warning' is null, 'otra vez 7.950: sin aviso';
  assert erp.abc_month(e, 2026, 6)->>'warning' = 'no_activities', 'junio sin actividades: lo dice';
end $$;

-- ---------- 8. Rechazos y «hasta el cierre» ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; e2 uuid; begin
  assert public.falla(format('select erp.save_abc_activities(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 5,
    'activities', jsonb_build_array(jsonb_build_object('code', 'X', 'name', 'X', 'driver', 'x', 'cost', 10, 'normal', 0)))), 'normal quantity'), 'cantidad normal 0: no';
  assert public.falla(format('select erp.save_abc_activities(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 5,
    'activities', jsonb_build_array(jsonb_build_object('code', 'X', 'name', 'X', 'driver', 'x', 'cost', -1, 'normal', 1)))), 'cannot be negative'), 'coste negativo: no';
  assert public.falla(format('select erp.save_abc_activities(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 5,
    'activities', jsonb_build_array(jsonb_build_object('code', 'X', 'name', 'X', 'driver', 'x', 'cost', 1, 'normal', 1),
                                    jsonb_build_object('code', 'x', 'name', 'Y', 'driver', 'y', 'cost', 1, 'normal', 1)))), 'repeated'), 'código repetido: no';
  assert public.falla(format('select erp.save_abc_usage(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'order', 'P-999', 'lines', '[]'::jsonb)), 'Unknown order'), 'pedido desconocido';
  assert public.falla(format('select erp.save_abc_usage(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'order', 'P-101',
    'lines', jsonb_build_array(jsonb_build_object('activity', 'PINTAR', 'qty', 1)))), 'Unknown activity'), 'actividad desconocida';
  assert public.ped(erp.abc_month(e, 2026, 5), 'P-101', 'overhead_abc') = 2450, 'un rechazo no toca el consumo';
  -- «hasta el cierre»: el mes sin cerrar, el mismo ABC
  r := erp.create_case_company('imprenta_tabaiba', 'until_closing');
  e2 := (r->>'company_id')::uuid;
  insert into public.ctx values ('U', e2);
  assert erp.abc_month(e2, 2026, 5)->>'order_month_status' = 'open', 'mes de pedidos abierto';
  assert public.ped(erp.abc_month(e2, 2026, 5), 'P-102', 'cost_abc') = 3850 and (erp.abc_month(e2, 2026, 5)#>>'{reconciliation,abc,total}')::numeric = 19950, '«hasta el cierre»: 3.850 y 19.950';
  -- el paso del caso
  assert exists (select 1 from erp.case_steps where case_key = 'imprenta_tabaiba' and n = 11 and screen = 'abc'), 'paso 11 del caso: Costes ABC';
end $$;

-- ---------- 10. Las funciones puras ----------
do $$ begin
  assert erp.abc_rate(2000, 20, 16) = 100 and erp.abc_rate(750, 5, 3) = 150, 'coste por inductor sobre la normal';
  assert erp.abc_rate(2000, 20, 25) = 80, 'sobre la real si la supera';
  assert erp.abc_unused(2000, 20, 16) = 400 and erp.abc_unused(2000, 20, 25) = 0 and erp.abc_unused(1200, 120, 100) = 200, 'capacidad no usada';
end $$;

-- ---------- 9. RLS: otra empresa no ve el ABC ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.abc_activities where company_id = e), 'RLS: no ve las actividades';
  assert not exists (select 1 from erp.abc_driver_usage where company_id = e), 'RLS: no ve los consumos';
  assert public.falla(format('select erp.abc_month(%L, 2026, 5)', e), 'no permission'), 'RLS: sin ABC del mes';
  assert public.falla(format('select erp.save_abc_activities(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'activities', '[]'::jsonb)), 'No permission'), 'RLS: no cambia actividades';
  assert public.falla(format('select erp.save_abc_usage(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'order', 'P-101', 'lines', '[]'::jsonb)), 'No permission'), 'RLS: no cambia consumos';
  assert public.falla(format('select erp.abc_case_tabaiba(%L)', e), 'permission denied'), 'el cargador es interno';
end $$;

select 'FASE 106 OK' as resultado;
