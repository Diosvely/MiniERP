-- =====================================================================
-- PRUEBAS FASE 144 · Prorrata: coste, cierre, modelos y Lopi (migración 0162, ADR 0138)
-- ---------------------------------------------------------------------
-- Las cifras salen de la norma: PGC, NRV 12.ª (el impuesto no deducible es precio de adquisición de lo comprado), Ley 37/1992,
-- arts. 102 a 106, Ley 20/1991, arts. 35 a 39, e instrucciones de los modelos (las bases, sin prorratear).
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local'), ('00000000-0000-0000-0000-0000000000b2', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null);
create table public.ctx (clave text primary key, valor uuid);
create or replace function public.v(p text) returns uuid language sql as $$ select valor from public.ctx where clave = p $$;
create or replace function public.pon(p text, p_valor uuid) returns void language sql as $$
  insert into public.ctx values (p, p_valor) on conflict (clave) do update set valor = excluded.valor $$;
create or replace function public.empresa(p_nombre text, p_territorio text default 'canary_islands') returns void language plpgsql as $$
declare x uuid; begin
  insert into erp.companies (name, industry, tax_territory, created_by) values (p_nombre || ' (ficticia)', 'services', p_territorio, auth.uid()) returning id into x;
  perform erp.create_fiscal_year(x, 2026); perform erp.setup_taxes(x);
  perform erp.create_posting_account(x, a, n) from (values ('70500001', 'Servicios'), ('43800001', 'Anticipos de clientes'), ('40700001', 'Anticipos a proveedores'),
    ('60000001', 'Compras'), ('60800001', 'Devoluciones de compras'), ('57200001', 'Banco')) s(a, n);
  perform public.pon('e', x);
  perform public.pon('c', (select partner_id from erp.create_partner(x, 'customer', 'Cliente (ficticio)', 'B11111119')));
  perform public.pon('p', (select partner_id from erp.create_partner(x, 'vendor', 'Proveedor (ficticio)', 'B12345674')));
end $$;
create or replace function public.linea(p_cuenta text, p_importe numeric, p_anticipo uuid default null, p_tipo text default 'IGIC7') returns jsonb language sql as $$
  select jsonb_strip_nulls(jsonb_build_object('account_no', p_cuenta, 'amount', p_importe, 'tax_code', p_tipo, 'advance_invoice_id', p_anticipo)) $$;
create or replace function public.venta(p_fecha date, p_operacion date, p_lineas jsonb, p_mas jsonb default '{}') returns uuid language sql as $$
  select invoice_id from erp.post_invoice(jsonb_build_object('company_id', public.v('e'), 'invoice_type', 'sale', 'partner_id', public.v('c'),
    'invoice_date', p_fecha, 'operation_date', p_operacion, 'lines', p_lineas) || p_mas) $$;
create or replace function public.compra(p_doc text, p_fecha date, p_lineas jsonb, p_mas jsonb default '{}') returns uuid language sql as $$
  select invoice_id from erp.post_invoice(jsonb_build_object('company_id', public.v('e'), 'invoice_type', 'purchase', 'partner_id', public.v('p'),
    'external_document_no', p_doc, 'invoice_date', p_fecha, 'lines', p_lineas) || p_mas) $$;
create or replace function public.saldo(p_cuenta text, p_desde date default '2026-01-01', p_hasta date default '2026-12-31') returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id and j.status = 'posted'
  join erp.gl_accounts g on g.id = l.gl_account_id where g.company_id = public.v('e') and g.account_no like p_cuenta || '%' and j.posting_date between p_desde and p_hasta $$;
create or replace function public.rect(p_de uuid, p_fecha date, p_lineas jsonb, p_doc text default 'R') returns uuid language sql as $$
  select q.invoice_id from erp.invoices i cross join lateral erp.post_invoice(jsonb_build_object('company_id', public.v('e'), 'invoice_type', i.invoice_type, 'partner_id', i.partner_id, 'document_kind', 'credit_memo',
    'corrected_invoice_id', i.id, 'external_document_no', case i.invoice_type when 'purchase' then p_doc end, 'invoice_date', p_fecha, 'lines', p_lineas)) q where i.id = p_de $$;
