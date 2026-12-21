-- =====================================================================
-- PRUEBAS FASE 115 · Caso 1 de 5: un supermercado (migración 0131 · v0.92.0 · ADR 0103)
-- ---------------------------------------------------------------------
-- Diseño v0.92.0 (21-12-2026). Con el caso «Autoservicio Tajinaste Rojo, S. L. (ficticio)»:
--   1. la carga por meses: la empresa nace con la apertura y enero; erp.case_continue carga el resto;
--   2. enero exacto: un día de caja (10.278: 3.597,30 de efectivo, 6.653,98 de tarjeta neta y 26,72 de comisión); el mes
--      (ventas 300.000, IGIC 8.340, comisión 801,60, descuadre de 10,00 a la 678); compras 225.730 con 6.371,40 de IGIC;
--      variación −2.000; los cinco márgenes por familia; mermas desconocidas de 1.150; resultado 7.458,40;
--   3. los indicadores de enero (§3.4), con dos decimales, y el fondo de maniobra negativo;
--   4. el rappel: 1.246,35 a la 609 (IGIC 87,24); agosto: el margen de frescos baja al 20,75 %;
--   5. el IGIC de cada trimestre cuadra con el libro registro (los resúmenes de tiques están en él);
--   6. errores: una caja repetida el mismo día, efectivo + tarjeta que no suman el total, un recuento de un mes cerrado,
--      un mes ya contado y una merma en un mes contado; deshacer el último recuento;
--   7. «hasta el cierre»: el recuento de diciembre queda para quien estudia;
--   8. RLS: otra empresa no ve nada; 9. las funciones puras.
--   v0.93.0 (AF-134): el modelo 347 no lleva los resúmenes de tiques.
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
-- El resultado contable entre dos fechas: ingresos (7) − gastos (6)
create or replace function public.pyg(e uuid, d1 date, d2 date) returns numeric language sql stable as $$
  select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.posting_date between d1 and d2 and g.account_no ~ '^[67]';
$$;
grant execute on function public.pyg(uuid, date, date) to authenticated;
-- El movimiento (debe − haber) de una cuenta (prefijo) entre dos fechas
create or replace function public.mov(e uuid, p text, d1 date, d2 date) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.posting_date between d1 and d2 and g.account_no like p || '%';
$$;
grant execute on function public.mov(uuid, text, date, date) to authenticated;
-- Un indicador de la ficha del sector
create or replace function public.kpi(k jsonb, c text) returns numeric language sql immutable as $$
  select (x->>'value')::numeric from jsonb_array_elements(k->'kpis') x where x->>'code' = c;
$$;
grant execute on function public.kpi(jsonb, text) to authenticated;
-- Una familia del margen por familia
create or replace function public.fam(m jsonb, c text, campo text) returns numeric language sql immutable as $$
  select (x->>campo)::numeric from jsonb_array_elements(m->'families') x where x->>'code' = c;
