-- =====================================================================
-- PRUEBAS FASE 145 · Operaciones con la Unión Europea y tres arreglos de la 19A (migración 0163, ADR 0139)
-- ---------------------------------------------------------------------
-- Calculado a mano desde la norma, no desde el código:
--  RD 1624/1992, art. 81 (periodos) y art. 80 (rectificaciones) · Ley 37/1992, arts. 25, 75.Uno.8.º, 75.Dos, 76 y 104
--   A. 20.000 en enero, 31.000 en febrero y 4.000 en marzo → enero y febrero juntos, 51.000, y marzo aparte, 4.000
--   B. 51.000 en enero y un abono de 2.000 en marzo → enero ya se superó: tres declaraciones mensuales
--   C. 50.000,00 exactos → trimestral. 50.000,01 en marzo → el trimestre entero, y los cuatro siguientes, mensuales. Compras solas de 80.000 → trimestral
--   D. Entrega de 10.000 declarada en el 1T; abonos de 1.000 en el 2T y de 2.000 en el 3T → rectificada 9.000 y después 7.000; declarada, 10.000 siempre
--   E. Venta: anticipo de 3.000 en marzo y entrega de 10.000 en abril → cero en el 1T y 10.000 en el 2T
--      Compra: lo mismo. Cuota del 21 % de 10.000 = 2.100 en el 2T y nada en el 1T. Con prorrata del 80 %, deducible 1.680
--   F. Sale el 28-03 y se factura el 05-04 → 2T (día 15 del mes siguiente o la factura, si es anterior). El ingreso, en marzo
--   G. Servicio de 5.000 con abono de 500 por la 708 → S 4.500. Las 607 y 206 → clave I
--   H. Mareta Alta 2026: partida VII 10.137 = 9.537 del ejercicio + 600 de 2025 sin aplicar
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local'), ('00000000-0000-0000-0000-0000000000b2', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null), ('00000000-0000-0000-0000-0000000000b2', 'owner', null);
create table public.ctx (k text primary key, id uuid); grant all on public.ctx to authenticated;
create or replace function public.e(text) returns uuid language sql as $$ select id from public.ctx where k = $1 $$;
create or replace function public.falla(q text, frag text) returns boolean language plpgsql as $$
begin execute q; raise notice 'no falló: %', q; return false;
exception when raise_exception then if sqlerrm ilike '%' || frag || '%' then return true; end if; raise notice 'otro error: %', sqlerrm; return false; end $$;
create or replace function public.f(e uuid, tipo text, tercero uuid, fecha date, lineas jsonb, mas jsonb default '{}') returns uuid language sql as $$
  select invoice_id from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', tipo, 'partner_id', tercero, 'invoice_date', fecha, 'lines', lineas,
    'external_document_no', case tipo when 'purchase' then 'P-' || substr(md5(random()::text), 1, 10) end) || mas) $$;
create or replace function public.abono(original uuid) returns jsonb language sql as $$ select jsonb_build_object('document_kind', 'credit_memo', 'corrected_invoice_id', original) $$;
create or replace function public.caja(e uuid, a int, q int, c text) returns numeric language sql as $$ select coalesce(sum(amount), 0) from erp.tax_form_boxes(e, a, q) where box = c $$;
create or replace function public.saldo(e uuid, cta text, d date) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.posting_date <= d and g.account_no like cta || '%' $$;
create or replace function public.m349(e uuid, a int) returns text language sql as $$
  select string_agg(p.period || ':' || coalesce((select string_agg(f.op_key || f.amount::numeric(15,2), '+' order by f.op_key) from erp.form_349_at(e, p.date_from, p.date_to) f where f.section = 'operation'), '0'), ' ' order by p.date_from)
  from erp.form_349_periods(e, a) p $$;
create or replace function public.asiento(e uuid, d date, debe text, haber text, n numeric) returns void language plpgsql as $$
declare v uuid;
begin
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description) select e, y.id, d, 'Prueba' from erp.fiscal_years y where y.company_id = e and d between y.starting_date and y.ending_date returning id into v;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select v, e, x.o, g.id, x.a, x.b from (values (1, debe, n, 0::numeric), (2, haber, 0::numeric, n)) x(o, c, a, b) join erp.gl_accounts g on g.company_id = e and g.account_no = x.c;
  perform erp.post_entry(v);
