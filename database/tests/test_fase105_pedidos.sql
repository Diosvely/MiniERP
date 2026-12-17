-- =====================================================================
-- PRUEBAS FASE 105 · Costes VIII: costes por pedidos en una imprenta (migración 0121 · v0.82.0 · ADR 0093)
-- ---------------------------------------------------------------------
-- Diseño v0.82.0 (17-12-2026). Con el caso «Imprenta Tabaiba Azul, S. L. (ficticia)»:
--   1. la tasa predeterminada: 20 €/h (15 fija + 5 variable);
--   2. las hojas de costes: P-101 7.050 · P-102 3.600 · P-103 8.550; márgenes 2.450 y 1.200;
--   3. el cierre: subactividad 610 y resto 140 al coste de ventas; 330 D / 710 H 8.550;
--   4. resultado de gestión = PyG contable = 1.400;
--   5. un resto mayor del 5 %: se reparte en proporción a lo aplicado y el curso no supera el coste real;
--      y uno aplicado de más pequeño: la parte del curso se le quita siempre;
--   6. el mes siguiente: al terminar P-103 el asiento de la 330 se revierte (y se puede reabrir);
--   7. rechazos: un vale y horas a un pedido cerrado, cambiar la tasa con horas cargadas, el ingreso por grado de
--      avance (NRV 14.ª), cerrar dos veces;
--   8. RLS: otra empresa no ve los pedidos.
--   9. Las funciones puras de la subactividad y de la regla del 5 %.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'pedidos@test.local'),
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
-- El importe de un pedido en el mes de pedidos
create or replace function public.ped(m jsonb, c text, campo text) returns numeric language sql immutable as $$
  select (o->>campo)::numeric from jsonb_array_elements(m->'orders') o where o->>'code' = c;
$$;
grant execute on function public.ped(jsonb, text, text) to authenticated;
-- El resultado contable de un mes: ingresos (7) − gastos (6)
create or replace function public.pyg(e uuid, d1 date, d2 date) returns numeric language sql stable as $$
  select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.posting_date between d1 and d2 and g.account_no ~ '^[67]';
