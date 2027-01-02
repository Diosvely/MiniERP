-- =====================================================================
-- PRUEBAS FASE 143 · Cierre de IVA e IGIC (migración 0161 · v1.21.6 · ADR 0137)
-- ---------------------------------------------------------------------
-- Lo esperado sale de la norma (Ley 37/1992, arts. 99, 114 y 115; Ley 20/1991, arts. 33, 44 y 45), de las instrucciones de los modelos
-- 303, 390, 420 y 425, y de la auditoría externa 04A, no del código.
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
create or replace function public.cobro(p_factura uuid, p_fecha date, p_importe numeric) returns void language sql as $$
  select from erp.post_payment(jsonb_build_object('company_id', public.v('e'), 'payment_type', 'collection', 'partner_id', public.v('c'), 'payment_date', p_fecha,
    'cash_account_no', '57200001', 'amount', p_importe, 'applications', jsonb_build_array(jsonb_build_object('invoice_id', p_factura, 'amount', p_importe)))) $$;
create or replace function public.cuota(p_trimestre int, p_tipo text default 'IGIC') returns numeric language sql as $$
  select (erp.tax_settlement_calc(public.v('e'), p_tipo, 2026, p_trimestre)->>'output_tax')::numeric $$;
create or replace function public.saldo(p_cuenta text, p_desde date default '2026-01-01', p_hasta date default '2026-12-31') returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id and j.status = 'posted'
  join erp.gl_accounts g on g.id = l.gl_account_id where g.company_id = public.v('e') and g.account_no like p_cuenta || '%' and j.posting_date between p_desde and p_hasta $$;
create or replace function public.rect(p_de uuid, p_fecha date, p_lineas jsonb, p_doc text default 'R') returns uuid language sql as $$
  select q.invoice_id from erp.invoices i cross join lateral erp.post_invoice(jsonb_build_object('company_id', public.v('e'), 'invoice_type', i.invoice_type, 'partner_id', i.partner_id, 'document_kind', 'credit_memo',
    'corrected_invoice_id', i.id, 'external_document_no', case i.invoice_type when 'purchase' then p_doc end, 'invoice_date', p_fecha, 'lines', p_lineas)) q where i.id = p_de $$;
create or replace function public.pago(p_factura uuid, p_fecha date, p_importe numeric) returns uuid language sql as $$
  select payment_id from erp.post_payment(jsonb_build_object('company_id', public.v('e'), 'payment_type', 'payment', 'partner_id', public.v('p'), 'payment_date', p_fecha,
    'cash_account_no', '57200001', 'applications', jsonb_build_array(jsonb_build_object('invoice_id', p_factura, 'amount', p_importe)))) $$;
create or replace function public.devuelve(p_factura uuid, p_fecha date, p_importe numeric, p_asiento uuid default null) returns uuid language sql as $$
  select payment_id from erp.post_refund(jsonb_build_object('company_id', public.v('e'), 'partner_id', (select partner_id from erp.invoices where id = p_factura), 'payment_date', p_fecha,
    'cash_account_no', '57200001', 'entry_id', p_asiento, 'applications', jsonb_build_array(jsonb_build_object('invoice_id', p_factura, 'amount', p_importe)))) $$;
create or replace function public.abierta(p_factura uuid) returns text language sql as $$
  select o.status || ' ' || o.pending from erp.open_items(public.v('e'), '2026-12-31') o where o.invoice_id = p_factura $$;
create or replace function public.soportado(p_trimestre int, p_tipo text default 'IGIC') returns numeric language sql as $$
  select (erp.tax_settlement_calc(public.v('e'), p_tipo, 2026, p_trimestre)->>'input_tax')::numeric $$;
