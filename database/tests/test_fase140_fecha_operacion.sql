-- =====================================================================
-- PRUEBAS FASE 140 · La fecha de la operación en las facturas emitidas (migración 0158 · v1.21.3 · ADR 0134)
-- ---------------------------------------------------------------------
-- Lo esperado sale de la norma (Ley 20/1991, art. 18; RD 1619/2012, arts. 6 y 11), no del código:
--   1. un servicio del 30/06 facturado el 03/07 es del 2.º trimestre, y el asiento y la vista previa van en esa fecha;
--   2. un anticipo cobrado el 15/05 es del 2.º trimestre y la factura final no lo cuenta otra vez;
--   3. con la misma fecha, o sin ella, todo como antes; una recibida y una rectificativa no llevan este dato;
--   4. diciembre facturado en enero: número del año nuevo sin huecos, venta e impuesto del anterior; 5. los avisos y el trimestre liquidado.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local'), ('00000000-0000-0000-0000-0000000000b2', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null);
create table public.ctx (clave text primary key, valor uuid);
create or replace function public.v(p text) returns uuid language sql as $$ select valor from public.ctx where clave = p $$;
create or replace function public.venta(p_fecha date, p_operacion date, p_base numeric default 1000, p_mas jsonb default '{}', p_cuenta text default '70500001') returns uuid language sql as $$
  select invoice_id from erp.post_invoice(jsonb_build_object('company_id', public.v('empresa'), 'invoice_type', 'sale', 'partner_id', public.v('cliente'),
    'invoice_date', p_fecha, 'operation_date', p_operacion, 'lines', jsonb_build_array(jsonb_build_object('account_no', p_cuenta, 'amount', p_base, 'tax_code', 'IGIC7'))) || p_mas) $$;
create or replace function public.cuota(p_trimestre int, p_anio int default 2026) returns numeric language sql as $$
  select (erp.tax_settlement_calc(public.v('empresa'), 'IGIC', p_anio, p_trimestre)->>'output_tax')::numeric $$;
create or replace function public.debe_fallar(p_sql text, p_texto text) returns void language plpgsql as $$
begin
  begin execute p_sql; exception when others then
    if sqlerrm ilike '%' || p_texto || '%' then return; end if;
    raise exception 'error inesperado: %', sqlerrm;
  end;
  raise exception 'debía fallar con «%»', p_texto;