$$;
grant execute on function public.pyg(uuid, date, date) to authenticated;
-- El saldo de una cuenta (prefijo) en una empresa
create or replace function public.saldo(e uuid, p text) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = e and j.status = 'posted' and g.account_no like p || '%';
$$;
grant execute on function public.saldo(uuid, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1 y 2. La tasa y las hojas de costes ----------
do $$ declare r jsonb; e uuid; h jsonb; begin
  r := erp.create_case_company('imprenta_tabaiba', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  assert (select rate from erp.overhead_rates where company_id = e and year = 2026) = 20, 'tasa 20 €/h';
  assert (select rate_fixed from erp.overhead_rates where company_id = e and year = 2026) = 15
     and (select rate_variable from erp.overhead_rates where company_id = e and year = 2026) = 5, 'fija 15 + variable 5';
  h := erp.order_sheet((select id from erp.work_orders where company_id = e and code = 'P-101'));
  assert (h#>>'{totals,issues}')::numeric = 2100 and (h#>>'{totals,returns}')::numeric = 100 and (h#>>'{totals,material}')::numeric = 2000, 'P-101: vales 2.100 − 100';
  assert (h#>>'{totals,labour_hours}')::numeric = 150 and (h#>>'{totals,labour}')::numeric = 2250, 'P-101: 150 h → 2.250';
  assert (h#>>'{months,0,hour_cost}')::numeric = 15, 'coste de la hora 6.300 / 420 = 15';
  assert (h#>>'{totals,machine_hours}')::numeric = 140 and (h#>>'{totals,applied}')::numeric = 2800, 'P-101: 140 h × 20 = 2.800';
  assert (h#>>'{totals,total}')::numeric = 7050 and (h->>'margin')::numeric = 2450 and (h->>'margin_pct')::numeric = 25.8, 'P-101: 7.050 y margen 2.450 (25,8 %)';
  h := erp.order_sheet_by_code(e, 'p-102');
  assert (h#>>'{totals,material}')::numeric = 1050 and (h#>>'{totals,labour}')::numeric = 1350 and (h#>>'{totals,applied}')::numeric = 1200, 'P-102: 1.050 + 1.350 + 1.200';
  assert (h#>>'{totals,total}')::numeric = 3600 and (h->>'margin')::numeric = 1200 and (h->>'margin_pct')::numeric = 25.0, 'P-102: 3.600 y margen 1.200 (25,0 %)';
  h := erp.order_sheet_by_code(e, 'P-103');
  assert (h#>>'{totals,total}')::numeric = 8550 and h->>'margin' is null, 'P-103: 8.550, sin terminar y sin margen';
  assert h#>>'{order,status}' = 'open', 'P-103 sigue en la máquina';
  -- el almacén se queda a cero
  assert (select sum((x->>'balance_value')::numeric) from jsonb_array_elements(erp.stock_overview(e)->'materials') x) = 0, 'almacén final de papel y tinta: 0';
end $$;

-- ---------- 3 y 4. El cierre de mayo y la conciliación ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m jsonb; v_entry uuid; begin
  m := erp.order_month(e, 2026, 5);
  assert m->>'status' = 'closed', 'completo: mayo cerrado';
  assert (m#>>'{overhead,real}')::numeric = 7950 and (m#>>'{overhead,applied}')::numeric = 7200 and (m#>>'{overhead,difference}')::numeric = 750, 'reales 7.950, aplicados 7.200, diferencia 750';
  assert (m#>>'{overhead,idle}')::numeric = 610, 'subactividad 6.100 × (1 − 360 / 400) = 610';
  assert (m#>>'{overhead,remainder}')::numeric = 140 and (m#>>'{overhead,remainder_pct}')::numeric = 1.9, 'resto 140 (1,9 %)';
  assert m#>>'{overhead,rule}' = 'cost_of_sales' and (m#>>'{overhead,remainder_to_cos}')::numeric = 140, 'resto al coste de ventas';
  assert (m->>'wip')::numeric = 8550 and (m->>'wip')::numeric <= (m->>'wip_real')::numeric, 'curso 8.550, por debajo de su coste real';
  assert (m#>>'{management,sales}')::numeric = 14300 and (m#>>'{management,cost_of_orders}')::numeric = 10650
     and (m#>>'{management,margin}')::numeric = 3650 and (m#>>'{management,admin}')::numeric = 1500, 'cuenta de gestión';
  assert (m#>>'{management,result}')::numeric = 1400, 'resultado de gestión 1.400';
  assert (m#>>'{accounting,result}')::numeric = 1400 and public.pyg(e, '2026-05-01', '2026-05-31') = 1400, 'PyG contable 1.400';
  assert (m#>>'{check,balanced}')::boolean and (m#>>'{check,group6}')::numeric = 21450, 'cuadra con el grupo 6 (21.450)';
  v_entry := (select entry_id from erp.order_months where company_id = e and year = 2026 and month = 5);
  assert (select count(*) from erp.journal_lines where entry_id = v_entry) = 2, 'un asiento de dos líneas';
  assert (select l.debit from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = v_entry and g.account_no like '330%') = 8550
     and (select l.credit from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = v_entry and g.account_no like '710%') = 8550, '330 D / 710 H 8.550';
  assert (select status from erp.case_progress(e) where n = 10) = 'done', 'el paso del cierre queda hecho';
  assert public.falla(format('select erp.order_month_close(%L, 2026, 5)', e), 'already closed'), 'no se cierra dos veces';
end $$;

-- ---------- 7. Rechazos ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert public.falla(format('select erp.stock_post_move(%L::jsonb)', jsonb_build_object('company_id', e, 'material', 'PAPEL',
    'kind', 'issue', 'date', '2026-06-02', 'qty', 1, 'order', 'P-101')), 'already closed'), 'un vale a un pedido ya entregado: no';
  assert public.falla(format('select erp.post_order_hours(%L::jsonb)', jsonb_build_object('company_id', e, 'order', 'P-102',
    'date', '2026-06-02', 'labour_hours', 1)), 'already closed'), 'horas a un pedido ya entregado: no';
  assert public.falla(format('select erp.save_overhead_rate(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026,
    'budget_fixed', 80000, 'budget_variable', 24000, 'normal_hours', 4800)), 'cannot change'), 'cambiar la tasa con pedidos cargados: no';
  assert public.falla(format('select erp.save_work_order(%L::jsonb)', jsonb_build_object('company_id', e, 'code', 'P-104',
    'description', 'Revista por fascículos', 'start_date', '2026-06-01', 'progress_billing', true)), 'NRV 14'), 'grado de avance: fuera de esta versión';
  assert public.falla(format('select erp.post_order_hours(%L::jsonb)', jsonb_build_object('company_id', e, 'order', 'P-103',
    'date', '2026-05-30', 'labour_hours', 1)), 'is closed'), 'horas en un mes cerrado: no';
  assert public.falla(format('select erp.save_order_month_costs(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'lines', '[]'::jsonb)), 'closed'),
    'cambiar los costes de un mes cerrado: no';
  -- la misma tasa (sin cambios) sí se puede guardar otra vez
  perform erp.save_overhead_rate(jsonb_build_object('company_id', e, 'year', 2026, 'budget_fixed', 72000, 'budget_variable', 24000, 'normal_hours', 4800));
  -- la de 2027, sin horas, sí se puede cambiar
  perform erp.save_overhead_rate(jsonb_build_object('company_id', e, 'year', 2027, 'budget_fixed', 75000, 'budget_variable', 25000, 'normal_hours', 5000));
  perform erp.save_overhead_rate(jsonb_build_object('company_id', e, 'year', 2027, 'budget_fixed', 76000, 'budget_variable', 25000, 'normal_hours', 5000));
end $$;

-- ---------- 6. El mes siguiente: P-103 se termina y la 330 se revierte ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m jsonb; f uuid; v_entry uuid; r jsonb; begin
  perform erp.post_order_hours(jsonb_build_object('company_id', e, 'order', 'P-103', 'date', '2026-06-05', 'labour_hours', 20, 'machine_hours', 10));
  perform erp.case_entry(e, '2026-06-30', 'Nóminas de junio', '[["64000001", 300, 0], ["57200001", 0, 300]]');
  perform erp.case_entry(e, '2026-06-30', 'Seguro del taller · junio', '[["62500001", 150, 0], ["57200001", 0, 150]]');
  perform erp.save_order_month_costs(jsonb_build_object('company_id', e, 'year', 2026, 'month', 6, 'lines', '[
    {"concept": "labour", "account": "64000001", "description": "Mano de obra directa", "amount": 300},
    {"concept": "overhead_fixed", "account": "62500001", "description": "Seguro", "amount": 150}]'::jsonb));
  f := erp.case_invoice(e, 'sale', (select partner_id from erp.work_orders where company_id = e and code = 'P-103'), '2026-06-30', null,
    'Pedido P-103 · folletos', '[{"account_no": "70100001", "amount": 12000, "tax_code": "IGIC7"}]');
  perform erp.set_order_status(jsonb_build_object('company_id', e, 'order', 'P-103', 'status', 'delivered', 'date', '2026-06-30', 'invoice_id', f));
  m := erp.order_month(e, 2026, 6);
  assert (m#>>'{overhead,idle}')::numeric = 146.25, 'junio: subactividad 150 × (1 − 10 / 400)';
  assert (m#>>'{overhead,remainder}')::numeric = -196.25 and m#>>'{overhead,rule}' = 'allocate', 'junio: aplicado de más, mayor del 5 %: se reparte';
  assert public.ped(m, 'P-103', 'previous') = 8550 and public.ped(m, 'P-103', 'cost') = 8853.75, 'P-103: 8.550 de mayo + 303,75 de junio';
  assert (m->>'wip_opening')::numeric = 8550 and (m->>'wip')::numeric = 0, 'el curso de mayo sale';
  r := erp.order_month_close(e, 2026, 6);
  v_entry := (select entry_id from erp.order_months where company_id = e and year = 2026 and month = 6);
  assert (select l.debit from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = v_entry and g.account_no like '710%') = 8550
     and (select l.credit from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = v_entry and g.account_no like '330%') = 8550,
    'junio: 710 D / 330 H 8.550 (se revierte)';
  assert public.saldo(e, '330') = 0, 'la 330 queda a cero';
  assert (m#>>'{management,result}')::numeric = 3000 and public.pyg(e, '2026-06-01', '2026-06-30') = 3000, 'junio: gestión = PyG = 3.000';
  assert (erp.order_sheet_by_code(e, 'P-103')->>'margin')::numeric = 3146.25, 'P-103: margen 12.000 − 8.853,75';
  -- mayo no se reabre con junio cerrado; junio sí (con su contraasiento) y se cierra otra vez
  assert public.falla(format('select erp.order_month_reopen(%L, 2026, 5)', e), 'later order month'), 'mayo no se reabre con junio cerrado';
  r := erp.order_month_reopen(e, 2026, 6);
  assert (select reverse_entry_id from erp.order_months where company_id = e and month = 6) is not null and public.saldo(e, '330') = 8550, 'reabierto: la 330 vuelve';
  assert not exists (select 1 from erp.order_adjustments a join erp.order_months o on o.id = a.order_month_id where o.company_id = e and o.month = 6), 'sin reparto';
  r := erp.order_month_close(e, 2026, 6);
  assert public.saldo(e, '330') = 0, 'cerrado otra vez';
end $$;

-- ---------- 5. Un resto mayor del 5 % y uno aplicado de más pequeño («hasta el cierre») ----------
do $$ declare r jsonb; e uuid; m jsonb; begin
  r := erp.create_case_company('imprenta_tabaiba', 'until_closing');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('C', e);
  assert (erp.order_month(e, 2026, 5)->>'status') = 'open', 'hasta el cierre: mayo abierto';
  assert (select status from erp.case_progress(e) where n = 10) = 'pending', 'el cierre lo hace quien estudia';
  -- 800 € más de energía: reales 8.750, resto 940 (13,1 %)
  perform erp.case_entry(e, '2026-05-31', 'Energía extra', '[["62800001", 800, 0], ["57200001", 0, 800]]');
  perform erp.save_order_month_costs(jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'lines', '[
    {"concept": "labour", "account": "64000001", "description": "MO directa", "amount": 6300},
    {"concept": "overhead_fixed", "account": "621", "description": "Renting, encargado y seguro", "amount": 6100},
    {"concept": "overhead_variable", "account": "628", "description": "Energía y mantenimiento", "amount": 2650},
    {"concept": "admin", "account": "623", "description": "Gestoría", "amount": 1500}]'::jsonb));
  m := erp.order_month(e, 2026, 5);
  assert (m#>>'{overhead,remainder}')::numeric = 940 and m#>>'{overhead,rule}' = 'allocate', 'resto 940: se reparte';
  assert public.ped(m, 'P-101', 'adjustment') = 365.56 and public.ped(m, 'P-102', 'adjustment') = 156.66
     and public.ped(m, 'P-103', 'adjustment') = 417.78, 'en proporción a lo aplicado (2.800, 1.200 y 3.200)';
  assert (m#>>'{overhead,remainder_to_cos}')::numeric = 0, 'nada al coste de ventas';
  assert (m->>'wip')::numeric = 8967.78 and (m->>'wip')::numeric <= (m->>'wip_real')::numeric, 'curso 8.967,78: no supera su coste real';
  assert (m#>>'{management,result}')::numeric = 1017.78, 'resultado de gestión 1.017,78';
  r := erp.order_month_close(e, 2026, 5);
  assert public.saldo(e, '330') = 8967.78, '330 por 8.967,78';
  assert public.pyg(e, '2026-05-01', '2026-05-31') = 1017.78, 'gestión = PyG';
  assert (erp.order_sheet_by_code(e, 'P-101')#>>'{totals,total}')::numeric = 7415.56, 'P-101 con su parte: 7.415,56';
  -- Aplicado de más y pequeño: 1.040 € de rappel en energía (reales 7.710, resto −100, 1,4 %)
  r := erp.order_month_reopen(e, 2026, 5);
  perform erp.case_entry(e, '2026-05-31', 'Rappel de energía', '[["57200001", 1040, 0], ["62800001", 0, 1040]]');
  perform erp.save_order_month_costs(jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'lines', '[
    {"concept": "labour", "account": "64000001", "description": "MO directa", "amount": 6300},
    {"concept": "overhead_fixed", "account": "621", "description": "Renting, encargado y seguro", "amount": 6100},
    {"concept": "overhead_variable", "account": "628", "description": "Energía y mantenimiento", "amount": 1610},
    {"concept": "admin", "account": "623", "description": "Gestoría", "amount": 1500}]'::jsonb));
  m := erp.order_month(e, 2026, 5);
  assert (m#>>'{overhead,remainder}')::numeric = -100 and m#>>'{overhead,rule}' = 'cost_of_sales', 'resto −100: pequeño';
  assert public.ped(m, 'P-103', 'adjustment') = -44.44 and (m#>>'{overhead,remainder_to_cos}')::numeric = -55.56,
    'la parte del curso se le quita (−44,44); el resto, al coste de ventas';
  assert (m->>'wip')::numeric = 8505.56 and (m->>'wip')::numeric <= (m->>'wip_real')::numeric, 'curso 8.505,56: nunca por encima del coste real';
  r := erp.order_month_close(e, 2026, 5);
  assert public.pyg(e, '2026-05-01', '2026-05-31') = (m#>>'{management,result}')::numeric, 'gestión = PyG';
end $$;

-- ---------- El asiento del cierre no es manual (función interna: sin rol) ----------
reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not erp.entry_is_manual((select entry_id from erp.order_months where company_id = e and year = 2026 and month = 5)), 'el asiento del cierre no es manual';
end $$;
set role authenticated;

-- ---------- 9. Las funciones puras ----------
do $$ begin
  assert erp.order_idle_cost(6100, 360, 400) = 610, 'subactividad 610';
  assert erp.order_idle_cost(6100, 420, 400) = 0, 'por encima de lo normal: sin subactividad';
  assert erp.order_remainder_small(140, 7200) and erp.order_remainder_small(-360, 7200), 'hasta el 5 %: pequeño';
  assert not erp.order_remainder_small(361, 7200), 'más del 5 %: se reparte';
end $$;

-- ---------- 8. RLS: otra empresa no ve los pedidos ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.work_orders where company_id = e), 'RLS: no ve los pedidos';
  assert not exists (select 1 from erp.order_hours where company_id = e), 'RLS: no ve las horas';
  assert not exists (select 1 from erp.overhead_rates where company_id = e), 'RLS: no ve la tasa';
  assert not exists (select 1 from erp.order_months where company_id = e), 'RLS: no ve los cierres';
  assert erp.orders_overview(e) is null and erp.order_sheet_by_code(e, 'P-101') is null, 'RLS: sin lista ni hoja';
  assert public.falla(format('select erp.order_sheet(%L)', (select v from public.ctx where k = 'E')), 'not found'), 'RLS: sin hoja por id';
  assert public.falla(format('select erp.order_month(%L, 2026, 5)', e), 'no permission'), 'RLS: sin cierre';
  assert public.falla(format('select erp.post_order_hours(%L::jsonb)', jsonb_build_object('company_id', e, 'order', 'P-103',
    'date', '2026-06-30', 'labour_hours', 1)), 'No permission'), 'RLS: no apunta horas';
  assert public.falla(format('select erp.order_month_reopen(%L, 2026, 6)', e), 'no permission'), 'RLS: no reabre';
end $$;

select 'FASE 105 OK' as resultado;
