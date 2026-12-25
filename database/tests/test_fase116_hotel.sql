-- =====================================================================
-- PRUEBAS FASE 116 · Caso 2 de 5: un hotel (migración 0132 · v0.93.0 · ADR 0104)
-- ---------------------------------------------------------------------
-- Diseño v0.93.0 (21-12-2026). Con el caso «Hotel Cardón Azul, S. L. (ficticio)»:
--   1. la carga por meses;
--   2. enero exacto: noches 1.240 / 930 / 465; ingresos 431.850 (alojamiento 292.394,02 y alimentos y bebidas
--      139.455,98); IGIC 30.229,50 sobre los ingresos del mes; reparto de los paquetes al céntimo; comisión 10.881,00;
--      la estancia que cruza el mes (420 devengados y revertidos en febrero); no-show 252 a la 759; 438 a 31-01 = 25.000;
--      consumo interno 649 por departamento y 627 = 500; departamentos y GOP; resultado 115.809,21 = PyG;
--   3. los indicadores de enero (§3.3);
--   4. julio: 2.542 noches, alimentos y bebidas 134.510,96, sobrecoste 8.070,66, resultado de A y B 10.863,01;
--   5. el año: cada mes cuadra con la PyG y el IGIC con el libro registro;
--   6. errores: salida antes de la entrada, no-show de una estancia facturada, paquete con precios en cero y otros;
--   7. «hasta el cierre»: el consumo interno de diciembre es de quien estudia;
--   8. RLS; 9. las funciones puras.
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
-- El resultado contable entre dos fechas: ingresos (7) − gastos (6), sin el cierre
create or replace function public.pyg(e uuid, d1 date, d2 date) returns numeric language sql stable as $$
  select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between d1 and d2 and g.account_no ~ '^[67]';
$$;
grant execute on function public.pyg(uuid, date, date) to authenticated;
-- El movimiento (debe − haber) de una cuenta (prefijo) entre dos fechas, sin la apertura
create or replace function public.mov(e uuid, p text, d1 date, d2 date) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between d1 and d2 and g.account_no like p || '%';
$$;
grant execute on function public.mov(uuid, text, date, date) to authenticated;
-- El saldo (debe − haber) de una cuenta (prefijo) a una fecha, con la apertura
create or replace function public.saldo(e uuid, p text, d date) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.posting_date <= d and g.account_no like p || '%';
$$;
grant execute on function public.saldo(uuid, text, date) to authenticated;
create or replace function public.kpi(k jsonb, c text) returns numeric language sql immutable as $$
  select (x->>'value')::numeric from jsonb_array_elements(k->'kpis') x where x->>'code' = c;
$$;
grant execute on function public.kpi(jsonb, text) to authenticated;
-- Un departamento de la cuenta por departamentos
create or replace function public.dep(d jsonb, c text, campo text) returns numeric language sql immutable as $$
  select (x->>campo)::numeric from jsonb_array_elements(d->'departments') x where x->>'code' = c;
$$;
grant execute on function public.dep(jsonb, text, text) to authenticated;
-- Las noches de un segmento en un mes
create or replace function public.seg(s jsonb, c text) returns numeric language sql immutable as $$
  select (x->>'nights')::numeric from jsonb_array_elements(s->'by_segment') x where x->>'segment' = c;