create or replace function public.rechaza(p_sql text, p_texto text) returns void language plpgsql as $$
declare n1 bigint := (select count(*) from erp.invoices) + (select count(*) from erp.journal_entries) + (select count(*) from erp.invoice_lines);
begin
  begin execute p_sql; exception when others then
    if sqlerrm not ilike '%' || p_texto || '%' then raise exception 'error inesperado: %', sqlerrm; end if;
    assert n1 = (select count(*) from erp.invoices) + (select count(*) from erp.journal_entries) + (select count(*) from erp.invoice_lines), 'no queda nada a medias';
    return;
  end;
  raise exception 'debía fallar con «%»', p_texto;
end $$;
create or replace function public.lopi(p_anio int, p_fecha date) returns jsonb language sql as $$
  select erp.chat_tool(public.v('e'), p_anio, 'impuestos', jsonb_build_object('fecha', p_fecha)) $$;
grant all on public.ctx to authenticated;
grant execute on all functions in schema public to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- Ayudas de esta fase ----------
reset role;
create or replace function public.nueva(p_nombre text, p_imp text, p_pct numeric) returns void language plpgsql as $$ begin
  perform public.empresa(p_nombre || ' ' || p_imp, case p_imp when 'VAT' then 'mainland' else 'canary_islands' end);
  perform erp.create_posting_account(public.v('e'), a, n) from (values ('62900001', 'Otros servicios'), ('60200001', 'Otros aprovisionamientos'), ('21700001', 'Ordenadores')) s(a, n);
  if p_pct is not null then perform erp.set_pro_rata(public.v('e'), p_imp, 2026, p_pct); end if;
end $$;
create or replace function public.caja(p_casilla text, p_trimestre int default null) returns numeric language sql as $$
  select sum(amount) from erp.tax_form_boxes(public.v('e'), 2026, p_trimestre) where box = p_casilla and section = 'deducible' $$;
-- lo que dice el almacén (y el coste de un activo) de cada línea
create or replace function public.nd(p_factura uuid, p_linea int) returns numeric language sql security definer as $$ select erp.stock_line_nondeductible(p_factura, p_linea) $$;
create or replace function public.prorrata(p_imp text) returns jsonb language sql as $$ select erp.pro_rata_calc(public.v('e'), p_imp, 2026) $$;
create or replace function public.liquida(p_imp text, p_trimestre int) returns void language sql as $$ select from erp.post_tax_settlement(public.v('e'), p_imp, 2026, p_trimestre) $$;
grant execute on all functions in schema public to authenticated;
set role authenticated;

