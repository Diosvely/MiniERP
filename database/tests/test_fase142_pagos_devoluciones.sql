-- =====================================================================
-- PRUEBAS FASE 142 · Anticipos gastados, pagos a la vez y dinero devuelto (migración 0160 · v1.21.5 · ADR 0136)
-- ---------------------------------------------------------------------
-- Lo esperado sale de la norma (RD 1619/2012, art. 15; Ley 20/1991, art. 44) y de la auditoría externa 03B, no del código:
--   1. una rectificativa de un anticipo no toca lo ya descontado, en compras ni en ventas; 2. la de la factura final puede devolverlo;
--   3. lo aplicado a una factura no pasa de lo que se debe, tampoco por otro camino; 4. el dinero devuelto cierra el saldo;
--   5. el ciclo completo de una compra con anticipo, con IGIC y con IVA; 6. los avisos de la 4009 y de la rectificativa mayor.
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
-- Lo que la previsión de tesorería espera aún cobrar o pagar (función interna: por eso es definer)
create or replace function public.previsto() returns numeric language sql security definer as $$
  select coalesce(sum(amount), 0) from erp.cash_forecast_rows(public.v('e'), '2026-07-31', 'due') where line <> 'opening' $$;
-- Un asiento a mano de dos líneas
create or replace function public.a_mano(p_fecha date, p_debe text, p_haber text, p_importe numeric) returns uuid language plpgsql as $$ declare x uuid; begin
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description) select public.v('e'), id, p_fecha, 'A mano' from erp.fiscal_years where company_id = public.v('e') returning id into x;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select x, public.v('e'), n, g.id, case n when 1 then p_importe else 0 end, case n when 2 then p_importe else 0 end
  from (values (1, p_debe), (2, p_haber)) s(n, c) join erp.gl_accounts g on g.company_id = public.v('e') and g.account_no like s.c || '%' and g.account_type = 'posting';
  perform erp.post_entry(x); return x; end $$;
-- Rechazado con ese texto, y sin dejar factura, líneas ni asiento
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
grant all on public.ctx to authenticated;
grant execute on all functions in schema public to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

\echo '1. Rectificar un anticipo: solo lo que queda sin descontar'
do $$ begin
  perform public.empresa('Anticipo a medias');
  perform public.pon('a', public.compra('ANT', '2026-05-15', jsonb_build_array(public.linea('40700001', 200)), '{"is_advance":true}'));
  perform public.pon('f', public.compra('FIN', '2026-07-20', jsonb_build_array(public.linea('60000001', 1000), public.linea('40700001', 120, public.v('a')))));
  perform public.rechaza($q$select public.rect(public.v('a'), '2026-07-22', jsonb_build_array(public.linea('40700001', 81)))$q$, 'Only 80.00 of advance ANT is left to correct');
  perform public.rechaza($q$select public.rect(public.v('a'), '2026-07-22', jsonb_build_array(public.linea('40700001', 41), public.linea('40700001', 40)))$q$, 'is left to correct');
  perform public.rect(public.v('a'), '2026-07-22', jsonb_build_array(public.linea('40700001', 80)));
  assert erp.advance_pending(public.v('a')) = 0 and public.saldo('407') = 0, 'los 80 cierran el anticipo';
  assert public.saldo('472') = 70, 'quedan 1.000 al 7 %';
  perform public.rechaza($q$select public.rect(public.v('a'), '2026-07-23', jsonb_build_array(public.linea('40700001', 1)), 'R2')$q$, 'Only 0.00 of advance');
  -- y el camino que queda: bajar el precio en la factura final
  perform public.rect(public.v('f'), '2026-07-24', jsonb_build_array(public.linea('60000001', 50)), 'R3');
  assert public.saldo('600') = 950 and public.saldo('472') = 66.5 and public.saldo('407') = 0, 'la bajada va a la compra';

  perform public.empresa('Anticipo de cliente gastado');
  perform public.pon('a', public.venta('2026-05-15', null, jsonb_build_array(public.linea('43800001', 200)), '{"is_advance":true}'));
  perform public.pon('f', public.venta('2026-07-20', null, jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 200, public.v('a')))));
  perform public.rechaza($q$select public.rect(public.v('a'), '2026-07-22', jsonb_build_array(public.linea('43800001', 50)))$q$, 'is left to correct');
  assert public.saldo('438') = 0 and public.saldo('477') = -70, 'la venta tampoco cambia';
