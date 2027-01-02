-- =====================================================================
-- FASE 149 · v1.21.12 · ANTICIPOS Y ABONOS EN DIVISA, Y PRÉSTAMOS A LA FECHA DEL CIERRE (auditoría 09, ADR 0143)
-- ---------------------------------------------------------------------
-- Las cifras salen de la norma, no del código:
--   1. ICAC, consulta 2 del BOICAC 108: lo anticipado queda a su tipo (2.000 USD a 1,07 = 1.869,16) y el resto, al de la factura.
--   2. Lo entregado a cuenta vale lo que salió del banco; un anticipo sin entregar no es una deuda por cambio (PGC, NRV 11.ª).
--   3. Un abono devuelve los euros de su factura, y en libros no quedan euros con cero divisa.
--   4. Devengo (PGC, primera parte, 3.º): 10.000 al 12 % anual del 1-7 al 31-12: 10.000 × (1,12^½ − 1) = 583,01; el resto, 616,99.
--   5. Tipo de interés efectivo (PGC, primera parte, 6.º, 7): el que iguala cobros y pagos, también si pasa del 100 %.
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
    'corrected_invoice_id', i.id, 'external_document_no', case i.invoice_type when 'purchase' then p_doc end, 'invoice_date', p_fecha, 'currency_code', i.currency_code, 'lines', p_lineas)) q where i.id = p_de $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
create or replace function public.falla(p_sql text, p_msg text) returns boolean language plpgsql as $$
begin execute p_sql; return false; exception when others then
  if position(p_msg in sqlerrm) = 0 then raise notice 'otro error: %', sqlerrm; end if; return position(p_msg in sqlerrm) > 0; end $$;

create or replace function public.nueva(p_nombre text, p_fuera boolean default true) returns void language plpgsql as $$
begin
  perform public.empresa(p_nombre); perform erp.create_fiscal_year(public.v('e'), 2027);
  if p_fuera then   -- cliente y proveedor de fuera de la Unión
    perform public.pon('c', (select partner_id from erp.create_partner(public.v('e'), 'customer', 'Cliente USD (ficticio)', null, 'non_eu')));
    perform public.pon('p', (select partner_id from erp.create_partner(public.v('e'), 'vendor', 'Proveedor USD (ficticio)', null, 'non_eu')));
  end if;
end $$;
create or replace function public.usd(p_cambio numeric) returns jsonb language sql as $$ select jsonb_build_object('currency_code', 'USD', 'fx_rate', p_cambio) $$;
create or replace function public.ant(p_tipo text, p_doc text, p_f date, p_usd numeric, p_cambio numeric) returns uuid language sql as $$
  select case p_tipo when 'purchase' then public.compra(p_doc, p_f, jsonb_build_array(public.linea('40700001', p_usd, null, 'IGIC_NS')), public.usd(p_cambio) || '{"is_advance": true}')
    else public.venta(p_f, null, jsonb_build_array(public.linea('43800001', p_usd, null, 'IGIC_NS')), public.usd(p_cambio) || '{"is_advance": true}') end $$;
-- paga o cobra: lo que toca por el tipo de la factura
create or replace function public.pago(p_inv uuid, p_f date, p_usd numeric, p_cambio numeric) returns uuid language sql as $$
  select r.payment_id from erp.invoices i cross join lateral erp.post_payment(jsonb_build_object('company_id', i.company_id, 'payment_type', case i.invoice_type when 'sale' then 'collection' else 'payment' end,
    'partner_id', i.partner_id, 'payment_date', p_f, 'cash_account_no', '57200001', 'applications', jsonb_build_array(jsonb_build_object('invoice_id', i.id, 'amount_fc', p_usd))) || public.usd(p_cambio)) r where i.id = p_inv $$;