-- ---------- 1. El coste no depende del orden de las líneas ----------
do $$
declare z record; f uuid; i int; g uuid; n int;
begin
  for z in select * from (values ('VAT', 'VAT21', 650.40, 433.60, 126, 1210, 4336, 433.60, 84), ('IGIC', 'IGIC7', 616.80, 411.20, 42, 1070, 4112, 411.20, 28)) x(i, c, merc, serv, ded, deuda, activo, gasto, nd) loop
    for i in 1..2 loop
      perform public.nueva('Orden ' || i, z.i, 60);
      f := public.compra('1', '2026-03-10', case i when 1 then jsonb_build_array(public.linea('60000001', 600, null, z.c), public.linea('62900001', 400, null, z.c))
                                                 else jsonb_build_array(public.linea('62900001', 400, null, z.c), public.linea('60000001', 600, null, z.c)) end);
      assert public.saldo('600') = z.merc and public.saldo('629') = z.serv, format('%s orden %s: %s y %s', z.i, i, public.saldo('600'), public.saldo('629'));
      assert public.saldo('472') = z.ded and public.saldo('400') = -z.deuda, 'la deducción y la deuda no cambian';
      assert public.nd(f, i) = z.merc - 600 and public.nd(f, 3 - i) = z.serv - 400, 'el almacén dice lo mismo que la contabilidad';
    end loop;
    -- la rectificativa entera lo deja todo a cero
    perform public.rect(f, '2026-03-20', jsonb_build_array(public.linea('62900001', 400, null, z.c), public.linea('60000001', 600, null, z.c)));
    assert public.saldo('6') = 0 and public.saldo('472') = 0 and public.saldo('400') = 0, 'la rectificativa deshace el reparto';

    -- un activo en la segunda línea se lleva su parte, y su abono también
    perform public.nueva('Activo', z.i, 60);
    f := public.compra('1', '2026-03-10', jsonb_build_array(public.linea('62900001', 400, null, z.c), public.linea('21700001', 4000, null, z.c)));
    assert public.saldo('217') = z.activo and public.saldo('629') = z.gasto, 'activo: ' || public.saldo('217');
    assert (select 4000 + nondeductible from erp.v_invoice_line_costs where invoice_id = f and line_no = 2) = z.activo, 'el coste que se propone para la ficha';
    perform erp.create_fixed_asset(jsonb_build_object('company_id', public.v('e'), 'name', 'Ordenador', 'asset_account_no', '21700001', 'cost', z.activo,
      'acquisition_date', '2026-03-10', 'start_date', '2026-03-10', 'useful_life_months', 48, 'invoice_id', f));
    perform public.rect(f, '2026-03-20', jsonb_build_array(public.linea('21700001', 1000, null, z.c)));
    assert (select cost from erp.fixed_assets where company_id = public.v('e')) = public.saldo('217') and public.saldo('217') = z.activo - 1000 - z.nd, 'la ficha y la cuenta bajan lo mismo';
  end loop;
  raise notice 'OK  · el impuesto no deducible se reparte igual en cualquier orden (IVA 650,40 / 433,60; IGIC 616,80 / 411,20), también en un activo';

  -- céntimos: con líneas que no dan exacto y una devolución dentro, la suma se conserva y coincide con el almacén
  perform public.nueva('Centimos', 'VAT', 37);
  for n in 1..12 loop
    g := public.compra('C' || n, '2026-04-10', jsonb_build_array(public.linea('60000001', 33.33 * n, null, 'VAT21'), public.linea('60200001', 0.01 * n, null, 'VAT21'),
      public.linea('62900001', 7.77, null, 'VAT21'), public.linea('60800001', 1.11, null, 'VAT21'), public.linea('60000001', 5.55, null, 'VAT10')));
    assert (select sum(nondeductible) from erp.v_invoice_line_costs where invoice_id = g) = (select sum(tax_amount - deductible_amount) from erp.invoice_tax_lines where invoice_id = g), 'no se pierde un céntimo';
    assert not exists (
      select 1 from (select l.gl_account_id, sum(l.sign * l.amount + coalesce(c.nondeductible, 0)) as coste from erp.invoice_lines l left join erp.v_invoice_line_costs c using (invoice_id, line_no) where l.invoice_id = g group by 1) a
      join (select j.gl_account_id, sum(j.debit - j.credit) as libro from erp.journal_lines j join erp.invoices i on i.entry_id = j.entry_id where i.id = g group by 1) b using (gl_account_id) where a.coste <> b.libro), 'cada cuenta = base + su parte';
  end loop;
  raise notice 'OK  · no se pierde ni un céntimo, y la contabilidad y el almacén redondean igual';
end $$;

-- ---------- 2. Recargo de equivalencia: nada se deduce ----------
do $$
declare i int;
begin
  for i in 1..2 loop
    perform public.nueva('Recargo ' || i, 'VAT', null);
    update erp.companies set vat_regime = 'equivalence_surcharge' where id = public.v('e');
    perform public.compra('1', '2026-03-10', case i when 1 then jsonb_build_array(public.linea('60000001', 600, null, 'VAT21'), public.linea('62900001', 400, null, 'VAT21'))
                                             else jsonb_build_array(public.linea('62900001', 400, null, 'VAT21'), public.linea('60000001', 600, null, 'VAT21')) end);
    -- 600 x 26,2 % = 157,20 y 400 x 26,2 % = 104,80
    assert public.saldo('600') = 757.20 and public.saldo('629') = 504.80 and public.saldo('400') = -1262 and public.saldo('472') = 0, 'recargo: ' || public.saldo('600');
  end loop;
  raise notice 'OK  · recargo de equivalencia: 757,20 y 504,80 en cualquier orden';