end $$;
create or replace function public.nueva(n text, t text default 'mainland') returns uuid language plpgsql as $$
declare e uuid; x record;
begin
  insert into erp.companies (name, industry, tax_territory, legal_form, control_mode, created_by) values (n || ', S. L. (ficticia)', 'retail', t, 'sl', 'guided', auth.uid()) returning id into e;
  perform erp.create_fiscal_year(e, 2026); perform erp.create_fiscal_year(e, 2027); perform erp.setup_taxes(e);
  for x in select * from (values ('60000001', 'Compras de mercaderías'), ('60700001', 'Trabajos realizados por otras empresas'), ('20600001', 'Aplicaciones informáticas'), ('62300001', 'Servicios de profesionales'),
      ('40700001', 'Anticipos a proveedores'), ('43800001', 'Anticipos de clientes'), ('70000001', 'Ventas de mercaderías'), ('70500001', 'Prestaciones de servicios'), ('70800001', 'Devoluciones de ventas'), ('70900001', 'Rappels sobre ventas')) v(a, b) loop
    if not exists (select 1 from erp.gl_accounts g where g.company_id = e and g.account_no = x.a) then perform erp.create_posting_account(e, x.a, x.b); end if;
  end loop;
  insert into public.ctx select n || '/C', partner_id from erp.create_partner(e, 'customer', 'Kunde Ficticia GmbH', 'DE987654321', 'eu');
  insert into public.ctx select n || '/S', partner_id from erp.create_partner(e, 'customer', 'Sin Número SARL (ficticia)', null, 'eu');
  insert into public.ctx select n || '/P', partner_id from erp.create_partner(e, 'vendor', 'Lieferant Ficticia GmbH', 'DE123456789', 'eu');
  insert into public.ctx values (n, e);
  return e;
end $$;
grant execute on all functions in schema public to authenticated;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. Las declaraciones que tocan ----------
do $$
declare a uuid := public.nueva('A'); b uuid := public.nueva('B'); c uuid := public.nueva('C'); c2 uuid := public.nueva('C2'); c3 uuid := public.nueva('C3'); o uuid;
begin
  perform public.f(a, 'sale', public.e('A/C'), '2026-01-20', '[{"account_no":"70000001","amount":20000,"tax_code":"VAT_EU"}]');
  perform public.f(a, 'sale', public.e('A/C'), '2026-02-20', '[{"account_no":"70000001","amount":31000,"tax_code":"VAT_EU"}]');
  perform public.f(a, 'sale', public.e('A/C'), '2026-03-20', '[{"account_no":"70000001","amount":4000,"tax_code":"VAT_EU"}]');
  assert public.m349(a, 2026) like '01-02:E51000.00 03:E4000.00 04:0 05:0 %', 'A: trimestre truncado y marzo: ' || public.m349(a, 2026);
  assert (select string_agg(kind || '/' || reason, ' ' order by date_from) from erp.form_349_periods(a, 2026) where quarter <= 2) = 'truncated/over2 month/over2 month/before month/before month/before', 'A: y por qué';
  assert (select string_agg(period, ' ' order by date_from) from erp.form_349_periods(a, 2027)) = '01 02 03 2T 3T 4T', 'A: mensual en los cuatro trimestres siguientes, y después vuelve al trimestre';

  o := public.f(b, 'sale', public.e('B/C'), '2026-01-20', '[{"account_no":"70000001","amount":51000,"tax_code":"VAT_EU"}]');
  perform public.f(b, 'sale', public.e('B/C'), '2026-03-10', '[{"account_no":"70000001","amount":2000,"tax_code":"VAT_EU"}]', public.abono(o));
  assert (select string_agg(period, ' ' order by date_from) from erp.form_349_periods(b, 2026) where quarter = 1) = '01 02 03', 'B: un abono posterior no deshace enero';
  assert (select (section, amount, corrected_period, previously_declared) from erp.form_349_at(b, '2026-03-01', '2026-03-31')) = ('rectification'::text, 49000::numeric, '01 2026'::text, 51000::numeric), 'B: en marzo se rectifica enero';

  perform public.f(c, 'sale', public.e('C/C'), '2026-03-20', '[{"account_no":"70000001","amount":50000,"tax_code":"VAT_EU"}]');
  assert (select string_agg(period, ' ' order by date_from) from erp.form_349_periods(c, 2026)) = '1T 2T 3T 4T' and erp.form_349_period(c, 2026, 1) = 'quarterly', 'C: 50.000 exactos no pasan';
  perform public.f(c2, 'sale', public.e('C2/C'), '2026-03-20', '[{"account_no":"70000001","amount":50000.01,"tax_code":"VAT_EU"}]');
  assert (select string_agg(period, ' ' order by date_from) from erp.form_349_periods(c2, 2026)) = '1T 04 05 06 07 08 09 10 11 12' and erp.form_349_period(c2, 2026, 2) = 'monthly', 'C: superado en el tercer mes, el trimestre entero y después meses';
  perform public.f(c3, 'purchase', public.e('C3/P'), '2026-02-20', '[{"account_no":"60000001","amount":80000,"tax_code":"VAT21_AIB"}]');
  assert public.m349(c3, 2026) = '1T:A80000.00 2T:0 3T:0 4T:0', 'C: las compras no cuentan para el límite';
  raise notice 'OK  · 349: 51.000 + 4.000, enero no se deshace, 50.000 exactos es trimestral y las compras no cuentan';
