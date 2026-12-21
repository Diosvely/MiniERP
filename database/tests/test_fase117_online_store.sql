-- =====================================================================
-- PRUEBAS FASE 117 · Caso 3 de 5: una tienda online (migración 0133 · v0.94.0 · ADR 0105)
-- ---------------------------------------------------------------------
-- Diseño v0.94.0 (21-12-2026). Con el caso «Malpaís Cosmética, S. L. (ficticio)»:
--   1. la carga por meses;
--   2. enero exacto (§3.1): ventas, IGIC, comisión fija de la pasarela, liquidaciones, devoluciones, derecho a recuperar,
--      coste de ventas, envíos, aduanas y comunes; margen por canal (§3.2) e indicadores (§3.4);
--   3. octubre (11,31 y 4,36), noviembre (9,78 y 2,84; resultado 32.332,96) y las devoluciones de diciembre;
--   4. el año: cada mes cuadra con la PyG, el IGIC con el libro registro y las comprobaciones reconocen los módulos;
--   5. errores: liquidación que no cuadra, devolución mayor que la venta, tasa mayor del 100 % y otros;
--   6. las piezas, sueltas: comisión fija en otra empresa, repetir el ajuste del mes y mes posterior ya ajustado;
--   7. «hasta el cierre»: las devoluciones esperadas de diciembre son de quien estudia;
--   8. RLS; 9. las funciones puras.
-- El AF-138 (el depósito del hotel devenga el IGIC al cobrarlo) se comprueba en la fase 116.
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
-- El movimiento (debe − haber) de una cuenta (prefijo) entre dos fechas, sin la apertura
create or replace function public.mov(e uuid, p text, d1 date, d2 date) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between d1 and d2 and g.account_no like p || '%';
$$;
grant execute on function public.mov(uuid, text, date, date) to authenticated;
-- El movimiento de enero (debe − haber)
create or replace function public.ene(e uuid, p text) returns numeric language sql stable as $$ select public.mov(e, p, '2026-01-01', '2026-01-31') $$;
grant execute on function public.ene(uuid, text) to authenticated;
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
-- Un canal de una lista por su código: campo
create or replace function public.canal(l jsonb, c text, campo text) returns numeric language sql immutable as $$
  select (x->>campo)::numeric from jsonb_array_elements(l) x where x->>'code' = c;