end $$;

-- ---------- 3. El anticipo no deja un saldo olvidado en la 407 ----------
do $$
declare z record; a uuid; f uuid;
begin
  for z in select * from (values ('VAT', 'VAT21', 1084, 5420, 84), ('IGIC', 'IGIC7', 1028, 5140, 28)) x(i, c, ant, coste, nd) loop
    perform public.nueva('Anticipo', z.i, 60);
    a := public.compra('A', '2026-02-10', jsonb_build_array(public.linea('40700001', 1000, null, z.c)), '{"is_advance": true}');
    assert public.saldo('407') = z.ant, 'el anticipo lleva dentro lo no deducible';
    f := public.compra('F1', '2026-03-10', jsonb_build_array(public.linea('60000001', 2000, null, z.c), public.linea('40700001', 300, a, z.c)));
    assert public.saldo('407') = z.ant * 0.7, 'sale en proporción a lo descontado: ' || public.saldo('407');
    assert public.nd(f, 1) = z.nd * 2, 'y el almacén lo ve: ' || public.nd(f, 1);
    perform public.compra('F2', '2026-04-10', jsonb_build_array(public.linea('60000001', 3000, null, z.c), public.linea('40700001', 700, a, z.c)));
    assert public.saldo('407') = 0 and public.saldo('600') = z.coste, format('%s: 407 %s, 600 %s', z.i, public.saldo('407'), public.saldo('600'));
    -- al devolver el anticipo con una rectificativa, vuelve lo mismo
    perform public.rect(f, '2026-04-20', jsonb_build_array(public.linea('60000001', 2000, null, z.c), public.linea('40700001', 300, a, z.c)));
    assert public.saldo('407') = z.ant * 0.3, 'vuelve a la 407: ' || public.saldo('407');
  end loop;

  -- otro año y otra prorrata: lo que no se dedujo en 2026 (84) sale entero, y lo de 2027 va al 80 %
  perform public.nueva('Anticipo entre años', 'VAT', 60); perform erp.create_fiscal_year(public.v('e'), 2027); perform erp.set_pro_rata(public.v('e'), 'VAT', 2027, 80);
  a := public.compra('A', '2026-12-10', jsonb_build_array(public.linea('40700001', 1000, null, 'VAT21')), '{"is_advance": true}');
  perform public.compra('F', '2027-01-20', jsonb_build_array(public.linea('60000001', 5000, null, 'VAT21'), public.linea('40700001', 1000, a, 'VAT21')));
  assert public.saldo('407', '2026-01-01', '2027-12-31') = 0 and public.saldo('600', '2027-01-01', '2027-12-31') = 5000 + 84 + 168, 'entre años: ' || public.saldo('600', '2027-01-01', '2027-12-31');
  -- y sin prorrata en el año de la factura final
  perform public.nueva('Anticipo y deduccion total', 'VAT', 60); perform erp.create_fiscal_year(public.v('e'), 2027);
  a := public.compra('A', '2026-12-10', jsonb_build_array(public.linea('40700001', 1000, null, 'VAT21')), '{"is_advance": true}');
  f := public.compra('F', '2027-01-20', jsonb_build_array(public.linea('60000001', 5000, null, 'VAT21'), public.linea('40700001', 1000, a, 'VAT21')));
  assert public.saldo('407', '2026-01-01', '2027-12-31') = 0 and public.saldo('600', '2027-01-01', '2027-12-31') = 5084, 'sin prorrata en 2027';
  assert (select deductible and deductible_amount = 840 and tax_amount = 840 from erp.invoice_tax_lines where invoice_id = f), 'el libro registro no cambia';
  raise notice 'OK  · el anticipo a un proveedor se cierra del todo, también entre años con distinta prorrata';