end $$;

-- ---------- 2. Rectificaciones sucesivas ----------
do $$
declare d uuid := public.nueva('D'); o uuid;
begin
  o := public.f(d, 'sale', public.e('D/C'), '2026-02-10', '[{"account_no":"70000001","amount":10000,"tax_code":"VAT_EU"}]');
  perform public.f(d, 'sale', public.e('D/C'), '2026-04-10', '[{"account_no":"70000001","amount":1000,"tax_code":"VAT_EU"}]', public.abono(o));
  perform public.f(d, 'sale', public.e('D/C'), '2026-07-10', '[{"account_no":"70000001","amount":2000,"tax_code":"VAT_EU"}]', public.abono(o));
  assert (select (amount, previously_declared, rectified_before, corrected_period) from erp.form_349_at(d, '2026-04-01', '2026-06-30')) = (9000::numeric, 10000::numeric, null::numeric, '1T 2026'::text), 'D: la primera';
  assert (select (amount, previously_declared, rectified_before, corrected_period) from erp.form_349_at(d, '2026-07-01', '2026-09-30')) = (7000::numeric, 10000::numeric, 9000::numeric, '1T 2026'::text), 'D: la segunda acumula las dos';
  assert (select (amount, previously_declared) from erp.form_349(d, 2026, 3)) = (7000::numeric, 10000::numeric), 'D: y la función anterior, igual';
  raise notice 'OK  · 349: la segunda rectificación dice 7.000 (antes, 9.000)';
end $$;

