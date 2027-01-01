-- =====================================================================
-- PRUEBAS FASE 141 · Anticipos, numeración y ventas sin facturar (migración 0159 · v1.21.4 · ADR 0135)
-- ---------------------------------------------------------------------
-- Lo esperado sale de la norma (Ley 20/1991, art. 18; RD 1619/2012, art. 6) y de la tercera auditoría externa, no del código:
--   1. el ciclo completo de una venta con anticipo, con IGIC y con IVA; 2. un anticipo no se descuenta dos veces, en ventas ni en compras;
--   3. un cobro posterior a la operación no es un anticipo; 4. el anticipo sin cobrar se avisa; 5. la factura 10.000;
--   6. el aviso de la 4309 dice qué apuntes hay y los pasos dejan un solo ingreso.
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
    ('60000001', 'Compras'), ('57200001', 'Banco')) s(a, n);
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

\echo '1. El ciclo completo: servicio A (30/06, factura 03/07) y servicio B con anticipo del 15/05'
do $$ declare r record; a uuid; b uuid; begin
  for r in select * from (values ('canary_islands', 'IGIC7', 'IGIC', 7), ('mainland', 'VAT21', 'VAT', 21)) x(terr, tipo, imp, pct) loop
    perform public.empresa('Ciclo ' || r.imp, r.terr);
    perform public.venta('2026-07-03', '2026-06-30', jsonb_build_array(public.linea('70500001', 1000, null, r.tipo)));
    a := public.venta('2026-05-20', '2026-05-15', jsonb_build_array(public.linea('43800001', 200, null, r.tipo)), '{"is_advance": true}');
    perform public.cobro(a, '2026-05-15', 200 + 2 * r.pct);
    assert public.saldo('438') = -200 and public.saldo('705', '2026-01-01', '2026-05-31') = 0, 'cobrar antes no es ingreso';
    b := public.venta('2026-07-20', '2026-07-20', jsonb_build_array(public.linea('70500001', 1000, null, r.tipo), public.linea('43800001', 200, a, r.tipo)));
    perform public.cobro(b, '2026-07-31', 800 + 8 * r.pct);
    assert public.cuota(2, r.imp) = 12 * r.pct and public.cuota(3, r.imp) = 8 * r.pct, format('%s: 2T %s, 3T %s', r.imp, public.cuota(2, r.imp), public.cuota(3, r.imp));
    assert public.saldo('572') = 1000 + 10 * r.pct and public.saldo('438') = 0 and public.saldo('430') = 1000 + 10 * r.pct and public.saldo('705') = -2000, 'solo queda por cobrar A';
  end loop;
end $$;