end $$;

\echo '2. La rectificativa de la factura final devuelve su anticipo'
do $$ declare t text; begin
  foreach t in array array['compra', 'venta'] loop
    perform public.empresa('Deshacer la ' || t);
    if t = 'compra' then
      perform public.pon('a', public.compra('ANT', '2026-05-15', jsonb_build_array(public.linea('40700001', 200)), '{"is_advance":true}'));
      perform public.pon('f', public.compra('FIN', '2026-07-20', jsonb_build_array(public.linea('60000001', 1000), public.linea('40700001', 200, public.v('a')))));
    else
      perform public.pon('a', public.venta('2026-05-15', null, jsonb_build_array(public.linea('43800001', 200)), '{"is_advance":true}'));
      perform public.pon('f', public.venta('2026-07-20', null, jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 200, public.v('a')))));
    end if;
    assert (erp.invoice_credit_state(public.v('f'))->>'left')::numeric = 800 and erp.invoice_credit_state(public.v('f'))->'advances'->0->>'pending' = '200.00', 'lo que puede devolver';
    perform public.rechaza(format($q$select public.rect(public.v('f'), '2026-07-22', jsonb_build_array(public.linea('%s', 1000), public.linea('%s', 201, public.v('a'))))$q$,
      case t when 'compra' then '60000001' else '70500001' end, case t when 'compra' then '40700001' else '43800001' end), 'only deducted 200.00 of the advance');
    perform public.rect(public.v('f'), '2026-07-22', jsonb_build_array(public.linea(case t when 'compra' then '60000001' else '70500001' end, 1000),
      public.linea(case t when 'compra' then '40700001' else '43800001' end, 200, public.v('a'))));
    assert erp.advance_pending(public.v('a')) = 200, 'el anticipo vuelve a estar entero';
    assert abs(public.saldo(case t when 'compra' then '407' else '438' end)) = 200, 'y su cuenta también';
    assert abs(public.saldo(case t when 'compra' then '472' else '477' end)) = 14, 'queda solo la cuota del anticipo';
    assert public.saldo(case t when 'compra' then '600' else '705' end) = 0, 'sin compra ni venta';
    assert public.abierta(public.v('f')) = 'paid 0.00', 'la factura final queda a cero';
    perform public.rechaza(format($q$select public.rect(public.v('f'), '2026-07-23', jsonb_build_array(public.linea('%s', 10), public.linea('%s', 1, public.v('a'))), 'R9')$q$,
      case t when 'compra' then '60000001' else '70500001' end, case t when 'compra' then '40700001' else '43800001' end), 'only deducted 0.00 of the advance');
    -- y ya se puede corregir el anticipo
    perform public.rect(public.v('a'), '2026-07-23', jsonb_build_array(public.linea(case t when 'compra' then '40700001' else '43800001' end, 200)), 'R4');
    assert public.saldo('4') = 0, 'todo deshecho';
  end loop;
end $$;

\echo '3. Lo aplicado a una factura no pasa de lo que se debe'
do $$ begin
  perform public.empresa('Pagos');
  perform public.pon('f', public.compra('N1', '2026-07-01', jsonb_build_array(public.linea('60000001', 1000))));
  perform public.pago(public.v('f'), '2026-07-23', 700);
  perform public.rechaza($q$select public.pago(public.v('f'), '2026-07-23', 700)$q$, 'only has 370.00 pending');
  perform public.pago(public.v('f'), '2026-07-23', 370);
  assert public.abierta(public.v('f')) = 'paid 0.00' and public.saldo('400') = 0, '700 y 370 agotan la deuda';
  assert exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and objid = (hashtext('open/' || public.v('f'))::bigint & 4294967295)::oid),
    'la factura queda reservada hasta acabar';
  perform public.pon('pago', (select id from erp.payments where company_id = public.v('e') and amount = 370));