-- ---------- 3. Anticipos y fecha ----------
do $$
declare x uuid := public.nueva('E'); a uuid; z uuid; s uuid; i erp.invoices; j jsonb;
begin
  a := public.f(x, 'sale', public.e('E/C'), '2026-03-20', '[{"account_no":"43800001","amount":3000,"tax_code":"VAT_EU"}]', '{"is_advance":true}');
  assert public.caja(x, 2026, 1, '59') = 0 and public.m349(x, 2026) like '1T:0 %', 'E: el anticipo de bienes no se declara';
  assert (select total_amount from erp.invoices where id = a) = 3000 and public.saldo(x, '438', '2026-03-31') = -3000, 'E: pero la factura de anticipo es de 3.000, como siempre';
  z := public.f(x, 'sale', public.e('E/C'), '2026-04-20', jsonb_build_array('{"account_no":"70000001","amount":10000,"tax_code":"VAT_EU"}'::jsonb,
    jsonb_build_object('account_no', '43800001', 'amount', 3000, 'tax_code', 'VAT_EU', 'advance_invoice_id', a)));
  assert public.caja(x, 2026, 2, '59') = 10000 and public.m349(x, 2026) like '1T:0 2T:E10000.00 %', 'E: la entrega entera, en el 2T: ' || public.m349(x, 2026);
  assert (select total_amount from erp.invoices where id = z) = 7000 and public.saldo(x, '438', '2026-04-30') = 0 and public.caja(x, 2026, null, '103') = 10000, 'E: se cobran los 7.000 que faltan';
  -- rectificar la entrega entera devuelve el anticipo y deja el 349 en cero
  perform public.f(x, 'sale', public.e('E/C'), '2026-05-20', jsonb_build_array('{"account_no":"70000001","amount":10000,"tax_code":"VAT_EU"}'::jsonb,
    jsonb_build_object('account_no', '43800001', 'amount', 3000, 'tax_code', 'VAT_EU', 'advance_invoice_id', a)), public.abono(z));
  assert public.caja(x, 2026, 2, '59') = 0 and public.m349(x, 2026) like '1T:0 2T:0 %', 'E: y al rectificarla entera, nada: ' || public.m349(x, 2026);
  -- el anticipo de un servicio sí se declara al cobrarlo
  s := public.f(x, 'sale', public.e('E/C'), '2026-08-20', '[{"account_no":"43800001","amount":1000,"tax_code":"VAT_EU"}]', '{"is_advance":true,"advance_for":"services"}');
  perform public.f(x, 'sale', public.e('E/C'), '2026-10-20', jsonb_build_array('{"account_no":"70500001","amount":4000,"tax_code":"VAT_EU"}'::jsonb,
    jsonb_build_object('account_no', '43800001', 'amount', 1000, 'tax_code', 'VAT_EU', 'advance_invoice_id', s)));
  assert public.m349(x, 2026) like '% 3T:S1000.00 4T:S3000.00', 'E: anticipo de un servicio: ' || public.m349(x, 2026);
  assert public.falla(format($q$select public.f(%L, 'sale', %L, '2026-08-20', '[{"account_no":"43800001","amount":1,"tax_code":"VAT_EU"}]', '{"is_advance":true,"advance_for":"otra"}')$q$, x, public.e('E/C')), 'for goods or for services'), 'E: solo bienes o servicios';
  raise notice 'OK  · ventas: el anticipo de bienes espera a la entrega (0 y 10.000); el de servicios, no';
end $$;
do $$
declare x uuid := public.nueva('EC'); a uuid; z uuid; r uuid;
begin
  a := public.f(x, 'purchase', public.e('EC/P'), '2026-03-20', '[{"account_no":"40700001","amount":3000,"tax_code":"VAT21_AIB"}]', '{"is_advance":true}');
  assert public.saldo(x, '477', '2026-03-31') = 0 and public.saldo(x, '472', '2026-03-31') = 0 and public.saldo(x, '407', '2026-03-31') = 3000, 'E: sin impuesto en el anticipo';
  assert public.caja(x, 2026, 1, '10') = 0 and public.caja(x, 2026, 1, '11') = 0 and public.caja(x, 2026, 1, '37') = 0 and public.m349(x, 2026) like '1T:0 %', 'E: y nada en el 1T';
  z := public.f(x, 'purchase', public.e('EC/P'), '2026-04-20', jsonb_build_array('{"account_no":"60000001","amount":10000,"tax_code":"VAT21_AIB"}'::jsonb,
    jsonb_build_object('account_no', '40700001', 'amount', 3000, 'tax_code', 'VAT21_AIB', 'advance_invoice_id', a)));
  assert public.saldo(x, '477', '2026-04-30') = -2100 and public.saldo(x, '472', '2026-04-30') = 2100 and public.saldo(x, '407', '2026-04-30') = 0 and public.saldo(x, '400', '2026-04-30') = -10000, 'E: 2.100 con la entrega';
  assert public.caja(x, 2026, 2, '10') = 10000 and public.caja(x, 2026, 2, '11') = 2100 and public.caja(x, 2026, 2, '36') = 10000 and public.caja(x, 2026, 2, '37') = 2100, 'E: casillas del 303';
  assert public.caja(x, 2026, null, '25') = 10000 and public.caja(x, 2026, null, '26') = 2100, 'E: y del 390';
  assert (select (total_base, total_amount) from erp.invoices where id = z) = (7000::numeric, 7000::numeric) and (select (tax_base, moved_base, tax_amount) from erp.invoice_tax_lines where invoice_id = z) = (7000::numeric, 3000::numeric, 2100::numeric), 'E: la factura final';
  assert public.m349(x, 2026) like '1T:0 2T:A10000.00 %', 'E: 349: ' || public.m349(x, 2026);
  assert not exists (select 1 from erp.integrity_checks(x, 2026) c where c.status = 'fail'), 'E: y los controles, bien';
  -- rectificar un anticipo sin gastar no toca el impuesto
  a := public.f(x, 'purchase', public.e('EC/P'), '2026-07-20', '[{"account_no":"40700001","amount":500,"tax_code":"VAT21_AIB"}]', '{"is_advance":true}');
  r := public.f(x, 'purchase', public.e('EC/P'), '2026-08-20', '[{"account_no":"40700001","amount":500,"tax_code":"VAT21_AIB"}]', public.abono(a));
  assert public.saldo(x, '477', '2026-12-31') = -2100 and public.saldo(x, '407', '2026-12-31') = 0 and (select (tax_base, moved_base) from erp.invoice_tax_lines where invoice_id = r) = (-500::numeric, 500::numeric) and public.m349(x, 2026) like '% 3T:0 4T:0', 'E: anticipo devuelto';
  raise notice 'OK  · compras: 0 en el anticipo y 2.100 con la entrega (antes, 630 y 1.470)';