$$;
grant execute on function public.seg(jsonb, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. La carga por meses ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('cardon_azul', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  assert (r->>'left')::int = 11, 'nace con la apertura y enero: faltan 11 meses';
  assert (select control_mode from erp.companies where id = e) = 'guided', 'el caso va en modo guiado';
  assert (select count(*) from erp.departments where company_id = e) = 7, 'siete departamentos';
  assert (select count(*) from erp.bundles where company_id = e) = 3, 'tres paquetes: TI, AD y SA';
end $$;
select format('select erp.case_continue(%L)', (select v from public.ctx where k = 'E')) from generate_series(1, 11) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.case_continue(e, 1);
  assert (r->>'done')::boolean and (r->>'left')::int = 0, 'cargado: no queda nada';
  assert (select count(*) from erp.daily_sales where company_id = e) = 365, 'el bar abre los 365 días';
end $$;

-- ---------- 2. Enero exacto ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); s jsonb; d jsonb; i erp.invoices; l text; x erp.stays; begin
  -- noches
  s := erp.stay_nights(e, 2026, 1);
  assert (s->>'available')::int = 3100 and (s->>'occupied')::int = 2635, '3.100 noches disponibles y 2.635 ocupadas';
  assert public.seg(s, 'tour_operator') = 1240 and public.seg(s, 'direct') = 930 and public.seg(s, 'online_agency') = 465,
    'noches: turoperador 1.240, directo 930, agencia online 465';
  -- ingresos
  assert -public.mov(e, '70500001', '2026-01-01', '2026-01-31') = 292394.02, 'alojamiento 292.394,02';
  assert -public.mov(e, '70500002', '2026-01-01', '2026-01-31') = 139455.98, 'alimentos y bebidas 139.455,98';
  assert -public.mov(e, '705', '2026-01-01', '2026-01-31') = 431850, 'ingresos 431.850';
  assert round(-public.mov(e, '705', '2026-01-01', '2026-01-31') * 0.07, 2) = 30229.50, 'IGIC al 7 % de los ingresos del mes: 30.229,50';
  -- el IGIC repercutido en enero: lo facturado en enero (los 420 de la estancia que cruza el mes se facturan en febrero)
  -- y la caja del bar redondea su IGIC cada día (+0,14)
  assert -public.mov(e, '477', '2026-01-01', '2026-01-31') = 30567.88 + 761.67,   -- v1.8.0: y 761,67 de la comisión de la agencia, con inversión del sujeto pasivo
    'IGIC repercutido en enero: 30.567,88 (= 30.229,50 − 29,40 + 0,14 + 1.750 de los depósitos cobrados − 1.382,36 de los de la apertura) + 761,67 de la comisión';
  -- v0.94.0 · AF-138: el depósito devenga el IGIC al cobrarlo (factura de anticipo) y la factura de salida lo descuenta
  select * into x from erp.stays where company_id = e and code = 'DIR-2602-1';
  select * into i from erp.invoices where id = x.deposit_invoice_id;
  assert i.is_advance and i.invoice_date = '2026-01-15' and i.total_base = 25000 and i.total_tax = 1750 and i.total_amount = 26750,
    'depósito del 15-01: factura de anticipo de 25.000 + 1.750 de IGIC';
  assert erp.advance_pending(i.id) = 0 and (select sum(il.amount) from erp.invoice_lines il where il.advance_invoice_id = i.id) = 25000,
    'la factura de salida de febrero lo descuenta entero';
  select * into x from erp.stays where company_id = e and code = 'DIR-2601-1';
  select * into i from erp.invoices where id = x.invoice_id;
  assert i.total_base = 30 * 28 * 140 - 15000 and i.total_tax = round((30 * 28 * 140 - 15000) * 0.07, 2),
    'el depósito de la apertura también: su IGIC se declaró en diciembre';
  -- el reparto de los paquetes al céntimo
  select * into i from erp.invoices where company_id = e and invoice_type = 'sale' and invoice_date = '2026-01-31'
    and partner_id = (select id from erp.business_partners where company_id = e and vat_registration_no = 'B38221008');
  select string_agg(g.account_no || ' ' || il.amount, ' · ' order by il.line_no) into l
  from erp.invoice_lines il join erp.gl_accounts g on g.id = il.gl_account_id where il.invoice_id = i.id;
  assert l = '70500001 126156.52 · 70500002 97043.48', 'todo incluido: alojamiento 126.156,52 y comida 97.043,48 (' || l || ')';
  assert i.total_base = 223200 and i.total_tax = 15624 and i.due_date = '2026-04-01', 'turoperador: 223.200 + IGIC, cobro a 60 días';
  assert (erp.bundle_split((select id from erp.bundles where company_id = e and code = 'AD'), 130200)->0->>'amount')::numeric = 105787.50,
    'desayuno: alojamiento 105.787,50 de 130.200';
  -- la comisión de la agencia
  assert public.mov(e, '623', '2026-01-01', '2026-01-31') = 10881, 'comisión 10.881,00';
  -- la estancia que cruza el mes
  select * into x from erp.stays where company_id = e and code = 'DIR-2601-3';
  assert (select amount from erp.stay_accruals where stay_id = x.id and year = 2026 and month = 1) = 420, '420 devengados en enero';
  select string_agg(g.account_no || ' ' || case when jl.debit > 0 then 'D ' || jl.debit else 'H ' || jl.credit end, ' · ' order by jl.line_no) into l
  from erp.stay_accruals a join erp.journal_lines jl on jl.entry_id = a.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where a.stay_id = x.id;
  assert l = '43090001 D 420.00 · 70500001 H 341.25 · 70500002 H 78.75', 'devengo: 4309 D 420 / 705 H 341,25 + 78,75 (' || l || ')';
  assert public.saldo(e, '4309', '2026-01-31') = 420 and public.saldo(e, '4309', '2026-02-28') = 0, 'en febrero se revierte al facturar';
  assert (select reversal_entry_id is not null from erp.stay_accruals where stay_id = x.id) and x.status = 'invoiced', 'revertido y facturado';
  assert (select total_base from erp.invoices where id = x.invoice_id) = 700 and (select invoice_date from erp.invoices where id = x.invoice_id) = '2026-02-03',
    'se factura entera (700) el 03-02';
  -- no-show y depósitos
  assert -public.mov(e, '759', '2026-01-01', '2026-01-31') = 252, 'no-show: 252 a la 759';
  assert (select count(*) from erp.stays where company_id = e and status = 'no_show') = 2, 'dos clientes no se presentan';
  assert not exists (select 1 from erp.journal_lines jl join erp.stays st on st.no_show_entry_id = jl.entry_id
                     where st.company_id = e and jl.tax_code is not null), 'el no-show no lleva IGIC';
  assert -public.saldo(e, '438', '2026-01-31') = 25000, 'depósitos en la 438 a 31-01: 25.000';
  assert -public.saldo(e, '438', '2026-01-01') = 20000, 'y 20.000 al empezar';
  -- consumo interno
  assert public.mov(e, '64900001', '2026-01-01', '2026-01-31') = 2728 and public.mov(e, '64900002', '2026-01-01', '2026-01-31') = 3224
     and public.mov(e, '64900003', '2026-01-01', '2026-01-31') = 620 and public.mov(e, '64900004', '2026-01-01', '2026-01-31') = 372
     and public.mov(e, '64900005', '2026-01-01', '2026-01-31') = 496, 'comidas de personal: 2.728 / 3.224 / 620 / 372 / 496';
  assert public.mov(e, '62700001', '2026-01-01', '2026-01-31') = 500, 'invitaciones: 500 a la 627';
  assert public.mov(e, '60000001', '2026-01-01', '2026-01-31') = 41836.79, 'cocina: compra 49.776,79 − consumo interno 7.940 = 41.836,79';
  assert (select total_base from erp.invoices where company_id = e and external_document_no = 'COC-01') = 49776.79, 'la cocina compra 49.776,79';
  -- departamentos y GOP
  d := erp.departmental_pl(e, 2026, 1);
  assert public.dep(d, 'HAB', 'result') = 215150.02 and public.dep(d, 'HAB', 'costs') = 77244, 'Habitaciones: 292.394,02 − 77.244 = 215.150,02';
  assert public.dep(d, 'AYB', 'result') = 22395.19 and public.dep(d, 'AYB', 'costs') = 117060.79, 'Alimentos y bebidas: 22.395,19';
  assert (d#>>'{totals,undistributed}')::numeric = -70988, 'no distribuidos: −70.988,00';
  assert public.dep(d, 'ADM', 'costs') = 18620 and public.dep(d, 'COM', 'costs') = 14872 and public.dep(d, 'MAN', 'costs') = 15496
     and public.dep(d, 'ENE', 'costs') = 22000, 'Administración 18.620, Comercial 14.872, Mantenimiento 15.496, Energía 22.000';
  assert (d#>>'{totals,gop}')::numeric = 166557.21 and (d#>>'{totals,gop_pct}')::numeric = 38.57, 'GOP 166.557,21 (38,57 %)';
  assert (d#>>'{totals,below_gop}')::numeric = -50748, 'por debajo del GOP: −40.000 − 3.000 − 8.000 + 252';
  assert (d#>>'{totals,result}')::numeric = 115809.21 and (d#>>'{totals,balanced}')::boolean, 'resultado 115.809,21 y cuadra';
  assert public.pyg(e, '2026-01-01', '2026-01-31') = 115809.21, 'la PyG de enero: 115.809,21';
  assert (d#>>'{totals,unassigned}')::numeric = 0, 'todas las subcuentas tienen departamento';
end $$;

-- ---------- 3. Los indicadores de enero ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); k jsonb; begin
  k := erp.sector_kpis(e, 2026, 1);
  assert k->>'template' = 'hotel' and (k#>>'{facts,rooms}')::int = 100, 'plantilla de hotel, 100 habitaciones';
  assert public.kpi(k, 'occupancy') = 85.00, 'ocupación 85,00 %';
  assert public.kpi(k, 'adr') = 110.97, 'precio medio por habitación ocupada 110,97 €';
  assert public.kpi(k, 'revpar') = 94.32, 'ingreso por habitación disponible 94,32 €';
  assert public.kpi(k, 'goppar') = 53.73, 'GOP por habitación disponible 53,73 €';
  assert public.kpi(k, 'gop_margin') = 38.57, 'GOP sobre ingresos 38,57 %';
  assert public.kpi(k, 'fb_cost') = 30.00, 'coste de lo vendido en alimentos y bebidas 30,00 %';
  assert public.kpi(k, 'staff_cost') = 36.36, 'personal sobre ingresos 36,36 %';
  assert public.kpi(k, 'commissions') = 3.72, 'comisiones sobre alojamiento 3,72 %';
end $$;

-- ---------- 4. Julio: el buffet se descontrola ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); s jsonb; d jsonb; m jsonb; begin
  s := erp.stay_nights(e, 2026, 7);
  assert (s->>'occupied')::int = 2542, 'julio: 2.542 noches';
  assert public.seg(s, 'tour_operator') = 1196 and public.seg(s, 'direct') = 897 and public.seg(s, 'online_agency') = 449,
    'turoperador 1.196, directo 897, agencia online 449';
  d := erp.departmental_pl(e, 2026, 7);
  assert public.dep(d, 'AYB', 'revenue') = 134510.96, 'ingresos de alimentos y bebidas 134.510,96';
  m := erp.goods_margin(e, 2026, 7);
  assert (m#>>'{totals,unknown_shrink}')::numeric = 8070.66, 'el sobrecoste (6 puntos) sale como merma desconocida: 8.070,66';
  assert (m#>>'{totals,theoretical_cost}')::numeric = 40353.29 and (m#>>'{totals,real_cost}')::numeric = 48423.95, 'teórico 30 % y real 36 %';
  assert public.dep(d, 'AYB', 'result') = 10863.01, 'Alimentos y bebidas gana 10.863,01';
  assert public.dep(d, 'AYB', 'result') + 8070.66 = 18933.67, 'sin el sobrecoste habría ganado 18.933,67 (−43 %)';
  assert (d#>>'{totals,balanced}')::boolean, 'julio cuadra con la PyG';
end $$;

-- ---------- 5. El año ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m int; d jsonb; begin
  for m in 1..12 loop
    d := erp.departmental_pl(e, 2026, m);
    assert (d#>>'{totals,balanced}')::boolean and (d#>>'{totals,unassigned}')::numeric = 0, 'el mes ' || m || ' cuadra con la PyG';
  end loop;
  d := erp.departmental_pl(e, 2026, null);
  assert (d#>>'{totals,result}')::numeric = public.pyg(e, '2026-01-01', '2026-12-31'), 'el año cuadra con la PyG';
  assert (select count(*) from erp.tax_settlements where company_id = e and status = 'posted' and year = 2026) = 4, 'cuatro liquidaciones del IGIC';
  assert (select sum(abs(register_difference)) from erp.tax_settlements where company_id = e) = 0, 'sin diferencias con el libro registro';
  assert -public.saldo(e, '438', '2026-12-31') = 25000, 'a 31-12, los 25.000 de depósitos de enero de 2027';
  assert public.saldo(e, '4309', '2026-12-31') = 0, 'nada dormido sin facturar a 31-12';
  assert not exists (select 1 from erp.open_items(e, '2026-12-31') o where o.pending <> 0 and o.due_date <= '2026-12-31'), 'nada vencido sin cobrar ni pagar';
  assert not exists (select 1 from erp.run_audit_checks(e, 2026) c where c.code = 'advances_ledger' and c.details::text like '%"book": 0,%'),
    'la 438 la mueven las estancias (solo la apertura queda fuera)';
end $$;

-- ---------- 6. Errores ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); c uuid; st uuid; begin
  c := (select id from erp.business_partners where company_id = e and name = 'Clientes directos (ficticios)');
  assert public.falla(format('select erp.save_stay(%L)', jsonb_build_object('company_id', e, 'bundle', 'AD', 'partner_id', c,
    'check_in', '2026-12-10', 'check_out', '2026-12-08', 'price', 140)), 'after check-in'), 'salida antes de la entrada';
  assert public.falla(format('select erp.save_stay(%L)', jsonb_build_object('company_id', e, 'bundle', 'AD', 'partner_id', c,
    'check_in', '2026-12-10', 'check_out', '2026-12-10', 'price', 140)), 'after check-in'), 'salida el mismo día de la entrada';
  st := (select id from erp.stays where company_id = e and code = 'DIR-2601-1');
  assert public.falla(format('select erp.stay_no_show(%L)', st), 'already invoiced'), 'no-show de una estancia ya facturada';
  assert public.falla(format('select erp.stay_checkout(%L)', jsonb_build_object('stay_id', st)), 'already invoiced'), 'facturar dos veces';
  assert public.falla(format('select erp.stay_checkout(%L)', jsonb_build_object('stay_id', (select id from erp.stays where company_id = e and code = 'NS-2601-1'))),
    'no-show'), 'facturar un no-show';
  assert public.falla(format('select erp.save_bundle(%L)', jsonb_build_object('company_id', e, 'code', 'CERO', 'name', 'Paquete en cero',
    'parts', '[{"name": "A", "account_no": "70500001", "price": 0}, {"name": "B", "account_no": "70500002", "price": 0}]'::jsonb)), 'add up to zero'),
    'paquete con precios independientes en cero';
  assert public.falla('select erp.bundle_split_amounts(array[0, 0]::numeric[], 100)', 'add up to zero'), 'el reparto con precios en cero';
  assert public.falla(format('select erp.save_stay(%L)', jsonb_build_object('company_id', e, 'bundle', 'AD', 'partner_id', c,
    'check_in', '2026-12-10', 'check_out', '2026-12-12', 'price', 140, 'deposit', 500)), 'less than the stay'), 'depósito mayor que la estancia';
  -- una salida facturada antes de la última noche
  st := (erp.save_stay(jsonb_build_object('company_id', e, 'code', 'PRUEBA-1', 'bundle', 'AD', 'partner_id', c,
    'check_in', '2026-12-10', 'check_out', '2026-12-14', 'price', 140))->>'id')::uuid;
  assert public.falla(format('select erp.stay_checkout(%L)', jsonb_build_object('stay_id', st, 'date', '2026-12-11')), 'last night'),
    'no se factura antes de la última noche';
  assert public.falla(format('select erp.post_internal_consumption(%L)', jsonb_build_object('company_id', e, 'date', '2026-12-31',
    'source_account_no', '70500002', 'lines', '[{"department": "HAB", "kind": "staff_meals", "amount": 10}]'::jsonb)), 'purchases account'),
    'el consumo interno sale de una cuenta de compras';
  assert public.falla(format('select erp.assign_account_department(%L)', jsonb_build_object('company_id', e, 'account_no', '57200001', 'department', 'HAB')),
    'groups 6 and 7'), 'solo las subcuentas de gastos e ingresos van a un departamento';
  assert public.falla(format('select erp.save_business_facts(%L)', jsonb_build_object('company_id', e, 'year', 2026, 'template', 'hotel')),
    'rooms'), 'la plantilla de hotel pide las habitaciones';
end $$;

-- ---------- 7. «Hasta el cierre» y las piezas en una estancia nueva: depósito, salida y no-show ----------
do $$ declare r jsonb; e uuid; c uuid; st uuid; v jsonb; begin
  r := erp.create_case_company('cardon_azul', 'until_closing');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('U', e);
end $$;
select format('select erp.case_continue(%L, 3)', (select v from public.ctx where k = 'U')) from generate_series(1, 4) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'U'); c uuid; st uuid; v jsonb; d jsonb; begin
  -- «hasta el cierre»: el consumo interno de diciembre falta
  assert (select count(*) from erp.internal_consumptions where company_id = e) = 11, 'once consumos internos: diciembre falta';
  assert exists (select 1 from erp.case_progress(e) p where p.n = 17 and p.status <> 'done'), 'el paso 17 queda pendiente';
  d := erp.departmental_pl(e, 2026, 12);
  v := erp.post_internal_consumption(jsonb_build_object('company_id', e, 'date', '2026-12-31', 'source_account_no', '60000001',
    'lines', '[{"department": "HAB", "kind": "staff_meals", "amount": 2728}, {"department": "AYB", "kind": "staff_meals", "amount": 3224},
               {"department": "ADM", "kind": "staff_meals", "amount": 620}, {"department": "COM", "kind": "staff_meals", "amount": 372},
               {"department": "MAN", "kind": "staff_meals", "amount": 496}, {"department": "COM", "kind": "invitations", "amount": 500}]'::jsonb));
  assert (v->>'total')::numeric = 7940, 'el consumo de diciembre: 7.940';
  assert (erp.departmental_pl(e, 2026, 12)#>>'{totals,result}')::numeric = (d#>>'{totals,result}')::numeric, 'mueve costes entre departamentos, no el resultado';
  assert public.dep(erp.departmental_pl(e, 2026, 12), 'AYB', 'costs') = public.dep(d, 'AYB', 'costs') - 7940 + 3224, 'A y B baja lo que comen los demás';
  -- una estancia nueva con depósito y todo incluido
  c := (select id from erp.business_partners where company_id = e and name = 'Clientes directos (ficticios)');
  v := erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NUEVA-1', 'segment', 'direct', 'bundle', 'TI', 'partner_id', c,
    'check_in', '2026-12-20', 'check_out', '2026-12-23', 'rooms', 2, 'price', 200, 'deposit', 300, 'deposit_date', '2026-12-01'));
  st := (v->>'id')::uuid;
  assert (v->>'nights')::int = 6 and (v->>'amount')::numeric = 1200 and v->>'entry_no' is not null, '2 hab. × 3 noches = 1.200, con su depósito';
  v := erp.stay_checkout(jsonb_build_object('stay_id', st));
  assert (v->>'total')::numeric = 963 and (v->>'deposit')::numeric = 300 and (v->>'collected')::numeric = 963, 'factura de salida: (1.200 − 300) + 63 de IGIC = 963 al banco; los otros 321 ya se cobraron con el depósito';
  assert (v->'lines'->0->>'amount')::numeric = 678.26 and (v->'lines'->1->>'amount')::numeric = 521.74, 'reparto 130/230 y 100/230 al céntimo';
  assert (select pending from erp.open_items(e, '2026-12-31') where invoice_id = (v->>'invoice_id')::uuid) = 0, 'la factura queda cobrada';
  -- otra que no se presenta, sin depósito: sin asiento
  st := (erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NUEVA-2', 'bundle', 'SA', 'partner_id', c,
    'check_in', '2026-12-26', 'check_out', '2026-12-28', 'price', 130))->>'id')::uuid;
  v := erp.stay_no_show(st);
  assert (v->>'retained')::numeric = 0 and v->>'entry_no' is null, 'sin depósito: no-show sin asiento';
  assert public.falla(format('select erp.stay_no_show(%L)', st), 'already a no-show'), 'no-show dos veces';
end $$;

-- ---------- 8. RLS: otra empresa no ve nada ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.stays where company_id = e), 'RLS: no ve las estancias';
  assert not exists (select 1 from erp.stay_accruals where company_id = e), 'RLS: no ve los devengos';
  assert not exists (select 1 from erp.bundles where company_id = e), 'RLS: no ve los paquetes';
  assert not exists (select 1 from erp.bundle_parts where company_id = e), 'RLS: no ve las partes';
  assert not exists (select 1 from erp.departments where company_id = e), 'RLS: no ve los departamentos';
  assert not exists (select 1 from erp.account_departments where company_id = e), 'RLS: no ve las asignaciones';
  assert not exists (select 1 from erp.internal_consumptions where company_id = e), 'RLS: no ve los consumos internos';
  assert not exists (select 1 from erp.internal_consumption_lines where company_id = e), 'RLS: no ve sus líneas';
  assert erp.stay_nights(e, 2026, 1) is null and erp.departmental_pl(e, 2026, 1) is null and erp.hotel_kpis(e, 2026, 1) is null
     and erp.bundles_list(e) is null, 'RLS: sin estancias, cuenta por departamentos, indicadores ni paquetes';
  assert public.falla(format('select erp.save_stay(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no da de alta estancias';
  assert public.falla(format('select erp.stay_month_end(%L, 2026, 12)', e), 'No permission'), 'RLS: no devenga';
  assert public.falla(format('select erp.stay_checkout(%L)', jsonb_build_object('stay_id', (select id from erp.stays limit 1))), 'Choose the stay'),
    'RLS: no ve la estancia para facturarla';
  assert public.falla(format('select erp.save_bundle(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no crea paquetes';
  assert public.falla(format('select erp.setup_hotel_departments(%L)', e), 'No permission'), 'RLS: no crea departamentos';
  assert public.falla(format('select erp.post_internal_consumption(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no apunta consumos';
end $$;
reset role;

-- ---------- 9. Las funciones puras ----------
do $$ begin
  assert erp.stay_nights_in('2026-01-29', '2026-02-03', '2026-01-01', '2026-01-31') = 3, 'del 29-01 al 03-02: 3 noches en enero';
  assert erp.stay_nights_in('2026-01-29', '2026-02-03', '2026-02-01', '2026-02-28') = 2, 'y 2 en febrero';
  assert erp.stay_nights_in('2026-03-01', '2026-03-05', '2026-01-01', '2026-01-31') = 0, 'ninguna fuera del mes';
  assert erp.bundle_split_amounts(array[130, 100]::numeric[], 223200) = array[126156.52, 97043.48]::numeric[], 'todo incluido de enero';
  assert erp.bundle_split_amounts(array[130, 30]::numeric[], 420) = array[341.25, 78.75]::numeric[], 'la estancia que cruza el mes';
  assert erp.bundle_split_amounts(array[1, 1, 1]::numeric[], 100) = array[33.33, 33.33, 33.34]::numeric[], 'el resto, a la última parte';
  assert erp.hotel_month_nights(100, 31, 82, 1240::numeric / 2635, 465::numeric / 2635)
       = '{"available": 3100, "total": 2542, "tour_operator": 1196, "online_agency": 449, "direct": 897}'::jsonb, 'las noches de julio';
end $$;

\echo 'OK fase 116 · hotel: estancias, paquetes, departamentos y GOP, ficha de hotel y el caso Cardón Azul'