end $$;
grant all on public.ctx to authenticated;
grant execute on all functions in schema public to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare x uuid; begin
  insert into erp.companies (name, industry, tax_territory, created_by) values ('Servicios de prueba (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into x;
  perform erp.create_fiscal_year(x, 2026); perform erp.create_fiscal_year(x, 2027); perform erp.setup_taxes(x);
  perform erp.create_posting_account(x, a, n) from (values ('70500001', 'Servicios'), ('43800001', 'Anticipos de clientes'), ('62300001', 'Asesoría'), ('57200001', 'Banco')) s(a, n);
  insert into public.ctx values ('empresa', x);
  insert into public.ctx select 'cliente', partner_id from erp.create_partner(x, 'customer', 'Cliente (ficticio)', 'B11111119');
  insert into public.ctx select 'acreedor', partner_id from erp.create_partner(x, 'creditor', 'Asesoría (ficticia)', 'B12345674');
end $$;

\echo '1. Servicio del 30/06 facturado el 03/07'
do $$ declare i uuid; r record; begin
  i := public.venta('2026-07-03', '2026-06-30');
  assert public.cuota(2) = 70 and public.cuota(3) = 0, format('2T %s, 3T %s', public.cuota(2), public.cuota(3));
  select f.*, e.posting_date as asiento into r from erp.invoices f join erp.journal_entries e on e.id = f.entry_id where f.id = i;
  assert r.asiento = '2026-06-30' and r.posting_date = '2026-06-30' and r.operation_date = '2026-06-30' and r.invoice_date = '2026-07-03', r::text;
  assert r.due_date >= '2026-07-03', 'el plazo de pago cuenta desde la factura: ' || r.due_date;
  assert (select operation_date from erp.v_invoice_register where invoice_id = i) = '2026-06-30' and (select operation_date from erp.v_invoices where id = i) = '2026-06-30', 'los libros la enseñan';
  assert (erp.tax_settlement_calc(public.v('empresa'), 'IGIC', 2026, 2)->>'difference')::numeric = 0, 'libro registro = contabilidad';
end $$;

\echo '2. Anticipo cobrado el 15/05, con su factura el 20/05, y factura final en julio'
do $$ declare a uuid; begin
  a := public.venta('2026-05-20', '2026-05-15', 200, '{"is_advance": true}', '43800001');
  assert public.cuota(2) = 84, 'el anticipo, en el 2.º trimestre: ' || public.cuota(2);
  perform erp.post_payment(jsonb_build_object('company_id', public.v('empresa'), 'payment_type', 'collection', 'partner_id', public.v('cliente'), 'payment_date', '2026-05-15',
    'cash_account_no', '57200001', 'amount', 214, 'applications', jsonb_build_array(jsonb_build_object('invoice_id', a, 'amount', 214))));
  perform erp.post_invoice(jsonb_build_object('company_id', public.v('empresa'), 'invoice_type', 'sale', 'partner_id', public.v('cliente'), 'invoice_date', '2026-07-20', 'operation_date', '2026-07-20',
    'lines', jsonb_build_array(jsonb_build_object('account_no', '70500001', 'amount', 1000, 'tax_code', 'IGIC7'), jsonb_build_object('account_no', '43800001', 'amount', 200, 'tax_code', 'IGIC7', 'advance_invoice_id', a))));
  assert public.cuota(2) = 84 and public.cuota(3) = 56, format('en total 70 de la venta: 2T %s, 3T %s', public.cuota(2), public.cuota(3));
end $$;

\echo '3. Lo que no cambia'
do $$ declare i uuid; r erp.invoices; begin
  i := public.venta('2026-08-10', '2026-08-10'); select * into r from erp.invoices where id = i;
  assert r.posting_date = '2026-08-10' and r.invoice_no like 'F-2026-%', 'misma fecha';
  i := public.venta('2026-08-11', null); select * into r from erp.invoices where id = i;
  assert r.posting_date = '2026-08-11' and r.operation_date is null, 'sin fecha de la operación, como antes';
  perform public.debe_fallar($q$ select public.venta('2026-08-11', null, 100, '{"posting_date": "2026-08-01"}') $q$, 'posting date cannot be earlier');
  perform public.debe_fallar($q$ select public.venta('2026-08-11', '2026-08-01', 100, jsonb_build_object('document_kind', 'credit_memo', 'corrected_reference', 'F-1')) $q$, 'Only an issued invoice');
  perform public.debe_fallar(format($q$ select erp.post_invoice(%L) $q$, jsonb_build_object('company_id', public.v('empresa'), 'invoice_type', 'purchase', 'partner_id', public.v('acreedor'),
    'external_document_no', 'A-0', 'invoice_date', '2026-08-11', 'operation_date', '2026-08-01', 'lines', jsonb_build_array(jsonb_build_object('account_no', '62300001', 'amount', 100, 'tax_code', 'IGIC7')))), 'Only an issued invoice');
  select invoice_id into i from erp.post_invoice(jsonb_build_object('company_id', public.v('empresa'), 'invoice_type', 'purchase', 'partner_id', public.v('acreedor'), 'external_document_no', 'A-1',
    'invoice_date', '2026-06-29', 'posting_date', '2026-07-02', 'operation_date', '', 'lines', jsonb_build_array(jsonb_build_object('account_no', '62300001', 'amount', 100, 'tax_code', 'IGIC7'))));
  select * into r from erp.invoices where id = i;
  assert r.posting_date = '2026-07-02' and r.operation_date is null, 'la recibida se contabiliza cuando se registra';
end $$;

\echo '4. Diciembre facturado en enero'
do $$ declare i uuid; a erp.invoices; b erp.invoices; c erp.invoices; begin
  i := public.venta('2027-01-04', '2027-01-04'); select * into a from erp.invoices where id = i;
  i := public.venta('2027-01-05', '2026-12-20'); select * into b from erp.invoices where id = i;
  i := public.venta('2027-01-07', null); select * into c from erp.invoices where id = i;
  assert a.invoice_no = 'F-2027-0001' and b.invoice_no = 'F-2027-0002' and c.invoice_no = 'F-2027-0003', 'correlativas: ' || a.invoice_no || ' ' || b.invoice_no || ' ' || c.invoice_no;
  assert (select year from erp.fiscal_years where id = b.fiscal_year_id) = 2026 and (select f.year from erp.journal_entries e join erp.fiscal_years f on f.id = e.fiscal_year_id where e.id = b.entry_id) = 2026, 'la venta es de 2026';
  assert public.cuota(4) = 70 and public.cuota(1, 2027) = 140, format('4T %s, 1T %s', public.cuota(4), public.cuota(1, 2027));
end $$;

\echo '5. Los avisos y el trimestre liquidado'
do $$ declare e uuid := public.v('empresa'); n jsonb; p uuid; begin
  assert erp.invoice_date_notices(e, '2026-07-15', '2026-06-30')->'late' = 'null', 'el día 15 aún está en plazo';
  assert erp.invoice_date_notices(e, '2026-07-16', '2026-06-30')->'late'->>'deadline' = '2026-07-15', 'el 16 ya es tarde';
  assert erp.invoice_date_notices(e, '2026-07-16', '2026-07-16') is null, 'con la misma fecha no hay avisos';
  assert erp.invoice_date_notices(e, '2026-10-02', '2026-09-30')->'unbilled' = 'null', 'nada en la 4309';
  select accrual_id into p from erp.create_accrual(jsonb_build_object('company_id', e, 'kind', 'accrued_income', 'cutoff_date', '2026-09-30', 'description', 'Trabajo sin facturar (ficticio)', 'pl_account_no', '70500001', 'amount', 1000));
  n := erp.invoice_date_notices(e, '2026-10-02', '2026-09-30');
  assert jsonb_array_length(n->'unbilled') = 1 and (n->'unbilled'->0->>'balance')::numeric = 1000 and n->'unbilled'->0->>'account_no' like '4309%', n::text;
  perform erp.cancel_accrual(p);
  assert erp.invoice_date_notices(e, '2026-10-02', '2026-09-30')->'unbilled' = 'null', 'anulada, ya no se duplica';
  perform erp.post_tax_settlement(e, 'IGIC', 2026, 1); perform erp.post_tax_settlement(e, 'IGIC', 2026, 2);
  assert erp.invoice_date_notices(e, '2026-07-10', '2026-06-30')->'settled' = '{"tax_type": "IGIC", "quarter": 2, "year": 2026}', 'avisa antes de registrar';
  assert erp.invoice_date_notices(e, '2026-07-10', '2026-07-01')->'settled' = 'null', 'el 3.º está abierto';
  perform public.debe_fallar($q$ select public.venta('2026-07-10', '2026-06-30') $q$, 'already settled');
  -- quien no lee la empresa no recibe nada
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', true);
  assert erp.invoice_date_notices(e, '2026-07-16', '2026-06-30') is null, 'sin permiso, nada';
end $$;
reset role;

\echo '6. Las cajas cuentan en el mes de su ingreso, y las fichas ya no avisan del límite'
do $$ declare f text; begin
  foreach f in array array['forecast_month', 'forecast_zoom', 'management_close', 'forecast_accuracy_calc'] loop
    assert (select bool_and(prosrc !~ 'i\.invoice_date (between|<=)' and prosrc ~ 'coalesce\(i\.operation_date, i\.invoice_date\)') from pg_proc where proname = f and pronamespace = 'erp'::regnamespace), f;
  end loop;
  assert (select warning !~ 'Este ERP usa la fecha contable' and warning ~ 'Fecha de la operación' from erp.pgc_cards where code = '477'), 'ficha 477';
  assert (select warning ~ 'no contar la venta dos veces' from erp.pgc_cards where code = '4309'), 'ficha 4309';
  assert not has_function_privilege('anon', 'erp.invoice_date_notices(uuid,date,date)', 'execute'), 'una visita sin cuenta no la usa';
end $$;
\echo 'FASE 140 OK'