end $$;
do $$   -- con prorrata: el 80 % de 2.100 = 1.680 y 420 más de coste, todo en las compras
declare x uuid := public.nueva('EP'); a uuid;
begin
  perform erp.set_pro_rata(x, 'VAT', 2026, 80);
  a := public.f(x, 'purchase', public.e('EP/P'), '2026-03-20', '[{"account_no":"40700001","amount":3000,"tax_code":"VAT21_AIB"}]', '{"is_advance":true}');
  perform public.f(x, 'purchase', public.e('EP/P'), '2026-04-20', jsonb_build_array('{"account_no":"60000001","amount":10000,"tax_code":"VAT21_AIB"}'::jsonb,
    jsonb_build_object('account_no', '40700001', 'amount', 3000, 'tax_code', 'VAT21_AIB', 'advance_invoice_id', a)));
  assert public.saldo(x, '472', '2026-12-31') = 1680 and public.saldo(x, '477', '2026-12-31') = -2100 and public.saldo(x, '600', '2026-12-31') = 10420 and public.saldo(x, '407', '2026-12-31') = 0, 'E: prorrata del 80 %';
  raise notice 'OK  · compras con prorrata: 1.680 deducibles y 420 de coste, con la entrega';
end $$;
do $$
declare x uuid := public.nueva('F');
begin
  perform public.f(x, 'sale', public.e('F/C'), '2026-04-05', '[{"account_no":"70000001","amount":8000,"tax_code":"VAT_EU"}]', '{"operation_date":"2026-03-28"}');
  assert public.saldo(x, '700', '2026-03-31') = -8000, 'F: el ingreso, en marzo';
  assert public.caja(x, 2026, 1, '59') = 0 and public.caja(x, 2026, 2, '59') = 8000 and public.m349(x, 2026) like '1T:0 2T:E8000.00 %', 'F: la declaración, en abril: ' || public.m349(x, 2026);
  perform public.f(x, 'sale', public.e('F/C'), '2026-07-10', '[{"account_no":"70000001","amount":100,"tax_code":"VAT_EU"}]', '{"operation_date":"2026-05-10"}');
  assert (select posting_date from erp.intra_eu_lines(x) where amount = 100) = '2026-06-15', 'F: si la factura tarda, el día 15 del mes siguiente';
  perform public.f(x, 'sale', public.e('F/C'), '2026-07-05', '[{"account_no":"70500001","amount":200,"tax_code":"VAT_EU"}]', '{"operation_date":"2026-06-28"}');
  assert (select (op_key, posting_date) from erp.intra_eu_lines(x) where amount = 200) = ('S'::text, '2026-06-28'::date), 'F: un servicio, cuando se presta';
  -- y el año de la prorrata, el mismo: sale en diciembre, se factura en enero
  perform public.f(x, 'sale', public.e('F/C'), '2027-01-08', '[{"account_no":"70000001","amount":5000,"tax_code":"VAT_EU"}]', '{"operation_date":"2026-12-28"}');
  perform erp.set_pro_rata(x, 'VAT', 2026, 100);
  assert (erp.pro_rata_calc(x, 'VAT', 2026)->>'operations_total')::numeric = 8300 and public.caja(x, 2026, null, '108') = 8300 and public.caja(x, 2027, 1, '59') = 5000, 'F: 8.300 en 2026 y 5.000 en 2027';
  raise notice 'OK  · fecha: sale en marzo, factura de abril → 2T, con el ingreso en marzo';