$$;
grant execute on function public.fam(jsonb, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. La carga por meses ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('tajinaste_rojo', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  assert (r->>'left')::int = 11, 'nace con la apertura y enero: faltan 11 meses';
  assert (select control_mode from erp.companies where id = e) = 'guided', 'el caso va en modo guiado (nómina y apertura como asientos)';
  assert not exists (select 1 from erp.daily_sales where company_id = e and sale_date >= '2026-02-01'), 'febrero aún no está';
end $$;
select format('select erp.case_continue(%L)', (select v from public.ctx where k = 'E')) from generate_series(1, 11) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  r := erp.case_continue(e, 1);
  assert (r->>'done')::boolean and (r->>'left')::int = 0, 'cargado: no queda nada';
  assert (select count(*) from erp.daily_sales where company_id = e) = 363, '363 días de caja (cierra el 1-ene y el 25-dic)';
  assert (select count(*) from erp.goods_counts where company_id = e and status = 'posted') = 12, 'doce recuentos';
  assert public.falla(format('select erp.case_continue(%L)', '00000000-0000-0000-0000-000000000000'), 'permission'), 'sin permiso en otra empresa';
end $$;

-- ---------- 2. Enero exacto ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); d erp.daily_sales; m jsonb; l text; begin
  -- un día de caja
  select * into d from erp.daily_sales where company_id = e and sale_date = '2026-01-02';
  assert d.total = 10278 and d.total_base = 10000 and d.total_tax = 278, 'un día: 10.000 + 278 de IGIC = 10.278';
  assert d.cash = 3597.30 and d.card = 6680.70, '35 % en efectivo (3.597,30) y 65 % con tarjeta (6.680,70)';
  assert d.card_fee = 26.72 and d.card - d.card_fee = 6653.98, 'comisión 26,72 y tarjeta neta 6.653,98';
  select string_agg(g.account_no || ' ' || case when x.debit > 0 then 'D ' || x.debit else 'H ' || x.credit end, ' · ' order by x.line_no) into l
  from erp.journal_lines x join erp.gl_accounts g on g.id = x.gl_account_id where x.entry_id = d.entry_id;
  assert l = '57000001 D 3597.30 · 57200001 D 6653.98 · 62600001 D 26.72 · 70000001 H 3500.00 · 70000002 H 700.00 · 70000003 H 3200.00 · 70000004 H 1800.00 · 70000005 H 800.00 · 47710003 H 96.00 · 47710007 H 182.00',
    'el asiento del día: ' || l;
  assert exists (select 1 from erp.invoices i where i.id = d.invoice_id and i.document_kind = 'daily_summary' and i.total_amount = 10278),
    'el resumen de tiques va al libro registro';
  -- el mes
  m := erp.daily_sales_month(e, 2026, 1);
  assert (m#>>'{totals,base}')::numeric = 300000 and (m#>>'{totals,tax}')::numeric = 8340, 'ventas 300.000 e IGIC 8.340';
  assert (m#>>'{totals,cash}')::numeric = 107919 and (m#>>'{totals,card}')::numeric = 200421, 'efectivo 107.919 y tarjeta 200.421';
  assert (m#>>'{totals,card_fee}')::numeric = 801.60 and public.mov(e, '626', '2026-01-01', '2026-01-31') = 801.60, 'comisión 801,60';
  assert (m#>>'{totals,tickets}')::int = 12000 and (m#>>'{totals,days}')::int = 30, '12.000 tiques en 30 días';
  assert (m#>>'{totals,shortage}')::numeric = 10 and public.mov(e, '678', '2026-01-01', '2026-01-31') = 10, 'descuadre de 10,00 a la 678';
  assert (select cash_counted from erp.daily_sales where company_id = e and sale_date = '2026-01-20') = 3587.30, 'el 20-01 se cuentan 3.587,30';
  assert public.mov(e, '778', '2026-01-01', '2026-12-31') = 0, 'ningún sobrante';
  -- compras
  assert (select sum(i.total_base) from erp.invoices i join erp.business_partners bp on bp.id = i.partner_id
          where i.company_id = e and i.invoice_type = 'purchase' and i.document_kind = 'invoice' and bp.payment_days in (30, 60)
            and i.invoice_date between '2026-01-01' and '2026-01-31') = 225730, 'compras de enero: 225.730';
  assert (select sum(i.total_tax) from erp.invoices i join erp.business_partners bp on bp.id = i.partner_id
          where i.company_id = e and i.invoice_type = 'purchase' and i.document_kind = 'invoice' and bp.payment_days in (30, 60)
            and i.invoice_date between '2026-01-01' and '2026-01-31') = 6371.40, 'IGIC soportado de las compras: 6.371,40';
  assert public.mov(e, '60000004', '2026-01-01', '2026-01-31') = 41200, 'bebidas: 41.200';
  -- recuento y margen por familia
  assert public.mov(e, '610', '2026-01-01', '2026-01-31') = -2000, 'variación de existencias: −2.000';
  assert public.mov(e, '300', '2026-01-01', '2026-01-31') = 123500, 'existencias a 31-01: 123.500';
  m := erp.goods_margin(e, 2026, 1);
  assert (m->>'counted')::boolean, 'enero contado';
  assert public.fam(m, 'FRE', 'real_cost') = 78000 and public.fam(m, 'FRE', 'margin') = 27000 and public.fam(m, 'FRE', 'margin_pct') = 25.71, 'frescos 25,71 %';
  assert public.fam(m, 'PAN', 'margin') = 8550 and public.fam(m, 'PAN', 'margin_pct') = 40.71, 'panadería 40,71 %';
  assert public.fam(m, 'ALI', 'margin') = 20420 and public.fam(m, 'ALI', 'margin_pct') = 21.27, 'alimentación 21,27 %';
  assert public.fam(m, 'BEB', 'margin') = 13300 and public.fam(m, 'BEB', 'margin_pct') = 24.63, 'bebidas 24,63 %';
  assert public.fam(m, 'DRO', 'margin') = 7000 and public.fam(m, 'DRO', 'margin_pct') = 29.17, 'droguería 29,17 %';
  assert (m#>>'{totals,real_cost}')::numeric = 223730 and (m#>>'{totals,margin}')::numeric = 76270 and (m#>>'{totals,margin_pct}')::numeric = 25.42,
    'total: coste real 223.730 y margen 76.270 (25,42 %)';
  assert (m#>>'{totals,theoretical_cost}')::numeric = 219330, 'coste teórico 219.330';
  assert (m#>>'{totals,known_shrink}')::numeric = 3250 and (m#>>'{totals,unknown_shrink}')::numeric = 1150, 'mermas: conocida 3.250 y desconocida 1.150';
  assert public.fam(m, 'FRE', 'unknown_shrink') = 500 and public.fam(m, 'PAN', 'unknown_shrink') = 0 and public.fam(m, 'ALI', 'unknown_shrink') = 400
     and public.fam(m, 'BEB', 'unknown_shrink') = 100 and public.fam(m, 'DRO', 'unknown_shrink') = 150, 'desconocida por familia: 500, 0, 400, 100, 150';
  -- resultado
  assert public.pyg(e, '2026-01-01', '2026-01-31') = 7458.40, 'resultado de enero: 7.458,40';
end $$;

-- ---------- 3. Los indicadores de enero ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); k jsonb; begin
  k := erp.sector_kpis(e, 2026, 1);
  assert k->>'template' = 'retail' and (k#>>'{facts,surface_m2}')::numeric = 600, 'plantilla de comercio, 600 m²';
  assert public.kpi(k, 'gross_margin') = 25.42, 'margen bruto 25,42 %';
  assert public.kpi(k, 'shrink') = 1.47, 'merma sobre ventas 1,47 %';
  assert (select (x#>>'{parts,known_pct}')::numeric = 1.08 and (x#>>'{parts,unknown_pct}')::numeric = 0.38
          from jsonb_array_elements(k->'kpis') x where x->>'code' = 'shrink'), 'conocida 1,08 % y desconocida 0,38 %';
  assert public.kpi(k, 'stock_days') = 16.97, 'días de stock 16,97 (122.500 / 223.730 × 31)';
  assert public.kpi(k, 'payment_period') = 47.91, 'periodo medio de pago 47,91 días';
  assert public.kpi(k, 'collection_period') = 0, 'periodo medio de cobro 0 días';
  assert public.kpi(k, 'cash_cycle') = -30.94, 'ciclo del dinero −30,94 días';
  assert public.kpi(k, 'sales_m2') = 500, 'ventas por m² 500 €';
  assert public.kpi(k, 'avg_ticket') = 25.70, 'tique medio 25,70 €';
  assert public.kpi(k, 'net_margin') = 2.49, 'resultado sobre ventas 2,49 %';
  assert public.kpi(k, 'working_capital') < 0, 'fondo de maniobra negativo: los proveedores financian la tienda';
  assert (select (x#>>'{parts,current_liabilities}')::numeric > (x#>>'{parts,current_assets}')::numeric
          from jsonb_array_elements(k->'kpis') x where x->>'code' = 'working_capital'), 'el pasivo corriente supera al activo corriente';
end $$;

-- ---------- 4. Rappel y agosto ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m jsonb; i erp.invoices; begin
  assert public.mov(e, '609', '2026-03-31', '2026-03-31') = -1246.35, 'rappel de bebidas: 1.246,35 a la 609';
  select * into i from erp.invoices where company_id = e and document_kind = 'credit_memo' and external_document_no = 'RAP-1T';
  assert i.total_base = -1246.35 or i.total_base = 1246.35, 'la rectificativa del rappel';
  assert abs(i.total_tax) = 87.24, 'con su IGIC: 87,24';
  m := erp.goods_margin(e, 2026, 3);
  assert public.fam(m, 'BEB', 'rebates') = 1246.35 and public.fam(m, 'BEB', 'unknown_shrink') = 105, 'el rappel baja el coste, pero no es merma';
  -- la factura de bebidas del 16-03 se paga por lo pendiente, después del rappel
  assert not exists (select 1 from erp.open_items(e, '2026-12-31') o join erp.business_partners bp on bp.id = o.partner_id
                     where bp.payment_days = 60 and o.invoice_date <= '2026-10-31' and o.pending <> 0), 'nada vencido sin pagar';
  m := erp.goods_margin(e, 2026, 8);
  assert public.fam(m, 'FRE', 'margin_pct') = 20.75, 'agosto: el margen de frescos baja al 20,75 %';
  assert public.fam(m, 'FRE', 'known_shrink') = 8185, 'agosto: merma conocida de frescos 2.185 + 6.000 de la avería';
  assert (m#>>'{totals,sales}')::numeric = 345000, 'agosto vende más que enero (345.000)';
  assert public.pyg(e, '2026-08-01', '2026-08-31') < public.pyg(e, '2026-07-01', '2026-07-31'), 'y gana menos que julio, que vende menos';
end $$;

-- ---------- 5. El IGIC cuadra con el libro registro ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert (select count(*) from erp.tax_settlements where company_id = e and status = 'posted' and year = 2026) = 4, 'cuatro liquidaciones';
  assert (select sum(abs(register_difference)) from erp.tax_settlements where company_id = e) = 0, 'sin diferencias con la contabilidad';
  assert public.mov(e, '477', '2026-01-01', '2026-12-31') = 0, 'la 477 queda liquidada';
end $$;

-- ---------- 5 bis. AF-134 (v0.93.0): el modelo 347 no lleva los resúmenes de tiques ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.form_347(e, 2026) f join erp.business_partners bp on bp.id = f.partner_id
                     where bp.name = 'Clientes de contado (tiques)'), 'AF-134: los tiques no son operaciones con un tercero identificado';
  assert exists (select 1 from erp.form_347(e, 2026) f where f.op_key = 'A'), 'las compras a los proveedores siguen en el 347';
end $$;

-- ---------- 6. Errores ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); o uuid; begin
  assert public.falla(format('select erp.post_daily_sales(%L)', jsonb_build_object('company_id', e, 'date', '2026-01-02', 'tickets', 1,
    'lines', '[{"family": "FRE", "base": 10}]'::jsonb, 'cash', 10, 'card', 0)), 'already posted'), 'una caja repetida el mismo día';
  assert public.falla(format('select erp.post_daily_sales(%L)', jsonb_build_object('company_id', e, 'date', '2026-12-25', 'tickets', 1,
    'lines', '[{"family": "BEB", "base": 100}]'::jsonb, 'cash', 100, 'card', 0)), 'must be the total'), 'efectivo + tarjeta deben ser el total (107)';
  assert public.falla(format('select erp.post_daily_sales(%L)', jsonb_build_object('company_id', e, 'date', '2026-12-25', 'tickets', 1,
    'lines', '[{"family": "XXX", "base": 100}]'::jsonb, 'cash', 100, 'card', 0)), 'Unknown family'), 'una familia que no existe';
  assert public.falla(format('select erp.post_goods_count(%L, 2026, 12, %L)', e, '[]'), 'already counted'), 'un mes ya contado';
  assert public.falla(format('select erp.post_goods_count(%L, 2026, 6, %L)', e, '[]'), 'already counted'), 'un mes anterior al último contado';
  assert public.falla(format('select erp.record_shrinkage(%L)', jsonb_build_object('company_id', e, 'family', 'FRE', 'date', '2026-11-03',
    'amount', 10, 'reason', 'expired')), 'already counted'), 'una merma en un mes ya contado';
  assert public.falla(format('select erp.undo_goods_count(%L, 2026, 11)', e), 'Only the last'), 'solo se deshace el último recuento';
  assert public.falla(format('select erp.save_goods_family(%L)', jsonb_build_object('company_id', e, 'code', 'XX', 'name', 'X',
    'target_margin', 20, 'tax_code', 'IGIC7', 'payment_days', 90)), '60 days'), 'plazo de pago de más de 60 días';
  -- un recuento de un mes cerrado (empresa mes a mes con enero cerrado)
  insert into erp.companies (name, industry, tax_territory, control_mode, created_by)
  values ('Tienda Cerrada (ficticia)', 'retail', 'canary_islands', 'guided', auth.uid()) returning id into o;
  insert into public.ctx values ('O', o);
  perform erp.start_accounting(o, '2026-01-01', true);
  perform erp.save_goods_family(jsonb_build_object('company_id', o, 'code', 'ALI', 'name', 'Alimentación', 'target_margin', 22, 'tax_code', 'IGIC3'));
  perform erp.close_month(o, true);
  assert public.falla(format('select erp.post_goods_count(%L, 2026, 1, %L)', o, '[{"family": "ALI", "final_value": 0}]'), 'is closed'),
    'un recuento de un mes cerrado';
  assert public.falla(format('select erp.post_goods_count(%L, 2026, 2, %L)', o, '[]'), 'every family'), 'el recuento lleva todas las familias';
end $$;

-- ---------- 7. «Hasta el cierre»: el recuento de diciembre es de quien estudia; deshacer y rehacer ----------
do $$ declare r jsonb; e uuid; m jsonb; begin
  r := erp.create_case_company('tajinaste_rojo', 'until_closing');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('U', e);
end $$;
select format('select erp.case_continue(%L, 3)', (select v from public.ctx where k = 'U')) from generate_series(1, 4) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'U'); m jsonb; r jsonb; begin
  assert (select count(*) from erp.goods_counts where company_id = e and status = 'posted') = 11, 'once recuentos: diciembre falta';
  m := erp.goods_margin(e, 2026, 12);
  assert not (m->>'counted')::boolean and (m#>>'{totals,real_cost}') is null, 'sin recuento no hay coste real';
  assert exists (select 1 from erp.case_progress(e) p where p.n = 16 and p.status <> 'done'), 'el paso 16 queda pendiente';
  r := erp.post_goods_count(e, 2026, 12, '[{"family": "FRE", "final_value": 18500}, {"family": "PAN", "final_value": 1500},
    {"family": "ALI", "final_value": 53000}, {"family": "BEB", "final_value": 30500}, {"family": "DRO", "final_value": 20000}]');
  assert (r->>'variation')::numeric = 0 and r->>'entry_no' is null, 'mismas existencias: recuento sin asiento';
  assert (erp.goods_margin(e, 2026, 12)#>>'{totals,margin_pct}')::numeric = 25.42, 'diciembre: 25,42 %';
  r := erp.undo_goods_count(e, 2026, 12);
  r := erp.post_goods_count(e, 2026, 12, '[{"family": "FRE", "final_value": 18000}, {"family": "PAN", "final_value": 1500},
    {"family": "ALI", "final_value": 53000}, {"family": "BEB", "final_value": 30500}, {"family": "DRO", "final_value": 20000}]');
  assert (r->>'variation')::numeric = 500 and public.mov(e, '61000001', '2026-12-31', '2026-12-31') = 500, 'faltan 500 de frescos: 610 D 500';
  assert (erp.goods_margin(e, 2026, 12)->'families'->0->>'unknown_shrink')::numeric = 1100, 'y la merma desconocida de frescos sube a 1.100';
  r := erp.undo_goods_count(e, 2026, 12);
  assert public.mov(e, '61000001', '2026-12-31', '2026-12-31') = 0, 'deshecho: el contraasiento lo anula';
  assert not (erp.goods_margin(e, 2026, 12)->>'counted')::boolean, 'diciembre vuelve a estar sin contar';
end $$;

-- ---------- 8. RLS: otra empresa no ve nada ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.goods_families where company_id = e), 'RLS: no ve las familias';
  assert not exists (select 1 from erp.daily_sales where company_id = e), 'RLS: no ve la caja';
  assert not exists (select 1 from erp.daily_sales_lines where company_id = e), 'RLS: no ve las líneas de caja';
  assert not exists (select 1 from erp.goods_counts where company_id = e), 'RLS: no ve los recuentos';
  assert not exists (select 1 from erp.goods_shrinkage where company_id = e), 'RLS: no ve las mermas';
  assert not exists (select 1 from erp.business_facts where company_id = e), 'RLS: no ve los datos del negocio';
  assert not exists (select 1 from erp.case_loads where company_id = e), 'RLS: no ve la carga del caso';
  assert erp.daily_sales_month(e, 2026, 1) is null and erp.goods_margin(e, 2026, 1) is null and erp.sector_kpis(e, 2026, 1) is null,
    'RLS: sin caja, margen ni indicadores';
  assert public.falla(format('select erp.post_daily_sales(%L)', jsonb_build_object('company_id', e, 'date', '2026-12-25')), 'No permission'), 'RLS: no apunta caja';
  assert public.falla(format('select erp.post_goods_count(%L, 2026, 12, %L)', e, '[]'), 'No permission'), 'RLS: no cuenta';
  assert public.falla(format('select erp.record_shrinkage(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no apunta mermas';
  assert public.falla(format('select erp.save_business_facts(%L)', jsonb_build_object('company_id', e, 'year', 2026)), 'No permission'), 'RLS: no cambia la ficha';
end $$;
reset role;

-- ---------- 9. Las funciones puras ----------
do $$ begin
  assert erp.goods_theoretical_cost(105000, 28) = 75600, 'coste teórico de frescos: 105.000 × 0,72';
  assert erp.goods_unknown_shrink(18000, 78500, 75600, 1900, 18500) = 500, 'merma desconocida de frescos: 500';
  assert erp.card_fee(6680.70, 0.4) = 26.72, 'comisión del día: 26,72';
end $$;

\echo 'OK fase 115 · supermercado: caja diaria, recuento por familia, ficha del sector y el caso Tajinaste Rojo'