end $$;

-- ---------- 4. El cuarto trimestre exige la prorrata hecha y al día ----------
do $$
declare z record; r jsonb; q int;
begin
  for z in select * from (values ('VAT', 'VAT21', 'VAT_E20', '44', 21, -105), ('IGIC', 'IGIC7', 'IGIC_E', '39', 7, -35)) x(i, c, ex, caja, uno, dos) loop
    perform public.nueva('Cierre', z.i, 60);
    perform public.compra('1', '2026-05-10', jsonb_build_array(public.linea('60000001', 1000, null, z.c)));
    perform public.venta('2026-06-01', '2026-06-01', jsonb_build_array(public.linea('70500001', 700, null, z.c)));
    perform public.venta('2026-06-02', '2026-06-02', jsonb_build_array(public.linea('70500001', 300, null, z.ex)));
    for q in 1..3 loop perform public.liquida(z.i, q); end loop;
    perform public.rechaza(format('select public.liquida(%L, 4)', z.i), 'pro rata of 2026 is not regularized');
    perform erp.post_pro_rata_regularization(public.v('e'), z.i, 2026);
    assert public.caja(z.caja, 4) = z.uno and public.saldo('6391') = -z.uno, 'definitiva 70 %';

    -- llega otra compra de 1.000 y otra venta exenta de 1.000: la definitiva pasa al 35 %
    perform public.compra('2', '2026-12-10', jsonb_build_array(public.linea('60000001', 1000, null, z.c)));
    perform public.venta('2026-12-20', '2026-12-20', jsonb_build_array(public.linea('70500001', 1000, null, z.ex)));
    r := public.prorrata(z.i);
    assert (r->>'outdated')::boolean and (r->>'current_pct')::numeric = 35 and (r->>'current_adjustment')::numeric = z.dos and (r->>'adjustment')::numeric = z.uno, r::text;
    perform public.rechaza(format('select public.liquida(%L, 4)', z.i), 'out of date');
    perform erp.cancel_pro_rata_regularization(public.v('e'), z.i, 2026);
    perform erp.post_pro_rata_regularization(public.v('e'), z.i, 2026);
    perform public.liquida(z.i, 4);
    assert public.caja(z.caja, 4) = z.dos and public.saldo('6341') = -z.dos and public.saldo('6391') = 0, 'definitiva 35 %: ' || public.caja(z.caja, 4);
    assert public.saldo('472') = 0 and not (public.prorrata(z.i)->>'outdated')::boolean;
    assert (select provisional_pct from erp.pro_rata where company_id = public.v('e') and tax_type = z.i and year = 2027) = 35, 'la provisional de 2027';

    -- ajuste cero: la regularización también cuenta, aunque no tenga asiento
    perform public.nueva('Ajuste cero', z.i, 70);
    perform public.compra('1', '2026-05-10', jsonb_build_array(public.linea('60000001', 1000, null, z.c)));
    perform public.venta('2026-06-01', '2026-06-01', jsonb_build_array(public.linea('70500001', 700, null, z.c)));
    perform public.venta('2026-06-02', '2026-06-02', jsonb_build_array(public.linea('70500001', 300, null, z.ex)));
    perform erp.post_pro_rata_regularization(public.v('e'), z.i, 2026);
    perform public.rechaza(format('select erp.set_pro_rata(public.v(''e''), %L, 2026, 50)', z.i), 'already regularized');

    -- sin ventas no hay definitiva que calcular: sigue la provisional
    perform public.nueva('Sin ventas', z.i, 60);
    perform public.compra('1', '2026-05-10', jsonb_build_array(public.linea('60000001', 1000, null, z.c)));
    r := public.prorrata(z.i);
    assert (r->>'definitive_pct')::numeric = 60 and (r->>'adjustment')::numeric = 0 and (r->>'no_operations')::boolean and r->'lines' = '[]', r::text;
  end loop;

  -- los bienes de inversión van a la 6342 (10 puntos de 4.000 x 21 % = 84) y lo demás a la 6341 (10 puntos de 210 = 21)
  perform public.nueva('Inversion', 'VAT', 60);
  perform public.compra('1', '2026-05-10', jsonb_build_array(public.linea('62900001', 1000, null, 'VAT21'), public.linea('21700001', 4000, null, 'VAT21')));
  perform public.venta('2026-06-01', '2026-06-01', jsonb_build_array(public.linea('70500001', 500, null, 'VAT21')));
  perform public.venta('2026-06-02', '2026-06-02', jsonb_build_array(public.linea('70500001', 500, null, 'VAT_E20')));
  perform erp.post_pro_rata_regularization(public.v('e'), 'VAT', 2026);
  assert public.saldo('6341') = 21 and public.saldo('6342') = 84 and public.caja('44', 4) = -105, '6341 y 6342';
  assert public.saldo('217') = 4336, 'la regularización no cambia el coste del activo (NRV 12.ª)';
  raise notice 'OK  · el 4T no se liquida sin la prorrata al día; sin ventas sigue la provisional; 6341 y 6342 por separado';