end $$;

-- ---------- 4. Claves y NIF-IVA ----------
do $$
declare x uuid := public.nueva('G'); o uuid; q text;
begin
  o := public.f(x, 'sale', public.e('G/C'), '2026-02-10', '[{"account_no":"70500001","amount":5000,"tax_code":"VAT_EU"}]');
  perform public.f(x, 'sale', public.e('G/C'), '2026-03-10', '[{"account_no":"70800001","amount":500,"tax_code":"VAT_EU"}]', public.abono(o));
  perform public.f(x, 'purchase', public.e('G/P'), '2026-02-11', '[{"account_no":"60700001","amount":600,"tax_code":"VAT21_AIB"}]');
  perform public.f(x, 'purchase', public.e('G/P'), '2026-02-12', '[{"account_no":"20600001","amount":4000,"tax_code":"VAT21_AIB"}]');
  perform public.f(x, 'purchase', public.e('G/P'), '2026-02-13', '[{"account_no":"60000001","amount":100,"tax_code":"VAT21_AIB"}]');
  assert public.m349(x, 2026) like '1T:A100.00+I4600.00+S4500.00 %', 'G: claves: ' || public.m349(x, 2026);
  assert public.caja(x, 2026, null, '551') = 4600 and public.caja(x, 2026, null, '25') = 100 and public.caja(x, 2026, null, '637') = 4600, 'G: y el desglose del 390';
  -- un rappel en la misma factura sigue a sus líneas
  perform public.f(x, 'sale', public.e('G/C'), '2026-05-10', '[{"account_no":"70500001","amount":1000,"tax_code":"VAT_EU"},{"account_no":"70900001","amount":100,"tax_code":"VAT_EU"}]');
  assert public.m349(x, 2026) like '% 2T:S900.00 %', 'G: el rappel, con su servicio';

  assert public.falla(format($q$select public.f(%L, 'sale', %L, '2026-06-10', '[{"account_no":"70000001","amount":10,"tax_code":"VAT_EU"}]')$q$, x, public.e('G/S')), 'needs the EU VAT number'), 'sin NIF-IVA no hay entrega exenta';
  assert public.falla(format($q$select * from erp.preview_invoice(%L)$q$, jsonb_build_object('company_id', x, 'invoice_type', 'sale', 'partner_id', public.e('G/S'), 'invoice_date', '2026-06-10', 'is_advance', true,
    'lines', '[{"account_no":"43800001","amount":10,"tax_code":"VAT_EU"}]'::jsonb)), 'needs the EU VAT number'), 'ni su anticipo';
  perform public.f(x, 'sale', public.e('G/S'), '2026-06-10', '[{"account_no":"70500001","amount":10,"tax_code":"VAT_EU"}]');   -- un servicio se registra: la web avisa
  foreach q in array array['DE987654321', 'fr 12 345678901', 'NL123456789B01', 'IE1234567WA', 'EL123456789', 'XI123456789', 'ATU12345678'] loop assert erp.valid_eu_vat(q), 'forma correcta: ' || q; end loop;
  foreach q in array array['HOLA', 'DE12345678', '987654321', 'ESB12345674', 'GB123456789', 'GR123456789', ''] loop assert not erp.valid_eu_vat(q), 'forma incorrecta: ' || q; end loop;
  assert not erp.valid_eu_vat(null), 'vacío';
  raise notice 'OK  · claves: S 4.500 (antes S 5.000 y E −500), 607 y 206 son I; sin NIF-IVA, la entrega exenta no se registra';
end $$;

-- ---------- 5. Rótulos ----------
do $$
declare x uuid := public.nueva('R');
begin
  perform public.f(x, 'sale', public.e('R/C'), '2026-02-10', '[{"account_no":"70500001","amount":50,"tax_code":"VAT_EU"}]');
  assert (select concept from erp.tax_form_boxes(x, 2026, 1) where box = '59') = 'Entregas intracomunitarias de bienes y servicios', 'casilla 59';
  -- el IVA aún no tiene el código de venta con inversión en este ERP: se mira el rótulo que llevará
  assert pg_get_functiondef('erp.tax_form_boxes(uuid, integer, integer)'::regprocedure) like '%(''info_isp'', ''122''%', 'casilla 122';
end $$;