grant all on public.ctx to authenticated;
-- Un asiento a mano de dos líneas
create or replace function public.a_mano(p_fecha date, p_debe text, p_haber text, p_importe numeric) returns uuid language plpgsql as $$ declare x uuid; begin
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description) select public.v('e'), id, p_fecha, 'A mano' from erp.fiscal_years where company_id = public.v('e') returning id into x;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select x, public.v('e'), n, g.id, case n when 1 then p_importe else 0 end, case n when 2 then p_importe else 0 end
  from (values (1, p_debe), (2, p_haber)) s(n, c) join erp.gl_accounts g on g.company_id = public.v('e') and g.account_no like s.c || '%' and g.account_type = 'posting';
  perform erp.post_entry(x); return x; end $$;
create or replace function public.rechaza(p_sql text, p_texto text) returns void language plpgsql as $$ begin
  begin execute p_sql; exception when others then
    if sqlerrm not ilike '%' || p_texto || '%' then raise exception 'error inesperado: %', sqlerrm; end if; return;
  end;
  raise exception 'debía fallar con «%»', p_texto; end $$;
-- Borrador y registro de un trimestre, y una casilla de un modelo
create or replace function public.calc(p_tipo text, p_anio int, p_t int, p_devolver boolean default false) returns jsonb language sql as $$
  select erp.tax_settlement_calc(public.v('e'), p_tipo, p_anio, p_t, p_devolver) $$;
create or replace function public.liquida(p_tipo text, p_anio int, p_t int, p_devolver boolean default false, p_acepta boolean default false) returns text language sql as $$
  select outcome || ' ' || final_result::numeric(15,2) from erp.post_tax_settlement(public.v('e'), p_tipo, p_anio, p_t, p_devolver, p_acepta) $$;
create or replace function public.casilla(p_anio int, p_t int, p_box text) returns numeric language sql as $$
  select amount from erp.tax_form_boxes(public.v('e'), p_anio, p_t) where box = p_box and section = 'resultado' $$;
create or replace function public.lopi(p_anio int, p_fecha date) returns jsonb language sql as $$
  select erp.chat_tool(public.v('e'), p_anio, 'impuestos', jsonb_build_object('fecha', p_fecha)) $$;