create or replace function public.devolver(p_inv uuid, p_f date, p_usd numeric, p_cambio numeric) returns uuid language sql as $$
  select r.payment_id from erp.invoices i cross join lateral erp.post_refund(jsonb_build_object('company_id', i.company_id, 'partner_id', i.partner_id, 'payment_date', p_f, 'cash_account_no', '57200001',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', i.id, 'amount_fc', p_usd))) || public.usd(p_cambio)) r where i.id = p_inv $$;
-- el saldo de una cuenta a una fecha, desde el principio
create or replace function public.s(p_cuenta text, p_hasta date default '2027-12-31') returns numeric language sql as $$ select public.saldo(p_cuenta, '2026-01-01', p_hasta) $$;
create or replace function public.abierta(p_inv uuid, p_f date default '2027-12-31') returns text language sql as $$
  select pending_fc || ' USD ' || pending_eur || ' EUR' from erp.fx_open_items(public.v('e'), p_f) where invoice_id = p_inv $$;
create or replace function public.cierre(p_cambio numeric) returns jsonb language sql as $$ select erp.fx_year_end(public.v('e'), '2026-12-31', jsonb_build_object('USD', p_cambio)) $$;
create or replace function public.avisos(p_any int default 2027) returns text language sql as $$
  select coalesce(string_agg(code, ' '), '') from erp.run_audit_checks(public.v('e'), p_any) where status in ('warning', 'error') and code in ('partners', 'advances_ledger', 'financing_ledger') $$;

\echo '1. Anticipos por tramos'
do $$
declare r record; a uuid; b uuid; f uuid;
begin
  -- compra: lo anticipado (1.869,16) más el resto al tipo de la factura
  for r in select * from (values (5000, 1.25, 4269.16, 2400.00), (5000, 1.07, 4672.90, 2803.74), (2000, 1.25, 1869.16, 0), (2000, 1.00, 1869.16, 0)) t(usd, cambio, coste, deuda) loop
    perform public.nueva('Compra ' || r.usd || ' a ' || r.cambio);
    a := public.ant('purchase', 'ANT', '2026-12-01', 2000, 1.07); perform public.pago(a, '2026-12-01', 2000, 1.07);
    f := public.compra('FAC', '2027-01-15', jsonb_build_array(public.linea('60000001', r.usd, null, 'IGIC_NS'), public.linea('40700001', 2000, a, 'IGIC_NS')), public.usd(r.cambio));
    assert public.s('600') = r.coste and public.s('407') = 0 and public.s('400') = -r.deuda, format('compra de %s a %s: %s %s %s', r.usd, r.cambio, public.s('600'), public.s('407'), public.s('400'));
    assert public.s('668') = 0 and public.s('768') = 0, 'facturar no da diferencias de cambio';
    if r.deuda > 0 then
      perform public.pago(f, '2027-02-15', 3000, r.cambio);
      assert public.s('668') = 0 and public.s('768') = 0 and public.s('400') = 0, 'pagada al mismo tipo, sin diferencias';
    end if;
    assert public.abierta(f) = '0.00 USD 0.00 EUR', public.abierta(f);
    assert public.avisos() = '', public.avisos();
  end loop;
  -- venta, igual
  for r in select * from (values (1.25, 4269.16, 2400.00), (1.00, 4869.16, 3000.00)) t(cambio, ingreso, cliente) loop
    perform public.nueva('Venta a ' || r.cambio);
    a := public.ant('sale', null, '2026-12-01', 2000, 1.07); perform public.pago(a, '2026-12-01', 2000, 1.07);
    f := public.venta('2027-01-15', null, jsonb_build_array(public.linea('70500001', 5000, null, 'IGIC_NS'), public.linea('43800001', 2000, a, 'IGIC_NS')), public.usd(r.cambio));
    assert public.s('705') = -r.ingreso and public.s('438') = 0 and public.s('430') = r.cliente, format('venta a %s: %s %s %s', r.cambio, public.s('705'), public.s('438'), public.s('430'));
  end loop;
  -- dos anticipos, cada uno a su tipo: 934,58 + 909,09 + 2.400
  perform public.nueva('Dos anticipos');
  a := public.ant('purchase', 'A1', '2026-11-01', 1000, 1.07); b := public.ant('purchase', 'A2', '2026-12-01', 1000, 1.10);
  f := public.compra('FAC', '2027-01-15', jsonb_build_array(public.linea('60000001', 5000, null, 'IGIC_NS'), public.linea('40700001', 1000, a, 'IGIC_NS'), public.linea('40700001', 1000, b, 'IGIC_NS')), public.usd(1.25));
  assert public.s('600') = 4243.67 and public.s('407') = 0, 'dos anticipos: ' || public.s('600');
  -- descuento parcial y luego el resto: entre las dos sale el valor entero, y la pantalla recibe la divisa
  perform public.nueva('Parcial');
  a := public.ant('purchase', 'A1', '2026-11-01', 2000, 1.07);
  f := public.compra('F1', '2027-01-15', jsonb_build_array(public.linea('60000001', 700, null, 'IGIC_NS'), public.linea('40700001', 700, a, 'IGIC_NS')), public.usd(1.25));
  select * into r from erp.pending_advances(public.v('e'));
  assert r.currency_code = 'USD' and r.pending_fc = 1300 and r.pending = 1214.95, format('%s %s', r.pending_fc, r.pending);
  assert public.falla(format($q$select public.compra('F9', '2027-01-16', jsonb_build_array(public.linea('60000001', 3000, null, 'IGIC_NS'), public.linea('40700001', 1301, %L, 'IGIC_NS')), public.usd(1.25))$q$, a), 'is left to deduct'), 'no más de lo que queda';
  assert public.falla(format($q$select public.compra('F9', '2027-01-16', jsonb_build_array(public.linea('60000001', 3000, null, 'IGIC_NS'), public.linea('40700001', 1000, %L, 'IGIC_NS')), jsonb_build_object('currency_code', 'GBP', 'fx_rate', 0.85))$q$, a), 'in the same currency'), 'otra divisa no';
  perform public.compra('F2', '2027-01-20', jsonb_build_array(public.linea('60000001', 1300, null, 'IGIC_NS'), public.linea('40700001', 1300, a, 'IGIC_NS')), public.usd(1.00));
  assert public.s('600') = 1869.16 and public.s('407') = 0, 'el resto del anticipo';
  -- con varias líneas e impuesto: el total es lo anticipado más el resto, y la base del impuesto es la del resto
  perform public.nueva('Varias líneas', false);
  a := public.compra('A1', '2026-11-01', jsonb_build_array(public.linea('40700001', 2000, null, 'IGIC7')), public.usd(1.07) || '{"is_advance": true}');
  f := public.compra('F1', '2027-01-15', jsonb_build_array(public.linea('60000001', 3000), public.linea('60000001', 2000), public.linea('40700001', 2000, a)), public.usd(1.25));
  assert public.s('600') = 4269.16 and public.s('407') = 0, 'varias líneas';
  assert (select tax_base = 2400 and tax_amount = 168 from erp.invoice_tax_lines where invoice_id = f), 'IGIC del resto: 7 % de 2.400';
  assert (select string_agg(amount || '/' || amount_fc, ' ' order by line_no) from erp.invoice_lines where invoice_id = f) = '2561.50/3000.00 1707.66/2000.00 1869.16/2000.00', 'el reparto, en proporción';
end $$;

\echo '2. El banco manda en un anticipo'
do $$
declare a uuid; f uuid; p uuid; r record;
begin
  perform public.nueva('Anticipo pagado a otro tipo');
  a := public.ant('purchase', 'ANT', '2026-12-01', 2000, 1.07);
  select * into r from erp.post_payment_fx(jsonb_build_object('company_id', public.v('e'), 'payment_type', 'payment', 'partner_id', public.v('p'), 'payment_date', '2026-12-15', 'cash_account_no', '57200001',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', a, 'amount_fc', 2000))) || public.usd(1.00));
  p := r.payment_id;
  assert r.warnings @> '[{"code": "advance_at_bank_rate", "adjustment": 130.84}]', r.warnings::text;
  assert public.s('572') = -2000 and public.s('407') = 2000 and public.s('400') = 0 and public.s('668') = 0 and public.s('768') = 0, 'del banco salen 2.000 y eso vale el anticipo';
  assert (select fx_rate = 1 and amount = 2000 from erp.payments where id = p), 'el pago guarda el tipo del banco';
  assert erp.advance_pending(a) = 2000 and public.avisos(2026) = '', public.avisos(2026);
  f := public.compra('FAC', '2027-01-15', jsonb_build_array(public.linea('60000001', 5000, null, 'IGIC_NS'), public.linea('40700001', 2000, a, 'IGIC_NS')), public.usd(1.25));
  assert public.s('600') = 4400 and public.s('407') = 0 and public.s('400') = -2400, 'coste: 2.000 + 2.400';
  assert public.falla(format('select erp.cancel_payment(%L)', p), 'already deducted'), 'descontado, ese pago no se anula';
  perform public.rect(f, '2027-01-20', jsonb_build_array(public.linea('60000001', 5000, null, 'IGIC_NS'), public.linea('40700001', 2000, a, 'IGIC_NS')));
  assert public.s('600') = 0 and public.s('407') = 2000 and public.s('400') = 0 and public.abierta(f) = '0.00 USD 0.00 EUR', 'abonada entera: vuelve el anticipo a su valor';
  perform erp.cancel_payment(p, '2027-01-25');
  assert public.s('407') = 1869.16 and public.s('572') = 0 and erp.advance_pending(a) = 1869.16, 'anulado, como antes';
  -- cobrar un anticipo a mejor tipo: más ingreso futuro, no una ganancia
  perform public.nueva('Anticipo cobrado a otro tipo');
  a := public.ant('sale', null, '2026-12-01', 2000, 1.07); perform public.pago(a, '2026-12-15', 2000, 1.00);
  assert public.s('572') = 2000 and public.s('438') = -2000 and public.s('430') = 0 and public.s('768') = 0, 'cobro';
  -- con impuesto: la parte del impuesto sí es una deuda normal (140 USD a 1,07 = 130,84; a 1,00, 140)
  perform public.nueva('Anticipo con IGIC', false);
  a := public.compra('A1', '2026-12-01', jsonb_build_array(public.linea('40700001', 2000, null, 'IGIC7')), public.usd(1.07) || '{"is_advance": true}');
  perform public.pago(a, '2026-12-15', (select total_amount_fc from erp.invoices where id = a), 1.00);
  assert public.s('407') = 2000 and public.s('668') = 9.16 and public.s('400') = 0 and public.s('572') = -2140, format('407 %s 668 %s', public.s('407'), public.s('668'));
  -- sin pagar al cierre: no hay nada que poner al día
  perform public.nueva('Anticipo sin pagar');
  a := public.ant('purchase', 'ANT', '2026-12-01', 2000, 1.07);
  assert public.falla('select public.cierre(1.20)', 'There are no receivables or payables'), 'un anticipo sin entregar no da 202,49 de ganancia';
  assert (select status from erp.closing_checklist(public.v('e'), 2026) where code = 'fx_differences') = 'na', 'y el asistente no lo pide';
  perform public.pago(a, '2027-01-10', 2000, 1.20);
  assert public.s('407') = 1666.67 and public.s('572') = -1666.67 and public.s('668') = 0 and public.s('768') = 0, 'pagado a 1,20';
  -- ya descontado y sin pagar: es una deuda en divisa, y su diferencia va a resultados
  perform public.nueva('Descontado sin pagar');
  a := public.ant('purchase', 'ANT', '2026-11-01', 2000, 1.07);
  perform public.compra('FAC', '2026-12-01', jsonb_build_array(public.linea('60000001', 2000, null, 'IGIC_NS'), public.linea('40700001', 2000, a, 'IGIC_NS')), public.usd(1.25));
  perform public.cierre(1.20);
  assert public.s('768') = -202.49 and public.s('407') = 0, 'deuda de 2.000 USD: de 1.869,16 a 1.666,67';
  perform public.pago(a, '2027-01-10', 2000, 1.00);
  assert public.s('668') = 333.33 and public.s('407') = 0 and public.s('400') = 0, 'al pagar, a la 668';
end $$;

\echo '3. Abonos y devoluciones'
do $$
declare f uuid; c uuid; p uuid; a uuid;
begin
  -- otro tipo escrito en el abono: vale el de la factura
  perform public.nueva('Abono total');
  f := public.venta('2026-09-15', null, jsonb_build_array(public.linea('70500001', 10000, null, 'IGIC_NS')), public.usd(1.10));
  c := (select invoice_id from erp.post_invoice(jsonb_build_object('company_id', public.v('e'), 'invoice_type', 'sale', 'document_kind', 'credit_memo', 'partner_id', public.v('c'), 'corrected_invoice_id', f,
    'invoice_date', '2026-10-01', 'lines', jsonb_build_array(public.linea('70500001', 10000, null, 'IGIC_NS'))) || public.usd(1.20)));
  assert (select fx_rate = 1.10 and total_amount = -9090.91 from erp.invoices where id = c), 'al tipo de su factura';
  assert public.s('430') = 0 and public.s('705') = 0 and public.abierta(f) = '0.00 USD 0.00 EUR', 'no quedan euros con cero dólares';
  -- después del cierre: de libros sale lo que había (8.333,33) y la diferencia devuelve la del cierre
  perform public.nueva('Abono tras el cierre');
  f := public.venta('2026-09-15', null, jsonb_build_array(public.linea('70500001', 10000, null, 'IGIC_NS')), public.usd(1.10));
  perform public.cierre(1.20);
  assert public.s('668') = 757.58, 'el cierre baja el cliente 757,58';
  c := public.rect(f, '2027-02-01', jsonb_build_array(public.linea('70500001', 4000, null, 'IGIC_NS')));
  assert public.abierta(f) = '6000.00 USD 5000.00 EUR' and public.s('430') = 5000, 'queda 6.000 a 1,20: ' || public.abierta(f);
  perform public.rect(f, '2027-03-01', jsonb_build_array(public.linea('70500001', 6000, null, 'IGIC_NS')));
  assert public.abierta(f) = '0.00 USD 0.00 EUR' and public.s('430') = 0 and public.s('768') = -757.58, 'entre los dos abonos, 757,58: ' || public.s('768');
  assert public.avisos() = '', public.avisos();
  assert (select count(*) from erp.invoice_fx_history(f) where kind = 'credit_memo') = 2, 'el historial los enseña';
  assert public.falla(format('select erp.reverse_entry(%L, %L)', (select entry_id from erp.invoice_fx_revaluations where credit_memo_id = c), '2027-02-01'), 'exchange difference'), 'su asiento no se revierte suelto';
  -- el cierre se deshace y se repite con el abono ya apuntado: el resultado es el mismo
  perform erp.fx_year_end_undo(public.v('e'), '2026-12-31');
  assert public.s('430') = 0 and public.s('768') = 0 and public.s('668') = 0, 'sin cierre no hay diferencia';
  perform public.cierre(1.20);
  assert public.s('430') = 0 and public.s('430', '2026-12-31') = 8333.33 and public.s('668') = 757.58 and public.s('768') = -757.58, 'repetido, igual';
  assert public.falla(format($q$select public.rect(%L, '2026-12-20', jsonb_build_array(public.linea('70500001', 1, null, 'IGIC_NS')))$q$, f), 'revalued at year end'), 'un abono anterior al cierre ya hecho no entra';
  -- cobrada y abonada: queda dinero por devolver y se devuelve al tipo del banco
  perform public.nueva('Devolver a un cliente');
  f := public.venta('2026-09-15', null, jsonb_build_array(public.linea('70500001', 10000, null, 'IGIC_NS')), public.usd(1.10)); perform public.pago(f, '2026-09-15', 10000, 1.10);
  perform public.rect(f, '2026-10-01', jsonb_build_array(public.linea('70500001', 1000, null, 'IGIC_NS')));
  assert public.abierta(f) = '-1000.00 USD -909.09 EUR', public.abierta(f);
  perform public.cierre(1.20);
  assert public.abierta(f) = '-1000.00 USD -833.33 EUR' and public.s('768') = -75.76, 'lo que se debe devolver también se pone al día';
  assert public.falla(format('select public.devolver(%L, %L, 1001, 1.25)', f, '2027-01-15'), 'to return'), 'no más de lo que hay';
  p := public.devolver(f, '2027-01-15', 400, 1.25);
  assert public.abierta(f) = '-600.00 USD -500.00 EUR' and public.s('572') = 9090.91 - 320 and public.s('768') = -75.76 - 13.33, 'parte';
  perform public.devolver(f, '2027-01-20', 600, 1.00);
  assert public.s('430') = 0 and public.abierta(f) = '0.00 USD 0.00 EUR' and public.s('668') = 100 and public.s('572') = 9090.91 - 320 - 600, 'el resto a 1,00: cuesta 100 más';
  assert public.avisos() = '', public.avisos();
  perform erp.cancel_payment(p, '2027-01-25');
  assert public.abierta(f) = '-400.00 USD -333.33 EUR', 'una devolución también se anula: ' || public.abierta(f);
  -- un proveedor devuelve: entran 500 USD a 1,25 por 476,19 en libros
  perform public.nueva('Devuelve un proveedor');
  f := public.compra('FAC', '2026-09-15', jsonb_build_array(public.linea('60000001', 5000, null, 'IGIC_NS')), public.usd(1.05)); perform public.pago(f, '2026-09-15', 5000, 1.05);
  perform public.rect(f, '2026-10-01', jsonb_build_array(public.linea('60800001', 500, null, 'IGIC_NS')));
  perform public.devolver(f, '2026-10-10', 500, 1.25);
  assert public.s('400') = 0 and public.s('668') = 76.19 and public.s('572') = -4761.90 + 400, 'proveedor: ' || public.s('668');
  -- rectificar un anticipo pagado a otro tipo: sale a lo que vale
  perform public.nueva('Anticipo devuelto');
  a := public.ant('purchase', 'ANT', '2026-12-01', 2000, 1.07); perform public.pago(a, '2026-12-15', 2000, 1.00);
  perform public.rect(a, '2026-12-20', jsonb_build_array(public.linea('40700001', 2000, null, 'IGIC_NS')));
  assert public.s('407') = 0 and erp.advance_pending(a) = 0 and erp.advance_pending_fc(a) = 0 and public.abierta(a) = '-2000.00 USD -2000.00 EUR', public.abierta(a);
  perform public.devolver(a, '2026-12-22', 2000, 1.00);
  assert public.s('400') = 0 and public.s('572') = 0 and public.s('668') = 0 and public.s('768') = 0, 'ida y vuelta al mismo tipo: cero';
end $$;

\echo '4. Préstamos a la fecha del cierre'
create or replace function public.pres(p_mas jsonb default '{}') returns uuid language sql as $$
  select (erp.loan_create(jsonb_build_object('company_id', public.v('e'), 'kind', 'loan', 'description', 'Préstamo', 'start_date', '2026-07-01', 'principal', 10000, 'rate', 12, 'periods', 1, 'frequency', 1,
    'bank_account_no', '57200001') || p_mas)->>'loan_id')::uuid $$;
create or replace function public.cuota(p_l uuid, p_f date) returns jsonb language sql as $$ select erp.loan_payment(jsonb_build_object('loan_id', p_l, 'date', p_f)) $$;
create or replace function public.paso() returns text language sql as $$ select status from erp.closing_checklist(public.v('e'), 2026) where code = 'financing' $$;
create or replace function public.cierra(p_c text) returns boolean language sql as $$ select erp.year_closing_preview(public.v('e'), 2026)->'checks' @> jsonb_build_array(jsonb_build_object('code', p_c)) $$;
do $$
declare l uuid; x jsonb;
begin
  perform public.nueva('Préstamo a un año'); l := public.pres();
  assert public.falla(format('select public.cuota(%L, %L)', l, '2027-06-30'), 'Post the year end of FIN-0001 at 2026-12-31'), 'sin el ajuste de 2026 no se paga en 2027';
  assert public.paso() = 'pending' and public.cierra('financing_pending'), 'y el asistente lo pide';
  perform erp.loan_year_end(public.v('e'), '2026-12-31');
  assert public.s('662', '2026-12-31') = 583.01 and public.s('527', '2026-12-31') = -583.01, 'devengo de 2026';
  perform public.cuota(l, '2027-06-30');
  assert public.s('662') = 1200 and public.s('662', '2026-12-31') = 583.01 and public.s('520') = 0 and public.s('527') = 0 and public.s('572') = -1200, '616,99 + 583,01 + 10.000 = 11.200';
  -- ya está pagado, pero a 31-12-2026 se debía: la foto de esa fecha no cambia
  x := erp.loan_year_end_preview(public.v('e'), '2026-12-31')->'loans'->0;
  assert (x->>'outstanding')::numeric = 10000 and (x->>'accrued')::numeric = 583.01 and (x->>'accrual')::numeric = 0 and x->>'later' = '2027-06-30', x::text;
  assert public.paso() = 'done' and not public.cierra('financing_pending'), 'hecho, no «no aplica»';
  -- una cuota vencida sin pagar: sus intereses son gasto, sin inventar un pago
  perform public.nueva('Cuota vencida'); l := public.pres('{"start_date": "2026-01-01", "periods": 4, "frequency": 4}');
  perform public.cuota(l, '2026-03-31'); perform public.cuota(l, '2026-06-30');
  x := erp.loan_year_end(public.v('e'), '2026-12-31');
  assert (x->'loans'->0->>'overdue_count')::int = 2 and (x->>'entries')::int = 2, 'dos cuotas, dos devengos';
  assert public.s('662') = (select sum(interest) from erp.loan_schedule where loan_id = l), 'el gasto del año, entero';
  assert -public.s('527') = (select sum(interest) from erp.loan_schedule where loan_id = l and n > 2) and -public.s('520') = (select sum(reduction) from erp.loan_schedule where loan_id = l and n > 2), 'y se siguen debiendo las dos cuotas';
  assert public.paso() = 'done' and public.cierra('loan_overdue') and not public.cierra('financing_pending'), 'se avisa, sin bloquear';
  assert public.avisos(2026) = '', public.avisos(2026);
  perform public.cuota(l, '2027-01-10'); perform public.cuota(l, '2027-01-10');
  assert public.s('520') = 0 and public.s('527') = 0 and public.s('662') = (select sum(interest) from erp.loan_schedule where loan_id = l), 'al pagarlas, ni un céntimo más de gasto';
end $$;

\echo '5. Ajustes pequeños'
do $$
declare c jsonb; l uuid;
begin
  c := erp.loan_calc('{"kind": "loan", "principal": 1000, "costs": 600, "rate": 0, "periods": 1, "frequency": 1, "start_date": "2026-01-01"}');
  assert (c->>'effective_rate_year')::numeric = 150, '1.000 por 400 recibidos: 150 %, no 100 %';
  c := erp.loan_calc('{"kind": "loan", "principal": 10000, "rate": 12, "periods": 6, "frequency": 12, "start_date": "2026-02-01"}');
  assert (select string_agg(x->>'due_date', ' ' order by (x->>'n')::int) from jsonb_array_elements(c->'schedule') x) = '2026-02-28 2026-03-31 2026-04-30 2026-05-31 2026-06-30 2026-07-31', 'fin de mes';
  c := erp.loan_calc('{"kind": "loan", "principal": 10000, "rate": 12, "periods": 3, "frequency": 12, "start_date": "2026-01-16", "first_due_date": "2026-01-31"}');
  assert (select string_agg(x->>'due_date', ' ' order by (x->>'n')::int) from jsonb_array_elements(c->'schedule') x) = '2026-01-31 2026-02-28 2026-03-31', 'otro inicio, como antes';
  assert public.falla($q$select erp.loan_calc('{"kind": "leasing", "fair_value": 10000, "instalment": 1000, "periods": 12, "costs": 300, "start_date": "2026-01-01"}')$q$, 'no costs field'), 'los costes del leasing no se ignoran';
  -- firmado el 20-12 con la primera cuota el 5-1: a 31-12 han pasado 11 de 16 días de un interés de 100
  perform public.nueva('Primera cuota corta'); l := public.pres('{"start_date": "2026-12-20", "first_due_date": "2027-01-05", "periods": 12, "frequency": 12}');
  perform erp.loan_year_end(public.v('e'), '2026-12-31');
  assert public.s('662') = round(10000 * (power(1.01, 11 / 16.0) - 1), 2) and public.s('662') between 68 and 69, 'unos 68,6 de 100: ' || public.s('662');
end $$;

\echo '6. Permisos'
do $$ begin
  assert not has_function_privilege('anon', 'erp.advance_pending_fc(uuid, date)', 'execute') and not has_function_privilege('anon', 'erp.pending_advances(uuid, uuid, text)', 'execute'), 'sin cuenta, nada';
  assert not has_function_privilege('authenticated', 'erp.loan_position(uuid, date)', 'execute') and not has_function_privilege('authenticated', 'erp.fx_credit_redo(uuid[], date)', 'execute'), 'las ayudas no son públicas';
  assert public.falla(format('select erp.fx_credit_difference(%L)', gen_random_uuid()), 'Only the invoice engine'), 'solo desde la factura';
end $$;
\echo 'FASE 149 OK'