end $$;
-- La segunda sesión ya pasó su primera comprobación: aquí se escribe directamente, y la tabla lo para
reset role;
do $$ begin
  begin
    insert into erp.payments (id, company_id, payment_type, partner_id, payment_date, amount, entry_id)
    select '00000000-0000-0000-0000-0000000000c3', company_id, payment_type, partner_id, payment_date, 700, entry_id from erp.payments where id = public.v('pago');
    insert into erp.payment_applications (payment_id, invoice_id, company_id, amount) values ('00000000-0000-0000-0000-0000000000c3', public.v('f'), public.v('e'), 700);
  exception when others then
    assert sqlerrm like 'Invoice % only has 0.00 pending (you applied 700.00)', sqlerrm;
    return;
  end;
  raise exception 'la tabla debía rechazar 700 de más';
end $$;
set role authenticated;

\echo '4. El dinero que se devuelve'
do $$ declare r uuid; x uuid; begin
  perform public.empresa('Devoluciones');
  perform public.pon('f', public.compra('N1', '2026-07-01', jsonb_build_array(public.linea('60000001', 1000))));
  perform public.pago(public.v('f'), '2026-07-05', 1070);
  perform public.rechaza($q$select public.devuelve(public.v('f'), '2026-07-06', 1)$q$, 'only has 0.00 to return');
  perform public.rect(public.v('f'), '2026-07-10', jsonb_build_array(public.linea('60800001', 100)), 'D1');
  assert public.saldo('400') = 107 and public.saldo('608') = -100 and public.saldo('472') = 63, 'Debe 400 por 107, Haber 608 por 100 y 472 por 7';
  assert public.abierta(public.v('f')) = 'credit -107.00', 'no está pagada: falta que devuelvan 107';
  assert public.previsto() = 107, 'se espera cobrar 107';
  perform public.rechaza($q$select public.devuelve(public.v('f'), '2026-07-20', 108)$q$, 'only has 107.00 to return');
  r := public.devuelve(public.v('f'), '2026-07-20', 107);
  assert public.saldo('400') = 0 and public.saldo('572') = -963, 'Debe 572 y Haber 400 por 107';
  assert public.abierta(public.v('f')) = 'paid 0.00' and public.previsto() = 0, 'cerrada, y la previsión no lo cuenta otra vez';
  assert (select status from erp.run_audit_checks(public.v('e'), 2026, '2026-07-31') where code = 'partners') = 'ok', 'el auxiliar cuadra con el mayor';
  assert (erp.partner_statement(public.v('e'), public.v('p'), '2026-07-31')->>'balance')::numeric = 0, 'el extracto acaba en cero';
  assert erp.partner_payment_delay(public.v('p')) = 4, 'devolver dinero no cambia los días de pago (del 1 al 5)';
  assert (select refund and amount = -107 from erp.v_payments where id = r), 'la lista lo distingue';
  perform erp.cancel_payment(r, '2026-07-21', 'Prueba');
  assert public.abierta(public.v('f')) = 'credit -107.00' and public.saldo('400') = 107, 'anulada, vuelve a faltar';
  -- ya contabilizado a mano: se une a la factura sin otro asiento
  x := public.a_mano('2026-07-25', '57200001', '40000001', 107);
  perform public.rechaza(format($q$select public.devuelve(public.v('f'), null, 107, '%s')$q$, (select entry_id from erp.payments where company_id = public.v('e') and amount = 1070)), 'was generated by a document');
  r := public.devuelve(public.v('f'), null, 107, x);
  assert public.abierta(public.v('f')) = 'paid 0.00' and public.saldo('400') = 0 and public.previsto() = 0, 'vinculado';
  perform public.rechaza(format($q$select public.devuelve(public.v('f'), null, 1, '%s')$q$, x), 'to return');
  perform erp.cancel_payment(r);
  assert public.abierta(public.v('f')) = 'credit -107.00' and public.saldo('400') = 0, 'desvinculado: el asiento se queda';
  -- rectificar antes de pagar no devuelve nada: se debe menos
  perform public.pon('g', public.compra('N2', '2026-07-01', jsonb_build_array(public.linea('60000001', 1000))));
  perform public.rect(public.v('g'), '2026-07-04', jsonb_build_array(public.linea('60800001', 100)), 'D2');
  assert public.abierta(public.v('g')) = 'partial 963.00', 'quedan 963';

  perform public.empresa('Devolver a un cliente');
  perform public.pon('f', public.venta('2026-07-01', null, jsonb_build_array(public.linea('70500001', 1000))));
  perform public.cobro(public.v('f'), '2026-07-05', 1070);
  perform public.rect(public.v('f'), '2026-07-10', jsonb_build_array(public.linea('70500001', 100)));
  perform public.devuelve(public.v('f'), '2026-07-20', 50);
  assert public.abierta(public.v('f')) = 'credit -57.00', 'en parte';
  perform public.devuelve(public.v('f'), '2026-07-21', 57);
  assert public.abierta(public.v('f')) = 'paid 0.00' and public.saldo('430') = 0 and public.saldo('572') = 963, 'Debe 430 y Haber 572 por 107';
  perform public.pon('ajena', public.v('f'));
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false);
  perform public.rechaza($q$select * from erp.post_refund(jsonb_build_object('company_id', public.v('e'), 'partner_id', public.v('c'), 'payment_date', '2026-07-22'))$q$, 'No permission');
  assert erp.invoice_credit_state(public.v('ajena')) is null and erp.unreceived_purchases(public.v('e'), '2026-12-31') is null, 'sin permiso no se ve nada';
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
end $$;