$$;
grant execute on function public.canal(jsonb, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. La carga por meses ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('malpais_cosmetica', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  assert (r->>'left')::int = 11, 'nace con la apertura y enero: faltan 11 meses';
  assert (select name from erp.companies where id = e) like '%(ficticio)%', 'el nombre, siempre con «(ficticio)»';
  assert (select control_mode from erp.companies where id = e) = 'guided', 'el caso va en modo guiado';
  assert (select count(*) from erp.goods_families where company_id = e) = 2, 'dos canales: web y marketplace';
end $$;
select format('select erp.case_continue(%L)', (select v from public.ctx where k = 'E')) from generate_series(1, 11) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.case_continue(e, 1);
  assert (r->>'done')::boolean and (r->>'left')::int = 0, 'cargado: no queda nada';
  assert (select count(*) from erp.daily_sales where company_id = e) = 365, 'vende los 365 días';
  assert not exists (select 1 from erp.case_progress(e) p where p.n not in (2) and p.status <> 'done'), 'todos los pasos con asiento, hechos';
end $$;

-- ---------- 2. Enero exacto ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); s jsonb; r jsonb; d jsonb; k jsonb; m jsonb; begin
  -- ventas, envío cobrado e IGIC
  assert -public.ene(e, '70000001') = 80000 and -public.ene(e, '70000002') = 40000, 'producto: 80.000 por la web y 40.000 por el marketplace';
  assert -public.ene(e, '705') = 8400, 'envío cobrado: 6 € × 1.400 = 8.400';
  assert (select sum(x.tax_amount) from erp.invoice_tax_lines x join erp.daily_sales ds on ds.invoice_id = x.invoice_id
          where ds.company_id = e and ds.sale_date <= '2026-01-31') = 2240, 'IGIC repercutido: 1.680 + 560 = 2.240';
  assert (select sum(x.tax_base) from erp.invoice_tax_lines x join erp.daily_sales ds on ds.invoice_id = x.invoice_id
          where ds.company_id = e and ds.sale_date <= '2026-01-31' and x.tax_code = 'IGIC_EXP') = 1400 * 46 + 800 * 40, 'exportación exenta: con su base y sin cuota';
  assert -public.ene(e, '477') = 2240 - 105, 'menos los 105 de las devoluciones de Canarias';
  -- los pedidos
  m := erp.daily_sales_month(e, 2026, 1);
  assert public.canal(m->'by_family', 'WEB', 'orders') = 2000 and public.canal(m->'by_family', 'MKT', 'orders') = 1000, '2.000 y 1.000 pedidos';
  assert (m#>>'{totals,tickets}')::int = 3000, '3.000 pedidos en total';
  -- E1 · la pasarela: 1,4 % + 0,25 € por pedido, sin netear la venta
  assert (m#>>'{totals,card}')::numeric = 90080, 'la web cobra 90.080 brutos por la pasarela';
  assert (m#>>'{totals,card_fee}')::numeric = 1761.12 and public.ene(e, '626') = 1761.12, 'comisión: 1.261,12 + 500 = 1.761,12 (626)';
  assert (m#>>'{totals,intermediary}')::numeric = 40560, 'el marketplace cobra 40.560';
  -- E2 · las liquidaciones
  s := erp.settlements_month(e, 2026, 1);
  assert jsonb_array_length(s->'settlements') = 2 and s#>>'{settlements,0,date}' = '2026-01-15' and s#>>'{settlements,1,date}' = '2026-01-31', 'liquida el 15 y el 31';
  assert (s#>>'{settlements,0,net}')::numeric = 15280 and (s#>>'{settlements,1,net}')::numeric = 15280, '15.280 cada vez';
  assert (s#>>'{totals,gross}')::numeric = 40560 and (s#>>'{totals,commission}')::numeric = 6000 and (s#>>'{totals,refunds}')::numeric = 4000, '40.560 − 6.000 − 4.000';
  assert public.ene(e, '62300001') = 6000, 'la comisión del 15 %, a la 623';
  assert public.saldo(e, '440', '2026-01-31') = 0 and (s#>>'{intermediaries,0,pending}')::numeric = 0, 'nada pendiente a 31-01';
  assert public.saldo(e, '430', '2026-01-31') = 0, 'los reembolsos del marketplace quedan saldados';
  assert (select count(*) from erp.journal_lines l join erp.settlements x on x.entry_id = l.entry_id where x.company_id = e and x.settlement_date = '2026-01-15') = 4,
    'un asiento por liquidación: banco, comisión, reembolsos y lo cobrado';
  -- E3 · las devoluciones
  r := erp.returns_month(e, 2026, 1);
  assert public.canal(r->'channels', 'WEB', 'expected') = 6400 and public.canal(r->'channels', 'MKT', 'expected') = 4800, 'esperado: 6.400 y 4.800';
  assert public.canal(r->'channels', 'WEB', 'opening') = 5400 and public.canal(r->'channels', 'MKT', 'opening') = 3600, 'apertura: 5.400 y 3.600';
  assert public.canal(r->'channels', 'WEB', 'actual') = 6000 and public.canal(r->'channels', 'MKT', 'actual') = 4000, 'reales: 6.000 y 4.000';
  assert public.canal(r->'channels', 'WEB', 'adjustment') = 7000 and public.canal(r->'channels', 'MKT', 'adjustment') = 5200, 'ajuste a la 708: 7.000 y 5.200';
  assert public.ene(e, '708') = 12200 and -public.saldo(e, '4999', '2026-01-31') = 11200, '708 = 12.200 y el pasivo queda en 11.200';
  assert public.canal(r->'channels', 'WEB', 'right_target') = 1920 and public.canal(r->'channels', 'MKT', 'right_target') = 1440, 'derecho: 1.920 y 1.440';
  assert public.canal(r->'channels', 'WEB', 'right_used') = 1800 and public.canal(r->'channels', 'MKT', 'right_used') = 1200, 'devuelto vendible: 1.800 y 1.200';
  assert public.canal(r->'channels', 'WEB', 'right_adjustment') = 2100 and public.canal(r->'channels', 'MKT', 'right_adjustment') = 1560, 'ajuste contra la 610: 2.100 y 1.560';
  assert public.saldo(e, '30000003', '2026-01-31') + public.saldo(e, '30000004', '2026-01-31') = 3360, 'derecho a recuperar a 31-01: 3.360';
  assert (select sum(total) from erp.sales_returns where company_id = e and return_date <= '2026-01-31' and intermediary_id is null) = 6105
     and (select sum(tax) from erp.sales_returns where company_id = e and return_date <= '2026-01-31') = 105, 'reembolsos de la web: 6.105, con 105 de IGIC';
  assert (select count(*) from erp.invoices where company_id = e and document_kind = 'credit_memo' and invoice_date <= '2026-01-31') = 4, 'cada devolución, su rectificativa';
  -- coste de ventas, envíos, aduanas y comunes
  assert public.ene(e, '600') = 45000 and public.ene(e, '610') = 3000 - 3660, 'compras 45.000, recuento 3.000 y derecho −3.660';
  assert public.ene(e, '600') + public.ene(e, '610') = 44340, 'coste de ventas: 44.340';
  assert public.saldo(e, '30000001', '2026-01-31') = 12000 and public.saldo(e, '30000002', '2026-01-31') = 6000, 'el almacén no varía';
  assert public.ene(e, '624') = 25250 and public.ene(e, '62300002') + public.ene(e, '62300003') = 3300, 'envíos 25.250 y aduanas 3.300';
  assert public.ene(e, '627') = 9000 and public.ene(e, '64') = 12000 and public.ene(e, '621') = 2000 and public.ene(e, '629') = 500 and public.ene(e, '68') = 800, 'publicidad y comunes';
  -- §3.2 · el margen por canal
  d := erp.departmental_pl(e, 2026, 1);
  assert public.canal(d->'departments', 'WEB', 'revenue') = 81400 and public.canal(d->'departments', 'MKT', 'revenue') = 34800, 'ingreso neto: 81.400 y 34.800';
  assert public.canal(d->'departments', 'WEB', 'result') = 22288.88 and public.canal(d->'departments', 'MKT', 'result') = 4260, 'contribución: 22.288,88 y 4.260,00';
  assert public.canal(d->'departments', 'COMUN', 'result') = -15300, 'comunes: −15.300';
  assert (d#>>'{totals,result}')::numeric = 11248.88 and (d#>>'{totals,balanced}')::boolean and (d#>>'{totals,unassigned}')::numeric = 0, 'resultado 11.248,88 = PyG';
  assert round(4260 / (22288.88 + 4260) * 100) = 16, 'el marketplace trae un tercio de los pedidos y deja el 16 % de la contribución';
  -- §3.4 · los indicadores
  k := erp.sector_kpis(e, 2026, 1);
  assert k->>'template' = 'online' and public.kpi(k, 'orders') = 3000, 'plantilla de tienda online: 3.000 pedidos';
  assert public.kpi(k, 'avg_order') = 42.80 and public.kpi(k, 'return_expected') = 9.33 and public.kpi(k, 'return_actual') = 8.33, 'tique medio 42,80; devoluciones 9,33 % y 8,33 %';
  assert public.kpi(k, 'shipping_per_order') = 9.52 and public.kpi(k, 'online_fees') = 6.47 and public.kpi(k, 'result_on_revenue') = 9.68, 'envío 9,52; comisiones 6,47 %; resultado 9,68 %';
  assert public.canal(k#>'{facts,channels}', 'WEB', 'per_order') = 11.14 and public.canal(k#>'{facts,channels}', 'MKT', 'per_order') = 4.26, 'por pedido: 11,14 y 4,26';
end $$;

-- ---------- 3. Octubre, noviembre (Black Friday) y diciembre ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); d jsonb; k jsonb; r jsonb; begin
  k := erp.online_kpis(e, 2026, 10);
  assert public.canal(k#>'{facts,channels}', 'WEB', 'per_order') = 11.31 and public.canal(k#>'{facts,channels}', 'MKT', 'per_order') = 4.36, 'octubre: 11,31 y 4,36';
  k := erp.online_kpis(e, 2026, 11); d := erp.departmental_pl(e, 2026, 11); r := erp.returns_month(e, 2026, 11);
  assert public.canal(k#>'{facts,channels}', 'WEB', 'orders') = 4000 and public.canal(k#>'{facts,channels}', 'MKT', 'orders') = 3000, 'noviembre: ×2 en la web y ×3 en el marketplace';
  assert public.canal(d->'departments', 'WEB', 'result') = 39112.96 and public.canal(d->'departments', 'MKT', 'result') = 8520, 'contribución: 39.112,96 y 8.520,00';
  assert public.canal(k#>'{facts,channels}', 'WEB', 'per_order') = 9.78 and public.canal(k#>'{facts,channels}', 'MKT', 'per_order') = 2.84, 'por pedido: 9,78 y 2,84';
  assert (d#>>'{totals,result}')::numeric = 32332.96, 'resultado de noviembre: 32.332,96';
  assert public.mov(e, '705', '2026-11-01', '2026-11-30') = 0, 'el envío lo paga la tienda';
  assert public.canal(r->'channels', 'MKT', 'return_rate') = 20 and public.canal(r->'channels', 'MKT', 'expected') = 24000 and public.canal(r->'channels', 'WEB', 'expected') = 12800, 'se espera que vuelvan 12.800 y 24.000';
  r := erp.returns_month(e, 2026, 12);
  assert public.canal(r->'channels', 'MKT', 'actual') = 24000 and public.canal(r->'channels', 'WEB', 'actual') = 12800 and public.canal(r->'channels', 'MKT', 'return_rate') = 12,
    'y vuelven en diciembre, con la tasa otra vez en el 12 %';
end $$;

-- ---------- 4. El año ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m int; d jsonb; v numeric := 0; begin
  for m in 1..12 loop
    d := erp.departmental_pl(e, 2026, m); v := v + (d#>>'{totals,result}')::numeric;
    assert (d#>>'{totals,balanced}')::boolean and (d#>>'{totals,unassigned}')::numeric = 0, 'el mes ' || m || ' cuadra con la PyG';
    assert (erp.returns_month(e, 2026, m)#>>'{totals,to_post}')::numeric = 0, 'el mes ' || m || ' tiene sus devoluciones ajustadas';
    assert (select max(m2) from (select card_fee - round(card * 0.014, 2) - round(0.25 * card_operations, 2) as m2 from erp.daily_sales
             where company_id = e and extract(month from sale_date) = m) q) = 0, 'la comisión de cada día, al céntimo';
  end loop;
  assert v = 154610.64, 'resultado del año: 154.610,64';
  assert (select count(*) from erp.settlements where company_id = e) = 24 and public.saldo(e, '440', '2026-12-31') = 0, '24 liquidaciones y nada pendiente';
  assert (select count(*) from erp.tax_settlements where company_id = e and status = 'posted' and year = 2026) = 4, 'cuatro liquidaciones del IGIC';
  assert (select sum(abs(register_difference)) from erp.tax_settlements where company_id = e) = 0, 'sin diferencias con el libro registro';
  assert public.saldo(e, '4700', '2026-12-31') > 0, 'quien exporta tiene IGIC a su favor';
  assert not exists (select 1 from erp.run_audit_checks(e, 2026) c where c.code in ('vat_output', 'vat_input', 'partners', 'tax_quota') and c.status <> 'ok'), 'el libro registro y los terceros cuadran';
  assert (select ledger - book from erp.run_audit_checks(e, 2026) c where c.code = 'provisions_ledger') = -9000, 'el pasivo por reembolso (4999): solo la apertura queda fuera de su módulo';
  assert (select ledger - book from erp.run_audit_checks(e, 2026) c where c.code = 'inventory_ledger') = 20700, 'y en existencias, lo mismo';
  assert not exists (select 1 from erp.form_347(e, 2026) f where f.partner_name like 'Clientes de contado%'), 'el 347 no cuenta los resúmenes ni sus devoluciones';
end $$;

-- ---------- 5. Errores ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); b jsonb; begin
  b := jsonb_build_object('company_id', e, 'intermediary', 'MKT', 'date', '2026-12-31', 'gross', 1000, 'commission', 150, 'refunds', 0);
  assert public.falla(format('select erp.post_settlement(%L)', b || '{"net": 900}'), 'does not add up'), 'cobros − comisión − reembolsos no da el neto';
  assert public.falla(format('select erp.post_settlement(%L)', b || '{"net": 850}'), 'not yet settled'), 'liquida más de lo que ha cobrado';
  assert public.falla(format('select erp.post_settlement(%L)', b || '{"net": 850, "intermediary": "NADIE"}'), 'Choose the intermediary'), 'intermediario que no existe';
  b := jsonb_build_object('company_id', e, 'family', 'WEB', 'date', '2026-12-31');
  assert public.falla(format('select erp.post_return(%L)', b || '{"lines": [{"tax_code": "IGIC7", "base": 9999999}]}'), 'more than what was sold'), 'devolución mayor que la venta';
  assert public.falla(format('select erp.post_return(%L)', b || '{"lines": [{"tax_code": "IGIC7", "base": 0}]}'), 'greater than zero'), 'devolución de cero';
  assert public.falla(format('select erp.post_return(%L)', b || '{"lines": [{"tax_code": "IVA21", "base": 10}]}'), 'Unknown IGIC rate'), 'tipo de otro territorio';
  b := jsonb_build_object('company_id', e, 'family', 'WEB', 'valid_from', '2026-12-01', 'resale_pct', 75);
  assert public.falla(format('select erp.save_return_policy(%L)', b || '{"return_rate": 101}'), 'from 0 to 100'), 'tasa mayor del 100 %';
  assert public.falla(format('select erp.save_return_policy(%L)', b || '{"return_rate": -1}'), 'from 0 to 100'), 'tasa negativa';
  assert public.falla(format('select erp.save_return_policy(%L)', b || '{"return_rate": 8, "resale_pct": 120}'), 'resalable share'), 'parte vendible mayor del 100 %';
  assert public.falla(format('select erp.returns_month_end(%L, 2026, 11)', e), 'later month'), 'no se ajusta un mes con otro posterior ya ajustado';
  assert public.falla(format('select erp.save_business_facts(%L)', jsonb_build_object('company_id', e, 'year', 2026, 'template', 'nave')), 'Unknown sector'), 'plantilla que no existe';
end $$;

-- ---------- 6. Las piezas en otra empresa: una tienda física con terminal y una plataforma de reparto ----------
do $$ declare e uuid; r jsonb; begin
  insert into erp.companies (name, industry, tax_territory, created_by) values ('Bazar (ficticio)', 'retail', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('T', e);
  perform erp.create_fiscal_year(e, 2026);
  perform erp.setup_taxes(e);
  perform erp.create_posting_account(e, '57000001', 'Caja');
  perform erp.create_posting_account(e, '57200001', 'Banco');
  perform erp.save_goods_family(jsonb_build_object('company_id', e, 'code', 'BAZ', 'name', 'Bazar', 'target_margin', 50, 'tax_code', 'IGIC7'));
  perform erp.save_intermediary(jsonb_build_object('company_id', e, 'code', 'rep', 'name', 'Plataforma de reparto (ficticia)', 'kind', 'delivery', 'commission_pct', 20));
  -- 1.000 + 70: 200 en efectivo, 656 con tarjeta (0,5 % + 0,10 € × 20) y 214 por la plataforma
  r := erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', '2026-03-02', 'tickets', 40, 'cash', 200, 'card', 656, 'card_fee_pct', 0.5,
    'card_fee_fixed', 0.10, 'card_operations', 20, 'lines', '[{"family": "BAZ", "base": 990, "shipping": 10}]'::jsonb, 'intermediaries', '[{"code": "REP", "amount": 214}]'::jsonb));
  assert (r->>'card_fee')::numeric = 3.28 + 2 and (r->>'total')::numeric = 1070, 'terminal: 3,28 + 2,00 de comisión fija';
  assert public.saldo(e, '440', '2026-03-02') = 214 and -public.saldo(e, '705', '2026-03-02') = 10, 'la plataforma debe 214 y el envío cobrado va aparte';
  -- lo de siempre no cambia: sin comisión fija ni intermediarios
  r := erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', '2026-03-03', 'tickets', 10, 'cash', 7, 'card', 100, 'card_fee_pct', 0.4,
    'lines', '[{"family": "BAZ", "base": 100}]'::jsonb));
  assert (r->>'card_fee')::numeric = 0.40 and (r->>'intermediary')::numeric = 0, 'solo el porcentaje, como en la v0.92.0';
  assert public.falla(format('select erp.post_daily_sales(%L)', jsonb_build_object('company_id', e, 'date', '2026-03-04', 'tickets', 10, 'cash', 0, 'card', 107,
    'card_fee_fixed', 0.1, 'card_operations', 11, 'lines', '[{"family": "BAZ", "base": 100}]'::jsonb)), 'card operations'), 'más operaciones que tiques';
  assert public.falla(format('select erp.post_daily_sales(%L)', jsonb_build_object('company_id', e, 'date', '2026-03-04', 'tickets', 10, 'cash', 0, 'card', 7,
    'intermediaries', '[{"code": "REP", "amount": 90}]'::jsonb, 'lines', '[{"family": "BAZ", "base": 100}]'::jsonb)), 'intermediaries'), 'lo cobrado no suma el total';
  assert public.falla(format('select erp.post_daily_sales(%L)', jsonb_build_object('company_id', e, 'date', '2026-03-04', 'tickets', 10, 'cash', 214,
    'lines', '[{"family": "BAZ", "base": 100}, {"family": "BAZ", "base": 100}]'::jsonb)), 'appears twice'), 'la misma familia y el mismo tipo, dos veces';
  -- sin política de devoluciones no hay devolución; con ella, el ajuste se puede repetir
  assert public.falla(format('select erp.post_return(%L)', jsonb_build_object('company_id', e, 'family', 'BAZ', 'date', '2026-03-10',
    'lines', '[{"tax_code": "IGIC7", "base": 50}]'::jsonb)), 'return policy'), 'primero, la política';
  assert public.falla(format('select erp.returns_month_end(%L, 2026, 3)', e), 'return policy'), 'sin política no hay ajuste';
  perform erp.save_return_policy(jsonb_build_object('company_id', e, 'family', 'BAZ', 'valid_from', '2026-01-01', 'return_rate', 10, 'resale_pct', 80));
  r := erp.returns_month_end(e, 2026, 3);
  assert (r->>'adjustment')::numeric = 109 and (r->>'right_adjustment')::numeric = 43.60, 'esperado 10 % de 1.090 = 109; derecho 109 × 50 % × 80 % = 43,60';
  assert erp.returns_month_end(e, 2026, 3)->>'entry_no' is null, 'repetirlo no apunta nada si nada ha cambiado';
  r := erp.post_return(jsonb_build_object('company_id', e, 'family', 'BAZ', 'date', '2026-03-10', 'lines', '[{"tax_code": "IGIC7", "base": 50}]'::jsonb));
  assert (r->>'total')::numeric = 53.50 and (r->>'goods_cost')::numeric = 20, 'devuelve 50 + 3,50 de IGIC y entran 20 de mercancía';
  r := erp.returns_month_end(e, 2026, 3);
  assert r->>'entry_no' is not null and -public.saldo(e, '4999', '2026-03-31') = 109 and public.saldo(e, '708', '2026-03-31') = 159, 'el pasivo vuelve a 109 y la 708 suma 50 más';
  -- la liquidación de la plataforma, con lo que ya reembolsó
  perform erp.post_return(jsonb_build_object('company_id', e, 'family', 'BAZ', 'date', '2026-03-12', 'intermediary', 'REP', 'lines', '[{"tax_code": "IGIC7", "base": 20}]'::jsonb));
  assert public.falla(format('select erp.post_settlement(%L)', jsonb_build_object('company_id', e, 'intermediary', 'REP', 'date', '2026-03-15', 'gross', 214,
    'commission', 40, 'refunds', 0, 'net', 174)), 'returns registered'), 'los reembolsos son los de las devoluciones registradas';
  r := erp.post_settlement(jsonb_build_object('company_id', e, 'intermediary', 'REP', 'date', '2026-03-15', 'gross', 214, 'commission', 40, 'refunds', 21.40, 'net', 152.60));
  assert (r->>'pending')::numeric = 0 and public.saldo(e, '440', '2026-03-31') = 0 and public.saldo(e, '430', '2026-03-31') = 0, 'todo saldado';
end $$;

-- ---------- 7. «Hasta el cierre»: las devoluciones esperadas de diciembre y el IGIC del 4T son de quien estudia ----------
do $$ declare e uuid; begin
  e := (erp.create_case_company('malpais_cosmetica', 'until_closing')->>'company_id')::uuid;
  insert into public.ctx values ('U', e);
end $$;
select format('select erp.case_continue(%L, 3)', (select v from public.ctx where k = 'U')) from generate_series(1, 4) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'U'); r jsonb; begin
  assert exists (select 1 from erp.case_progress(e) p where p.n = 17 and p.status <> 'done'), 'el paso 17 queda pendiente';
  assert (erp.returns_month(e, 2026, 12)->>'done')::boolean = false and (select count(*) from erp.tax_settlements where company_id = e) = 3, 'faltan diciembre y el 4T';
  r := erp.returns_month_end(e, 2026, 12);
  assert (r->>'adjustment')::numeric = 11200 and (r->>'right_adjustment')::numeric = 3360, 'lo que se espera de diciembre: 11.200 y 3.360';
  assert (erp.departmental_pl(e, 2026, 12)#>>'{totals,result}')::numeric = (erp.departmental_pl((select v from public.ctx where k = 'E'), 2026, 12)#>>'{totals,result}')::numeric,
    'el mismo diciembre que el caso completo';
end $$;

-- ---------- 8. RLS: otra empresa no ve nada ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); t text; n int; begin
  foreach t in array array['payment_intermediaries', 'settlements', 'daily_sales_intermediaries', 'return_policies', 'sales_returns', 'return_months'] loop
    execute format('select count(*) from erp.%I', t) into n;
    assert n = 0, 'RLS: no ve ' || t;
    assert not has_table_privilege('authenticated', 'erp.' || t, 'insert') and not has_table_privilege('authenticated', 'erp.' || t, 'update'), 'solo se escribe con funciones: ' || t;
    assert not has_table_privilege('anon', 'erp.' || t, 'select'), 'anon no lee ' || t;
  end loop;
  assert erp.settlements_month(e, 2026, 1) is null and erp.returns_month(e, 2026, 1) is null and erp.online_kpis(e, 2026, 1) is null, 'RLS: sin lecturas';
  assert public.falla(format('select erp.save_intermediary(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no da de alta intermediarios';
  assert public.falla(format('select erp.post_settlement(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no liquida';
  assert public.falla(format('select erp.save_return_policy(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no cambia la política';
  assert public.falla(format('select erp.post_return(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no registra devoluciones';
  assert public.falla(format('select erp.returns_month_end(%L, 2026, 12)', e), 'No permission'), 'RLS: no ajusta el mes';
end $$;
reset role;

-- ---------- 9. Las funciones puras ----------
do $$ begin
  assert erp.gateway_fee(90080, 1.4, 0.25, 2000) = 1761.12, 'pasarela de enero: 1.261,12 + 500';
  assert erp.return_adjustment(6400, 5400, 6000) = 7000 and erp.return_adjustment(4800, 3600, 4000) = 5200, 'ajuste del pasivo';
  assert erp.return_adjustment(1920, 1620, 1800) = 2100 and erp.return_adjustment(0, 100, 0) = -100, 'ajuste del derecho, y al revés si sobra';
  assert erp.return_goods_cost(6400, 40, 75) = 1920, 'lo que se espera recuperar, al coste';
  assert erp.contribution_per_order(22288.88, 2000) = 11.14 and erp.contribution_per_order(100, 0) is null, 'por pedido';
  assert (select sum(o.web_canary) = 600 and sum(o.web_out) = 1400 and sum(o.mkt_canary) = 200 and sum(o.mkt_out) = 800
          from generate_series('2026-02-01'::date, '2026-02-28', interval '1 day') g cross join lateral erp.online_case_orders(g::date) o), 'el reparto por días suma el mes';
end $$;

\echo 'OK fase 117 · tienda online: comisión fija, liquidaciones, devoluciones esperadas, contribución por pedido y el caso Malpaís Cosmética'