-- ---------- 6. El resultado del balance ----------
insert into public.ctx select 'M', (erp.create_case_company('mareta_alta', 'full')->>'company_id')::uuid;
select format('select erp.case_continue(%L, 3)', public.e('M')) from generate_series(1, 4) \gexec
do $$
declare m uuid := public.e('M'); b jsonb; c jsonb;
begin
  b := erp.result_breakdown(m, 2026);
  assert b = '{"total": 10137.00, "current": 9537.00, "prior": 600.00}', 'H: ' || b::text;
  c := erp.chat_tool(m, 2026, 'estado_financiero', '{"tipo":"balance"}');
  assert (c->'partida_vii'->>'del_ejercicio')::numeric = 9537 and (c->'partida_vii'->>'de_anteriores_sin_aplicar')::numeric = 600 and c->'partida_vii'->>'nota' like '%del_ejercicio%', 'H: Lopi, igual: ' || (c->'partida_vii')::text;
  assert not (erp.chat_tool(m, 2026, 'estado_financiero', '{"tipo":"pyg"}') ? 'partida_vii'), 'H: en la cuenta de resultados no hace falta';
end $$;
do $$   -- un resultado anterior negativo: se ve aparte, y al aplicarlo desaparece
declare x uuid := public.nueva('N'); d uuid;
begin
  perform erp.create_posting_account(x, '12900001', 'Resultado del ejercicio') where not exists (select 1 from erp.gl_accounts where company_id = x and account_no = '12900001');
  perform erp.create_posting_account(x, '12100001', 'Resultados negativos de ejercicios anteriores') where not exists (select 1 from erp.gl_accounts where company_id = x and account_no = '12100001');
  perform erp.create_posting_account(x, '10000001', 'Capital social') where not exists (select 1 from erp.gl_accounts where company_id = x and account_no = '10000001');
  perform public.asiento(x, '2026-01-01', '12900001', '10000001', 250);
  perform public.f(x, 'sale', public.e('N/C'), '2026-02-10', '[{"account_no":"70000001","amount":1000,"tax_code":"VAT_EU"}]');
  assert erp.result_breakdown(x, 2026) = '{"total": 750.00, "current": 1000.00, "prior": -250.00}', 'H: negativo: ' || erp.result_breakdown(x, 2026)::text;
  assert erp.result_breakdown(x, 2026, '2026-01-31') = '{"total": -250.00, "current": 0, "prior": -250.00}'::jsonb, 'H: a una fecha: ' || erp.result_breakdown(x, 2026, '2026-01-31')::text;
  perform public.asiento(x, '2026-06-30', '12100001', '12900001', 250);
  assert (erp.result_breakdown(x, 2026)->>'prior')::numeric = 0 and not (erp.chat_tool(x, 2026, 'estado_financiero', '{"tipo":"balance"}') ? 'partida_vii'), 'H: aplicado, ya no hay nada que separar';
  raise notice 'OK  · partida VII: 9.537 del ejercicio y 600 de 2025; con pérdidas anteriores y después de aplicarlas, también';
end $$;