\echo '5. El ciclo completo de una compra con anticipo'
do $$ declare r record; begin
  for r in select * from (values ('canary_islands', 'IGIC7', 'IGIC', 14, 56, 214, 856), ('mainland', 'VAT21', 'VAT', 42, 168, 242, 968)) x(terr, tipo, imp, t2, t3, p1, p2) loop
    perform public.empresa('Ciclo ' || r.imp, r.terr);
    perform public.pon('a', public.compra('ANT', '2026-05-15', jsonb_build_array(public.linea('40700001', 200, null, r.tipo)), '{"is_advance":true}'));
    perform public.pago(public.v('a'), '2026-05-15', r.p1);
    perform public.pon('f', public.compra('FIN', '2026-07-20', jsonb_build_array(public.linea('60000001', 1000, null, r.tipo), public.linea('40700001', 200, public.v('a'), r.tipo))));
    perform public.pago(public.v('f'), '2026-07-25', r.p2);
    assert public.soportado(2, r.imp) = r.t2 and public.soportado(3, r.imp) = r.t3, 'cada cuota en su trimestre';
    assert public.saldo('400') = 0 and public.saldo('407') = 0 and public.saldo('600') = 1000 and public.saldo('572') = -(r.p1 + r.p2), 'todo cerrado';
  end loop;
end $$;

\echo '6. Los avisos'
do $$ declare x uuid; u jsonb; begin
  perform public.empresa('Corte');
  select accrual_id into x from erp.create_accrual(jsonb_build_object('company_id', public.v('e'), 'kind', 'accrued_expense', 'cutoff_date', '2026-06-30', 'description', 'Mercancía recibida',
    'pl_account_no', '60000001', 'amount', 1000));
  assert erp.unreceived_purchases(public.v('e'), '2026-06-29') is null, 'antes del corte no hay nada';
  u := erp.unreceived_purchases(public.v('e'), '2026-07-03');
  assert (u->0->>'balance')::numeric = 1000 and u->0->'accruals'->0->>'description' = 'Mercancía recibida' and (u->0->>'other')::numeric = 0, 'la 4009 con su periodificación';
  perform public.pon('f', public.compra('K', '2026-07-03', jsonb_build_array(public.linea('60000001', 1000))));
  perform erp.reverse_accrual(x, '2026-07-03');
  assert erp.unreceived_purchases(public.v('e'), '2026-07-03') is null, 'revertida, ya no avisa';
  assert public.saldo('600', '2026-01-01', '2026-06-30') = 1000 and public.saldo('600', '2026-07-01') = 0 and public.soportado(2) = 0 and public.soportado(3) = 70, 'una compra en junio y su cuota en julio';
  -- rectificativa de más: se admite, pero se ve
  assert (erp.invoice_credit_state(public.v('f'))->>'left')::numeric = 1000;
  perform public.rect(public.v('f'), '2026-07-05', jsonb_build_array(public.linea('60000001', 1150)));
  assert (erp.invoice_credit_state(public.v('f'))->>'left')::numeric = -150, 'rectificado 150 de más';
end $$;

\echo 'FASE 142 OK'