\echo '2. El mismo anticipo no se descuenta dos veces'
do $$ declare a uuid; begin
  perform public.empresa('Anticipos');
  a := public.venta('2026-05-15', '2026-05-15', jsonb_build_array(public.linea('43800001', 200)), '{"is_advance": true}'); perform public.pon('a', a);
  perform public.rechaza($q$ select public.venta('2026-07-20', '2026-07-20', jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 240, public.v('a')))) $q$, 'only 200.00 of that advance');
  perform public.rechaza($q$ select public.venta('2026-07-20', '2026-07-20', jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 120, public.v('a')), public.linea('43800001', 120, public.v('a')))) $q$, 'only 200.00 of that advance');
  perform public.rechaza($q$ select erp.preview_invoice(jsonb_build_object('company_id', public.v('e'), 'invoice_type', 'sale', 'partner_id', public.v('c'), 'invoice_date', '2026-07-20',
    'lines', jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 120, public.v('a')), public.linea('43800001', 120, public.v('a'))))) $q$, 'only 200.00 of that advance');
  assert erp.advance_pending(a) = 200, 'sigue entero';
  -- en dos líneas que suman lo justo, y en dos facturas, sí
  perform public.venta('2026-07-20', '2026-07-20', jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 70, a), public.linea('43800001', 50, a)));
  assert erp.advance_pending(a) = 80, 'quedan 80: ' || erp.advance_pending(a);
  -- reservado hasta el final de la operación: otra factura a la vez espera y vuelve a mirar lo que queda
  assert exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and granted and objid = (hashtext('advance/' || a)::bigint & 4294967295)::oid), 'el anticipo queda reservado';
  perform public.rechaza($q$ select public.venta('2026-07-21', '2026-07-21', jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 81, public.v('a')))) $q$, 'only 80.00 of that advance');
  perform public.venta('2026-07-21', '2026-07-21', jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 80, a)));
  assert erp.advance_pending(a) = 0 and public.saldo('438') = 0, 'agotado';
  a := public.compra('A-1', '2026-05-15', jsonb_build_array(public.linea('40700001', 200)), '{"is_advance": true}'); perform public.pon('a', a);
  perform public.rechaza($q$ select public.compra('A-2', '2026-07-15', jsonb_build_array(public.linea('60000001', 1000), public.linea('40700001', 120, public.v('a')), public.linea('40700001', 120, public.v('a')))) $q$, 'only 200.00 of that advance');
  perform public.compra('A-2', '2026-07-15', jsonb_build_array(public.linea('60000001', 1000), public.linea('40700001', 200, a)));
  assert public.saldo('407') = 0, 'la compra, igual';
end $$;

\echo '3. Cobrado el 01/07, después de terminar el 30/06: es un cobro, no un anticipo'
do $$ declare a uuid; i uuid; begin
  perform public.empresa('Cobro posterior');
  a := public.venta('2026-07-01', '2026-07-01', jsonb_build_array(public.linea('43800001', 200)), '{"is_advance": true}'); perform public.pon('a', a);
  perform public.rechaza($q$ select public.venta('2026-07-03', '2026-06-30', jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 200, public.v('a')))) $q$, 'after the operation (30/06/2026)');
  perform public.venta('2026-07-03', '2026-07-01', jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 200, a)));   -- el mismo día, sí
  perform public.empresa('Cobro normal');
  i := public.venta('2026-07-03', '2026-06-30', jsonb_build_array(public.linea('70500001', 1000)));
  perform public.cobro(i, '2026-07-01', 214);   -- antes de la fecha de la factura: vale
  assert public.cuota(2) = 70 and public.cuota(3) = 0 and public.saldo('430') = 856, 'los 70, en junio, y quedan 856';
end $$;

\echo '4. Un anticipo sin cobrar se avisa, no se bloquea'
do $$ declare a uuid; begin
  perform public.empresa('Sin cobrar');
  a := public.venta('2026-05-20', '2026-05-15', jsonb_build_array(public.linea('43800001', 200)), '{"is_advance": true}'); perform public.pon('a', a);
  assert (select pending from erp.uncollected_advances(public.v('e'), array[a])) = 214, 'faltan 214';
  perform public.cobro(a, '2026-05-15', 100);
  assert (select pending from erp.uncollected_advances(public.v('e'), array[a])) = 114, 'faltan 114';
  perform public.cobro(a, '2026-05-16', 114);
  assert not exists (select 1 from erp.uncollected_advances(public.v('e'), array[a])), 'cobrado';
end $$;

\echo '5. La factura 10.000'
do $$ begin
  perform public.empresa('Serie larga');
  perform public.venta('2026-07-03', '2026-07-03', jsonb_build_array(public.linea('70500001', 1)));
  perform public.venta('2026-07-03', '2026-07-03', jsonb_build_array(public.linea('70500001', 1)));