-- ---------- 7. Los dos controles internos ----------
insert into public.ctx select 'T', (erp.create_case_company('taller_atlantico', 'full')->>'company_id')::uuid;
insert into public.ctx select 'U', (erp.create_case_company('taller_atlantico', 'until_closing')->>'company_id')::uuid;
do $$
declare t uuid := public.e('T'); u uuid := public.e('U'); f uuid; v uuid; s text;
begin
  assert (select count(*) filter (where status = 'ok') || '/' || count(*) from erp.case_compare(t)) = '97/97', 'case_compare: Taller, 97 de 97';
  -- hasta el cierre, y todo hecho menos el impuesto
  perform erp.post_depreciation(u, '2026-12-31'); perform erp.grant_year_end(u, '2026-12-31'); perform erp.loan_year_end(u, '2026-12-31');
  perform erp.create_accrual(jsonb_build_object('company_id', u, 'kind', 'prepaid_expense', 'description', 'Seguro', 'pl_account_no', '62500001', 'cutoff_date', '2026-12-31', 'total_amount', 1200,
    'coverage_start', '2026-10-01', 'coverage_months', 12));
  select i.id into f from erp.invoices i join erp.business_partners b on b.id = i.partner_id where i.company_id = u and b.name = 'Cliente Dudoso SL';
  perform erp.impair_receivable(jsonb_build_object('invoice_id', f, 'impair_date', '2026-12-31'));
  perform erp.post_inventory(jsonb_build_object('company_id', u, 'count_date', '2026-12-31', 'lines', '[{"account_no": "30000001", "final_value": 8000}]'::jsonb));
  assert (select string_agg(p.n::text, ',' order by p.n) from erp.case_progress(u) p where p.status = 'pending') = '18,19', 'case_compare: solo queda el impuesto';
  select string_agg(kind || '.' || code, ' ' order by sort) into s from erp.case_compare(u) where status in ('diff', 'missing');
  assert s is null, 'case_compare: lo que depende del impuesto está pendiente, y nada sale como diferencia: ' || s;
  perform public.asiento(u, '2026-12-31', '57200001', '10000001', 1000);   -- 1.000 € de más en el banco
  assert (select string_agg(code, ' ' order by sort) from erp.case_compare(u) where kind = 'balance' and status = 'diff' and difference = 1000) like '%AC.VI%ACT%', 'case_compare: el error del activo se ve sin esperar al impuesto: '
    || (select string_agg(code || ' ' || status || ' ' || difference, ' · ' order by sort) from erp.case_compare(u) where kind = 'balance' and status <> 'ok');
end $$;
reset role;
insert into erp.case_expected (case_key, kind, code, amount, sort) values ('taller_atlantico', 'balance', 'NO.EXISTE', 0, 9999);
set role authenticated;
do $$
declare t uuid := public.e('T');
begin
  assert (select (status, ok, actual) from erp.case_compare(t) where code = 'NO.EXISTE') = ('missing'::text, false, null::numeric), 'case_compare: lo que no existe no es un cero';
  raise notice 'OK  · case_compare: 97 de 97, un código inexistente no pasa y 1.000 € de error se ven sin el impuesto';
end $$;

insert into public.ctx select 'O', (erp.create_case_company('malpais_cosmetica', 'full')->>'company_id')::uuid;
select format('select erp.case_continue(%L, 3)', public.e('O')) from generate_series(1, 4) \gexec
do $$
declare o uuid := public.e('O');
begin
  assert (select count(*) from erp.invoices where company_id = o and document_kind = 'daily_summary') > 300, 'cobro en el acto: hay resúmenes de caja';
  assert (select (status, actual) from erp.integrity_checks(o, 2026) where code = 'invoice_partner') = ('ok'::text, 0::numeric), 'cobro en el acto: sin falsas alarmas: '
    || (select actual || ' ' || detail::text from erp.integrity_checks(o, 2026) where code = 'invoice_partner');
end $$;
reset role;
alter table erp.invoices disable trigger user;
update erp.invoices set total_amount = total_amount + 1 where id = (select i.id from erp.invoices i where i.company_id = (select id from public.ctx where k = 'O') and i.document_kind = 'daily_summary' order by i.invoice_no limit 1);
alter table erp.invoices enable trigger user;
set role authenticated;
do $$ begin
  assert (select (status, actual) from erp.integrity_checks(public.e('O'), 2026) where code = 'invoice_partner') = ('fail'::text, 1::numeric), 'cobro en el acto: 1 € de diferencia sigue fallando';
  raise notice 'OK  · invoice_partner: ninguna falsa alarma en la tienda online, y 1 € de diferencia se ve';
end $$;

-- ---------- 8. Permisos ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare a uuid := (select id from public.ctx where k = 'A'); x text; begin
  assert not exists (select 1 from erp.form_349_at(a, '2026-01-01', '2026-02-28')) and not exists (select 1 from erp.form_349_ops(a))
     and coalesce((erp.result_breakdown(a, 2026)->>'total')::numeric, 0) = 0, 'otra persona no ve nada';
  foreach x in array array['form_349_at(uuid, date, date)', 'form_349_periods(uuid, integer)', 'form_349_ops(uuid)', 'result_breakdown(uuid, integer, date, boolean)', 'invoice_advance_for(jsonb)'] loop
    assert not has_function_privilege('anon', 'erp.' || x, 'execute'), 'sin sesión, nada: ' || x;
  end loop;
end $$;

\echo '✔ FASE 145 OK · operaciones con la Unión Europea y los tres arreglos de la 19A'