grant execute on all functions in schema public to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. La devolución es del saldo a 31 de diciembre, en los dos impuestos ----------
-- Compras de 1.000 (3T) y 500 (4T). IVA 21 %: 210 + 105 = 315. IGIC 7 %: 70 + 35 = 105. En enero se vende por 1.000
do $$
declare z record; s uuid; r jsonb;
begin
  for z in select * from (values ('mainland', 'VAT', 'VAT21', 210, 105), ('canary_islands', 'IGIC', 'IGIC7', 70, 35)) x(t, i, c, a, b) loop
    perform public.empresa('Cierre ' || z.i, z.t); perform erp.create_fiscal_year(public.v('e'), 2027);
    perform public.compra('T3', '2026-09-10', jsonb_build_array(public.linea('60000001', 1000, null, z.c)));
    perform public.liquida(z.i, 2026, 3);
    perform public.compra('T4', '2026-12-10', jsonb_build_array(public.linea('60000001', 500, null, z.c)));
    r := public.calc(z.i, 2026, 4);
    assert (r->>'refundable')::numeric = z.a + z.b and (r->>'can_refund')::boolean, 'lo que se puede pedir: ' || r::text;

    assert public.liquida(z.i, 2026, 4, true) = 'refund ' || (-z.a - z.b)::numeric(15,2), 'se pide el saldo entero';
    assert public.saldo('4700') = z.a + z.b, 'la 4700 no se duplica: ' || public.saldo('4700');
    assert (select count(*) from erp.journal_lines l join erp.tax_settlements t on t.entry_id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
            where t.company_id = public.v('e') and t.quarter = 4 and t.status = 'posted' and g.account_no like '4700%') = 1, 'un solo apunte en la 4700';
    r := public.calc(z.i, 2026, 4, false);
    assert r->>'outcome' = 'refund' and (r->>'final_result')::numeric = -z.a - z.b, 'al reabrir, lo registrado: ' || r::text;
    r := public.lopi(2026, '2026-12-31');
    assert jsonb_array_length(r->'a_favor') = 1 and r#>>'{a_favor,0,concepto}' like '%devolución%sin cobrar%' and (r#>>'{a_favor,0,importe}')::numeric = z.a + z.b, 'Lopi: ' || r::text;

    perform public.venta('2027-01-15', '2027-01-15', jsonb_build_array(public.linea('70500001', 1000, null, z.c)));
    r := public.calc(z.i, 2027, 1);
    assert (r->>'carry_available')::numeric = 0 and (r->>'final_result')::numeric = z.a, 'lo pedido ya no se compensa: ' || r::text;
    if z.i = 'VAT' then
      assert public.casilla(2026, 4, '110') = 210 and public.casilla(2026, 4, '78') = 210 and public.casilla(2026, 4, '87') = 0 and public.casilla(2026, 4, '71') = -315, '303: 69 = 66 - 78';
      assert public.casilla(2026, null, '98') = 315 and public.casilla(2026, null, '97') = 0 and public.casilla(2026, null, '662') = 0, '390';
    else
      assert public.casilla(2026, 4, '43') = 70 and public.casilla(2026, 4, '45') = -105, '420: 45 = 41 - 43';
      assert public.casilla(2026, null, '119') = 105 and public.casilla(2026, null, '118') = 0, '425';
    end if;

    -- deshacer la devolución devuelve el saldo una sola vez; compensando, quedan 105 o 35 después de la venta
    select id into s from erp.tax_settlements where company_id = public.v('e') and quarter = 4 and status = 'posted';
    perform erp.cancel_tax_settlement(s);
    assert (public.calc(z.i, 2026, 4)->>'carry_available')::numeric = z.a, 'el saldo anterior vuelve una vez';
    assert public.liquida(z.i, 2026, 4) = 'carry_forward ' || (-z.b)::numeric(15,2), 'a compensar';
    if z.i = 'VAT' then
      assert public.casilla(2026, 4, '78') = 0 and public.casilla(2026, 4, '87') = 210 and public.casilla(2026, null, '97') = 105 and public.casilla(2026, null, '662') = 210, '303 y 390 al compensar';
    else
      assert public.casilla(2026, 4, '43') = 70 and public.casilla(2026, 4, '45') = -105 and public.casilla(2026, null, '118') = 105, '420 y 425 al compensar';
    end if;
    assert public.liquida(z.i, 2027, 1) = 'zero 0.00', 'el 1T se paga con el saldo';
    r := public.lopi(2027, '2027-03-31');
    assert (r#>>'{a_favor,0,importe}')::numeric = z.b and r#>>'{a_favor,0,concepto}' like '%a compensar', 'quedan: ' || r::text;
    if z.i = 'VAT' then
      assert public.casilla(2027, null, '85') = 210, '390, casilla 85: solo lo aplicado, no los 315';
    end if;
  end loop;
  raise notice 'OK  · devolución de 315 (IVA) y 105 (IGIC), sin duplicar la 4700 ni volver a ofrecer el saldo; y compensando, también';
end $$;

-- Con el 4T sin actividad, o positivo y menor que el saldo, también se puede pedir
do $$
declare v_venta int; r jsonb;
begin
  foreach v_venta in array array[0, 400] loop
    perform public.empresa('Cierre ' || v_venta, 'mainland');
    perform public.compra('T3', '2026-09-10', jsonb_build_array(public.linea('60000001', 1000, null, 'VAT21')));
    perform public.liquida('VAT', 2026, 3);
    if v_venta > 0 then perform public.venta('2026-12-10', '2026-12-10', jsonb_build_array(public.linea('70500001', v_venta, null, 'VAT21'))); end if;
    assert public.liquida('VAT', 2026, 4, true) = 'refund ' || (v_venta * 0.21 - 210)::numeric(15,2), 'con una venta de ' || v_venta;
    assert public.saldo('4700') = 210 - v_venta * 0.21 and public.saldo('477') = 0, '4700 y 477';
  end loop;
  -- y fuera del 4T, o sin saldo a favor, no
  perform public.empresa('Sin saldo', 'mainland');
  perform public.venta('2026-12-10', '2026-12-10', jsonb_build_array(public.linea('70500001', 100, null, 'VAT21')));
  r := public.calc('VAT', 2026, 4, true);
  assert not (r->>'can_refund')::boolean and r->>'outcome' = 'payable' and (r->>'final_result')::numeric = 21, r::text;
  perform public.compra('T1', '2026-02-10', jsonb_build_array(public.linea('60000001', 100, null, 'VAT21')));
  assert public.calc('VAT', 2026, 1, true)->>'outcome' = 'carry_forward', 'en el 1T, solo compensar';
  raise notice 'OK  · sin actividad se piden 210, y con 84 a ingresar, 126; fuera del 4T no se puede';
end $$;

-- ---------- 2. Cuatro años: 100 de 2022 y 60 de 2025, frente a 150 del 3T de 2026 ----------
do $$
declare r jsonb;
begin
  perform public.empresa('Antigua', 'mainland');
  perform erp.create_fiscal_year(public.v('e'), y) from generate_series(2022, 2025) y;
  perform public.compra('A1', '2022-02-10', jsonb_build_array(public.linea('60000001', 1000, null, 'VAT10'))); perform public.liquida('VAT', 2022, 1);
  perform public.compra('A2', '2025-02-10', jsonb_build_array(public.linea('60000001', 600, null, 'VAT10'))); perform public.liquida('VAT', 2025, 1);
  r := public.calc('VAT', 2026, 1);
  assert (r->>'carry_available')::numeric = 160 and (r->>'carry_expired')::numeric = 0, 'el 1T de 2026 se presenta a los cuatro años justos: aún vale. ' || r::text;
  perform public.venta('2026-09-10', '2026-09-10', jsonb_build_array(public.linea('70500001', 1500, null, 'VAT10')));
  r := public.calc('VAT', 2026, 3);
  assert (r->>'carry_available')::numeric = 60 and (r->>'carry_expired')::numeric = 100 and (r->>'final_result')::numeric = 90, 'solo 60: ' || r::text;
  assert r#>>'{carry_items,0,expires_on}' = '2026-04-20' and public.casilla(2026, 3, '110') = 60 and public.casilla(2026, 3, '71') = 90, 'fecha y casillas: ' || r::text;
  assert public.liquida('VAT', 2026, 3) = 'payable 90.00', 'se ingresan 90';
  assert public.saldo('4700', '2022-01-01') = 100, 'lo caducado sigue en la 4700';
  -- primero lo más antiguo: lo que se usa a tiempo es lo de 2022
  perform erp.cancel_tax_settlement(id) from erp.tax_settlements where company_id = public.v('e') and year = 2026 and status = 'posted';
  perform public.venta('2026-02-10', '2026-02-10', jsonb_build_array(public.linea('70500001', 1000, null, 'VAT10')));
  perform public.liquida('VAT', 2026, 1);
  r := public.calc('VAT', 2026, 3);
  assert (r->>'carry_available')::numeric = 60 and (r->>'carry_expired')::numeric = 0, 'se gastó lo de 2022: ' || r::text;
  raise notice 'OK  · cuatro años: se compensan 60 y se ingresan 90; los 100 de 2022 se avisan y no se borran';
end $$;

-- ---------- 3. Desvíos que se anulan: se aceptan a propósito y quedan guardados ----------
do $$
declare r jsonb;
begin
  perform public.empresa('Neto', 'mainland');
  perform public.venta('2026-05-10', '2026-05-10', jsonb_build_array(public.linea('70500001', 2000, null, 'VAT21')));
  perform public.compra('N1', '2026-05-10', jsonb_build_array(public.linea('60000001', 1000, null, 'VAT21')));
  perform public.a_mano('2026-06-01', '47200021', '47700021', 10);
  perform public.rechaza($q$select public.liquida('VAT', 2026, 2)$q$, 'differ on each side, output 10.00 and input 10.00');
  assert public.liquida('VAT', 2026, 2, false, true) = 'payable 210.00', 'aceptada';
  assert exists (select 1 from erp.v_tax_settlements where company_id = public.v('e') and register_difference = 0 and difference_output = 10 and difference_input = 10), 'cada lado, guardado';
  raise notice 'OK  · +10 y +10 dan neto cero: se pide aceptarlo y el historial lo conserva';
end $$;

-- ---------- 4. Rectificativa recibida: causa y recepción ----------
do $$
declare f uuid; r jsonb; d jsonb := jsonb_build_array(public.linea('60800001', 100, null, 'VAT21'));
begin
  perform public.empresa('Abono', 'mainland');
  f := public.compra('C1', '2026-05-10', jsonb_build_array(public.linea('60000001', 1000, null, 'VAT21')));
  -- devolución comercial: manda el día en que llega
  r := erp.credit_memo_period(public.v('e'), 'return_discount', '2026-09-30', '2026-10-03', f);
  assert r->>'rule' = 'reception' and (r->>'due_quarter')::int = 3 and (r->>'posting_quarter')::int = 4 and not (r->>'ok')::boolean, 'recibida el 30/09 y registrada el 03/10: ' || r::text;
  r := erp.credit_memo_period(public.v('e'), 'return_discount', '2026-10-03', '2026-10-03', f);
  assert (r->>'ok')::boolean and (r->>'due_quarter')::int = 4, 'expedida el 30/09 y recibida el 03/10: ' || r::text;
  -- concurso y otros errores: el trimestre en que se dedujo
  assert erp.credit_memo_period(public.v('e'), 'insolvency', '2026-10-03', '2026-10-03', f) @> '{"rule": "origin", "due_quarter": 2, "ok": false}', 'concurso';
  assert erp.credit_memo_period(public.v('e'), 'other', '2026-10-03', '2026-10-03', f) @> '{"rule": "amend", "due_quarter": 2, "ok": false}', 'otro error';
  assert erp.credit_memo_period(public.v('e'), 'other', '2026-10-03', '2026-10-03', null)->>'ok' is null, 'sin la factura original no se sabe';

  perform erp.post_invoice(jsonb_build_object('company_id', public.v('e'), 'invoice_type', 'purchase', 'partner_id', public.v('p'), 'document_kind', 'credit_memo', 'corrected_invoice_id', f,
    'external_document_no', 'R1', 'invoice_date', '2026-09-28', 'posting_date', '2026-09-30', 'received_on', '2026-09-30', 'correction_cause', 'return_discount', 'lines', d));
  assert public.soportado(3, 'VAT') = -21 and public.soportado(4, 'VAT') = 0, 'baja 21 en el 3T';
  assert exists (select 1 from erp.v_invoices where company_id = public.v('e') and correction_cause = 'return_discount' and received_on = '2026-09-30'), 'queda guardado';
  perform public.rechaza(format($q$select erp.post_invoice(%L::jsonb)$q$, jsonb_build_object('company_id', public.v('e'), 'invoice_type', 'purchase', 'partner_id', public.v('p'), 'document_kind', 'credit_memo',
    'corrected_invoice_id', f, 'external_document_no', 'R2', 'invoice_date', '2026-09-28', 'received_on', '2026-09-27', 'lines', d)), 'before its own date');
  perform public.rechaza(format($q$select erp.post_invoice(%L::jsonb)$q$, jsonb_build_object('company_id', public.v('e'), 'invoice_type', 'purchase', 'partner_id', public.v('p'),
    'external_document_no', 'C2', 'invoice_date', '2026-09-28', 'correction_cause', 'other', 'lines', jsonb_build_array(public.linea('60000001', 100, null, 'VAT21')))), 'Only a received credit memo');
  raise notice 'OK  · rectificativa recibida: el trimestre según la causa, avisado y sin mover nada';
end $$;

-- ---------- 5. Otro usuario no ve nada ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ begin
  assert not exists (select 1 from erp.tax_carry_items(public.v('e'), 'VAT', 2027, 1)) and erp.credit_memo_period(public.v('e'), 'other', '2026-10-03', '2026-10-03', null) is null, 'sin permiso, nada';
end $$;
\echo 'OK fase 143 · cierre de IVA e IGIC'