end $$;
reset role;
alter table erp.invoices disable trigger user;   -- como si ya hubiera 9.998 facturas (y la 1000, que existe en toda serie completa)
update erp.invoices set invoice_no = case invoice_no when 'F-2026-0001' then 'F-2026-1000' else 'F-2026-9998' end where company_id = public.v('e');
alter table erp.invoices enable trigger user;
set role authenticated;
do $$ declare i int; begin
  for i in 1..3 loop perform public.venta('2026-07-04', '2026-07-04', jsonb_build_array(public.linea('70500001', 1))); end loop;
  assert (select string_agg(invoice_no, ' ' order by split_part(invoice_no, '-', 3)::int) from erp.invoices where company_id = public.v('e') and invoice_date = '2026-07-04')
    = 'F-2026-9999 F-2026-10000 F-2026-10001', 'sin recortes ni huecos';
  assert erp.seq_no(1, 4) = '0001' and erp.seq_no(9999, 4) = '9999' and erp.seq_no(10000, 4) = '10000' and erp.seq_no(1000, 3) = '1000', 'al menos esas cifras';
  assert not exists (select 1 from pg_proc where pronamespace = 'erp'::regnamespace and prosrc ~ 'lpad\((v_seq|\(count)'), 'ninguna serie recorta: devoluciones, anulaciones y códigos';
end $$;

\echo '6. Ventas sin facturar: qué apuntes hay, y un solo ingreso al final'
do $$ declare a uuid; b uuid; n jsonb; begin
  perform public.empresa('Sin facturar');
  select accrual_id into a from erp.create_accrual(jsonb_build_object('company_id', public.v('e'), 'kind', 'accrued_income', 'cutoff_date', '2026-06-30', 'description', 'Servicio A', 'pl_account_no', '70500001', 'amount', 1000));
  select accrual_id into b from erp.create_accrual(jsonb_build_object('company_id', public.v('e'), 'kind', 'accrued_income', 'cutoff_date', '2026-06-30', 'description', 'Otro cliente', 'pl_account_no', '70500001', 'amount', 500));
  perform erp.reverse_accrual(a);   -- 01/07
  n := erp.invoice_date_notices(public.v('e'), '2026-07-03', '2026-06-30')->'unbilled'->0;
  assert (n->>'balance')::numeric = 1500 and (n->>'other')::numeric = 0 and jsonb_array_length(n->'accruals') = 2, n::text;
  assert n->'accruals'->0->>'description' = 'Servicio A' and n->'accruals'->0->>'reversed_on' = '2026-07-01' and n->'accruals'->1->>'reversed_on' is null, 'dice cuál está revertida: ' || n;
  perform public.venta('2026-07-03', '2026-06-30', jsonb_build_array(public.linea('70500001', 1000)));
  perform erp.cancel_accrual(a); perform erp.cancel_accrual(a);   -- deshacer la reversión y anular
  assert public.saldo('705', '2026-06-01', '2026-06-30') = -1500 and public.saldo('705', '2026-07-01', '2026-07-31') = 0, 'un ingreso de 1.000, y lo del otro cliente sigue';
  n := erp.unbilled_sales(public.v('e'), '2026-06-30')->0;
  assert (n->>'balance')::numeric = 500 and n->'accruals'->0->>'description' = 'Otro cliente', n::text;
  assert erp.unbilled_sales(public.v('e'), '2026-05-31') is null, 'antes no había nada';
  assert public.cuota(2) = 70, 'la cuota, en junio';
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', true);
  assert erp.unbilled_sales(public.v('e'), '2026-06-30') is null and not exists (select 1 from erp.uncollected_advances(public.v('e'), array[public.v('a')])), 'sin permiso, nada';
end $$;
reset role;
do $$ begin
  assert (select warning ~ 'no basta para anularla' and warning ~ 'de qué cliente' and warning ~ 'revertido' from erp.pgc_cards where code = '4309'), 'ficha 4309';
  assert not has_function_privilege('anon', 'erp.unbilled_sales(uuid,date)', 'execute') and not has_function_privilege('anon', 'erp.uncollected_advances(uuid,uuid[])', 'execute'), 'una visita sin cuenta no las usa';
end $$;
\echo 'FASE 141 OK'