end $$;

-- ---------- 5. Las bases de los modelos, enteras ----------
do $$
declare z record; f uuid;
begin
  for z in select * from (values ('VAT', 'VAT21', '28', '29', '48', '49', 126), ('IGIC', 'IGIC7', '26', '27', '80', '81', 42)) x(i, c, b, q, ba, qa, cuota) loop
    perform public.nueva('Modelos', z.i, 60);
    f := public.compra('1', '2026-03-10', jsonb_build_array(public.linea('60000001', 1000, null, z.c)));
    assert public.caja(z.b, 1) = 1000 and public.caja(z.q, 1) = z.cuota, z.i || ' trimestre: ' || public.caja(z.b, 1);
    assert public.caja(z.ba) = 1000 and public.caja(z.qa) = z.cuota, z.i || ' anual: ' || public.caja(z.ba);
    if z.i = 'VAT' then
      perform public.rect(f, '2026-03-20', jsonb_build_array(public.linea('60800001', 100, null, z.c)));
      assert public.caja('40', 1) = -100 and public.caja('41', 1) = -12.60, 'rectificación';
    end if;
  end loop;
  raise notice 'OK  · 303, 390, 420 y 425: base 1.000 y cuota deducible 126 o 42';
end $$;

-- ---------- 6. Inversión del sujeto pasivo al 60 %: dónde están los 28 ----------
do $$
declare r jsonb;
begin
  perform public.nueva('Inversion del sujeto pasivo', 'IGIC', 60);
  perform public.compra('1', '2026-03-10', jsonb_build_array(public.linea('62900001', 1000, null, 'IGIC7_ISP')));
  assert public.saldo('629') = 1028 and public.saldo('472') = 42 and public.saldo('477') = -70 and public.saldo('400') = -1000, 'asiento';
  r := public.lopi(2026, '2026-03-31')->'prorrata';
  assert (r->>'cuota_soportada')::numeric = 70 and (r->>'deducible')::numeric = 42 and (r->>'no_deducible')::numeric = 28 and (r->>'porcentaje_provisional')::numeric = 60, r::text;
  assert not r ? 'regularizacion', 'a mitad de año no hay nada que regularizar';
  assert public.lopi(2026, '2026-12-31')#>>'{prorrata,regularizacion}' = 'pendiente';
  perform public.nueva('Sin prorrata', 'IGIC', null);
  perform public.compra('1', '2026-03-10', jsonb_build_array(public.linea('62900001', 1000, null, 'IGIC7')));
  assert not public.lopi(2026, '2026-03-31') ? 'prorrata', 'sin prorrata, Lopi recibe lo de siempre';
  raise notice 'OK  · Lopi sabe qué parte se deduce y qué parte es coste';
end $$;

reset role;
\echo '=========== TODAS LAS PRUEBAS DE LA FASE 144 (PRORRATA) PASARON ==========='
