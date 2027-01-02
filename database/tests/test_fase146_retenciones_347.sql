-- =====================================================================
-- PRUEBAS FASE 146 · Retenciones en su trimestre y 347 por persona (migración 0164, ADR 0140)
-- ---------------------------------------------------------------------
-- Calculado a mano desde la norma, no desde el código:
--  RD 439/2007 (RIRPF), arts. 78.1 y 108 · RD 634/2015 (RIS), art. 65.1 · RD 1065/2007 (RGAT), art. 33
--   A. Profesional, 1.000 € el 25 de marzo, retención del 15 %, 150 €; a pagar, 1.000 + 210 − 150 = 1.060
--      sin pagar: nada · pagada el 10 de abril: 150 en el 2T · mitad y mitad: 75 y 75 · en tercios: suma 150 exactos
--   B. Del 28-12-2026, pagada el 05-01-2027: 1T de 2027. Un pago anulado no cuenta. Un pagaré, cuando se atiende
--   C. Abono de 100 antes de pagar: base 900, retención 135. El mismo perceptor al 15 % y al 7 % es uno
--   D. Alquiler de 1.000 con factura del 31 de marzo y pago el 10 de abril: persona, 190 en el 2T; sociedad, 190 en el 1T
--   E. Nómina de marzo pagada el 5 de abril: 2T, con quien no tiene retención
--   F. 347: dos fichas con el mismo NIF y 1.800 + 21 % en cada una = 4.356. Servicio de fuera de la UE, 4.000, dentro; mercancía, fuera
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
create or replace function public.paga(f uuid, d date, n numeric) returns uuid language sql as $$
  select payment_id from erp.post_payment((select jsonb_build_object('company_id', i.company_id, 'payment_type', 'payment', 'partner_id', i.partner_id, 'payment_date', d, 'cash_account_no', '57200001',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount', n))) from erp.invoices i where i.id = f)) $$;
-- base/retención de un modelo, trimestre a trimestre
create or replace function public.m(e uuid, a int, f text) returns text language sql as $$
  select string_agg(coalesce((select (sum(s.base)::numeric(12,2)) || '/' || sum(s.amount)::numeric(12,2) from erp.withholding_summary(e, a, q) s where s.side = 'withheld' and s.form = f), '0'), ' ' order by q) from generate_series(1, 4) q $$;
create or replace function public.nueva(n text, t text default 'mainland') returns uuid language plpgsql as $$
declare e uuid; x record;
begin
  insert into erp.companies (name, industry, tax_territory, legal_form, control_mode, created_by) values (n || ', S. L. (ficticia)', 'retail', t, 'sl', 'guided', auth.uid()) returning id into e;
  perform erp.create_fiscal_year(e, 2026); perform erp.create_fiscal_year(e, 2027); perform erp.setup_taxes(e);
  for x in select * from (values ('57200001', 'Banco'), ('60000001', 'Compras de mercaderías'), ('62100001', 'Arrendamientos'), ('62300001', 'Servicios de profesionales'), ('64000001', 'Sueldos'), ('70000001', 'Ventas de mercaderías'), ('70500001', 'Prestaciones de servicios')) v(a, b) loop
    if not exists (select 1 from erp.gl_accounts g where g.company_id = e and g.account_no = x.a) then perform erp.create_posting_account(e, x.a, x.b); end if;
  end loop;
  insert into public.ctx select n || '/prof', partner_id from erp.create_partner(e, 'creditor', 'Abogada Ficticia', '12345678Z');
  return e;
end $$;
create or replace function public.prof(e uuid, n text, d date, base numeric default 1000, cod text default 'IRPF15') returns uuid language sql as $$
  select public.f(e, 'purchase', public.e(n || '/prof'), d, jsonb_build_array(jsonb_build_object('account_no', '62300001', 'amount', base, 'tax_code', 'VAT21')), jsonb_build_object('withholding_code', cod)) $$;
create or replace function public.m347(e uuid) returns text language sql as $$ select coalesce(string_agg(f.op_key || ' ' || f.partner_name || ' ' || f.total, ', ' order by f.op_key, f.partner_name), '') from erp.form_347(e, 2026) f $$;
grant execute on all functions in schema public to authenticated;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

\echo 'A. El profesional que cobra en abril'
do $$ declare e uuid; f uuid; r jsonb; begin
  e := public.nueva('A'); insert into public.ctx values ('A', e); f := public.prof(e, 'A', '2026-03-25');
  assert public.m(e, 2026, '111') = '0 0 0 0', 'sin pagar: ' || public.m(e, 2026, '111');
  assert (select string_agg(w.form || ' ' || w.base || ' ' || w.amount, ',') from erp.withholding_waiting(e, '2026-03-31') w) = '111 1000.00 150.00', 'retenido y sin pagar';
  r := erp.chat_tool(e, 2026, 'impuestos', '{"fecha":"2026-06-30"}');
  assert (r->>'deuda_total')::numeric = 0 and not r ? 'fuera_de_plazo' and (r#>>'{retenido_sin_pagar,total}')::numeric = 150 and r->>'en_una_frase' !~ 'plazo acabó', 'Lopi: ' || (r->>'en_una_frase');
  -- la previsión tampoco la da por vencida: el ingreso, en el plazo del trimestre en que se prevé pagar
  assert (select string_agg(x.flow_date || ' ' || x.amount, ',') from erp.cash_forecast(e, '2026-06-01') x where x.line = 'withholdings') = '2026-07-20 -150.00', (select string_agg(x.flow_date || ' ' || x.amount, ',') from erp.cash_forecast(e, '2026-06-01') x where x.line = 'withholdings');
  perform public.paga(f, '2026-04-10', 1060);
  assert public.m(e, 2026, '111') = '0 1000.00/150.00 0 0', 'pagada en abril: ' || public.m(e, 2026, '111');
  assert not exists (select 1 from erp.withholding_waiting(e, '2026-04-10')) and (select sum(w.amount) from erp.withholding_waiting(e, '2026-04-09') w) = 150, 'el puente, a cada fecha';
  r := erp.chat_tool(e, 2026, 'impuestos', '{"fecha":"2026-06-30"}');
  assert (r->>'deuda_total')::numeric = 150 and r#>>'{filas,0,periodo}' = '2T 2026' and r#>>'{filas,0,ultimo_dia}' = '2026-07-20' and not r ? 'retenido_sin_pagar', r::text;
  -- el asiento no cambia: la 4751, en marzo
  assert (select sum(l.credit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id join erp.journal_entries j on j.id = l.entry_id where j.company_id = e and g.account_no like '4751%' and j.posting_date = '2026-03-25') = 150, 'la 4751';
  e := public.nueva('A2'); f := public.prof(e, 'A2', '2026-03-25'); perform public.paga(f, '2026-03-31', 530); perform public.paga(f, '2026-04-10', 530);
  assert public.m(e, 2026, '111') = '500.00/75.00 500.00/75.00 0 0', 'mitad y mitad: ' || public.m(e, 2026, '111');
  e := public.nueva('AT'); f := public.prof(e, 'AT', '2026-03-25'); perform public.paga(f, '2026-03-31', 353.33); perform public.paga(f, '2026-04-10', 353.33); perform public.paga(f, '2026-07-10', 353.34);
  assert (select sum(x.base) || '/' || sum(x.amount) from erp.withholding_events(e) x) = '1000.00/150.00', 'en tercios no se pierde un céntimo';
end $$;

\echo 'B. De un año a otro, pago anulado y pagaré'
do $$ declare e uuid; f uuid; p uuid; b uuid; begin
  e := public.nueva('B'); f := public.prof(e, 'B', '2026-12-28'); p := public.paga(f, '2027-01-05', 1060);
  assert public.m(e, 2026, '111') = '0 0 0 0' and public.m(e, 2027, '111') = '1000.00/150.00 0 0 0', 'diciembre y enero';
  perform erp.cancel_payment(p, '2027-01-08', 'Error');
  assert public.m(e, 2027, '111') = '0 0 0 0', 'un pago anulado no cuenta';
  e := public.nueva('B2'); f := public.prof(e, 'B2', '2026-03-10');
  select bill_id into b from erp.create_bill(jsonb_build_object('company_id', e, 'direction', 'payable', 'instrument', 'promissory', 'bill_no', 'P-1', 'partner_id', public.e('B2/prof'), 'issue_date', '2026-03-20', 'due_date', '2026-05-15',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount', 1060))));
  assert public.m(e, 2026, '111') = '0 0 0 0', 'firmar un pagaré no es pagar';
  perform erp.settle_bill(b, '2026-05-15', '57200001');
  assert public.m(e, 2026, '111') = '0 1000.00/150.00 0 0', 'el pagaré, al atenderlo: ' || public.m(e, 2026, '111');
end $$;

\echo 'C. Rectificativa y perceptores'
do $$ declare e uuid; f uuid; g uuid; begin
  e := public.nueva('C'); f := public.prof(e, 'C', '2026-02-10');
  perform public.f(e, 'purchase', public.e('C/prof'), '2026-02-20', '[{"account_no":"62300001","amount":100,"tax_code":"VAT21"}]', public.abono(f) || '{"withholding_code":"IRPF15"}');
  perform public.paga(f, '2026-04-10', 954);
  assert public.m(e, 2026, '111') = '0 900.00/135.00 0 0', 'abono antes de pagar: ' || public.m(e, 2026, '111');
  g := public.prof(e, 'C', '2026-05-10', 1000, 'IRPF7'); perform public.paga(g, '2026-05-20', 1140);
  assert (select count(*) from erp.withholding_summary(e, 2026, 2)) = 2 and (select count(distinct d.recipient_key) from erp.withholding_detail(e, 2026, 2) d) = 1, 'dos tipos, un perceptor';
end $$;

\echo 'D. Alquileres, resumen anual y el modelo de la cuenta'
do $$ declare e uuid; per uuid; soc uuid; f uuid; r jsonb; l jsonb := '[{"account_no":"62100001","amount":1000,"tax_code":"VAT21"}]'; begin
  e := public.nueva('D'); insert into public.ctx values ('D', e);
  select partner_id into per from erp.create_partner(e, 'creditor', 'Casera Ficticia', '00000000T'); select partner_id into soc from erp.create_partner(e, 'creditor', 'Locales Ficticios SL', 'B12345674');
  f := public.f(e, 'purchase', soc, '2026-03-31', l, '{"withholding_code":"IRPF19"}'); perform public.paga(f, '2026-04-10', 1020);
  assert public.m(e, 2026, '115') = '1000.00/190.00 0 0 0', 'la sociedad, con la factura: ' || public.m(e, 2026, '115');
  f := public.f(e, 'purchase', per, '2026-03-31', l, '{"withholding_code":"IRPF19"}');
  assert public.m(e, 2026, '115') = '1000.00/190.00 0 0 0', 'la persona, sin pagar, no cuenta';
  perform public.paga(f, '2026-04-10', 1020);
  assert public.m(e, 2026, '115') = '1000.00/190.00 1000.00/190.00 0 0', 'la persona, al pagarle';
  f := public.prof(e, 'D', '2026-05-01'); perform public.paga(f, '2026-05-02', 1060);
  assert (select string_agg(a.form || ' ' || a.recipient || ' ' || a.tax_id || ' ' || a.q1::int || '/' || a.q2::int || ' ' || a.amount, ', ' order by a.form, a.recipient) from erp.withholding_annual(e, 2026) a)
       = '180 Casera Ficticia 00000000T 0/190 190.00, 180 Locales Ficticios SL B12345674 190/0 190.00, 190 Abogada Ficticia 12345678Z 0/150 150.00', (select string_agg(a::text, ' ') from erp.withholding_annual(e, 2026) a);
  -- el modelo sale de la configuración, aunque la cuenta cambie de nombre
  update erp.gl_accounts set name = 'Retenciones de alquileres' where company_id = e and account_no = '47510005';
  r := erp.chat_tool(e, 2026, 'impuestos', '{"fecha":"2026-04-15"}');
  assert (select string_agg(distinct x->>'modelo', ',') from jsonb_array_elements(r->'filas') x) = '115', r->>'filas';
  -- si no se sabe qué es quien alquila, se avisa
  update erp.business_partners set legal_form = null, vat_registration_no = null where id = soc;
  assert (select bool_or(d.unknown_legal_form) from erp.withholding_detail(e, 2026, 1) d), 'arrendador sin forma jurídica';
end $$;

\echo 'E. La nómina, al pagarla, y las retenciones por asiento'
do $$ declare e uuid; n uuid; v uuid; r jsonb; begin
  e := public.nueva('E');
  perform erp.save_employee(jsonb_build_object('company_id', e, 'name', 'Ana Ficticia', 'hire_date', '2025-03-01', 'monthly_salary', 2000, 'extra_payments', 2, 'irpf_pct', 12));
  perform erp.save_employee(jsonb_build_object('company_id', e, 'name', 'Luis Ficticio', 'hire_date', '2025-03-01', 'monthly_salary', 1000, 'extra_payments', 2, 'irpf_pct', 0));
  select run_id into n from erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-03-01'));
  assert public.m(e, 2026, '111') = '0 0 0 0', 'sin pagar, nada';
  perform erp.pay_payroll(jsonb_build_object('run_id', n, 'what', 'net', 'payment_date', '2026-04-05', 'cash_account_no', '57200001'));
  assert public.m(e, 2026, '111') = '0 3000.00/240.00 0 0' and (select s.recipients from erp.withholding_summary(e, 2026, 2) s) = 2, 'marzo pagado en abril, dos perceptores: ' || public.m(e, 2026, '111');
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description) select e, y.id, '2026-05-31', 'Nómina por asiento' from erp.fiscal_years y where y.company_id = e and y.year = 2026 returning id into v;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) select v, e, x.o, g.id, x.a, x.b from (values (1, '64000001', 500, 0), (2, '47510001', 0, 500)) x(o, c, a, b) join erp.gl_accounts g on g.company_id = e and g.account_no = x.c;
  perform erp.post_entry(v);
  assert (select w.entries || ' ' || w.amount from erp.withholding_manual(e, '2026-04-01', '2026-06-30') w) = '1 500.00' and public.m(e, 2026, '111') = '0 3000.00/240.00 0 0', 'por asiento: se dice, no se inventa el perceptor';
  r := erp.chat_tool(e, 2026, 'impuestos', '{"fecha":"2026-06-30"}');
  assert (r->>'deuda_total')::numeric = 740 and (r#>>'{retenciones_por_asiento,importe}')::numeric = 500 and r#>>'{retenciones_por_asiento,nota}' ~ 'no sabe a quién', r::text;
end $$;

\echo 'F. El 347, por persona'
do $$ declare e uuid; a uuid; b uuid; x uuid; y uuid; s jsonb := '[{"account_no":"62300001","amount":1800,"tax_code":"VAT21"}]'; begin
  e := public.nueva('F');
  select partner_id into a from erp.create_partner(e, 'vendor', 'Dos Fichas SL', 'B12345674'); select partner_id into b from erp.create_partner(e, 'creditor', 'Dos Fichas SL', 'B12345674');
  perform public.f(e, 'purchase', a, '2026-02-01', s); assert public.m347(e) = '', 'una sola no llega';
  perform public.f(e, 'purchase', b, '2026-05-01', s);
  assert public.m347(e) = 'A Dos Fichas SL 4356.00' and (select f.cards = 2 and f.documents = 2 and f.q1 = 2178 and f.q2 = 2178 from erp.form_347(e, 2026) f), 'el mismo NIF, una persona: ' || public.m347(e);
  assert erp.tax_id_key('ES-B12345674') = 'B12345674' and erp.tax_id_key('b 123.456-74') = 'B12345674' and erp.tax_id_key(' ') is null, 'el NIF, escrito de varias formas';
  select partner_id into x from erp.create_partner(e, 'customer', 'Overseas Ficticia Ltd', 'GB123456789', 'non_eu'); select partner_id into y from erp.create_partner(e, 'customer', 'Goods Ficticia Ltd', 'GB987654321', 'non_eu');
  perform public.f(e, 'sale', x, '2026-06-01', '[{"account_no":"70500001","amount":4000,"tax_code":"VAT_NS"}]'); perform public.f(e, 'sale', y, '2026-06-01', '[{"account_no":"70000001","amount":4000,"tax_code":"VAT_EXP"}]');
  assert public.m347(e) = 'A Dos Fichas SL 4356.00, B Overseas Ficticia Ltd 4000.00', 'los servicios de fuera, dentro; la mercancía, fuera: ' || public.m347(e);
  e := public.nueva('G', 'canary_islands');
  select partner_id into a from erp.create_partner(e, 'vendor', 'Península Ficticia SL', 'B12345674', 'mainland'); select partner_id into b from erp.create_partner(e, 'creditor', 'Servicios Ficticios SL', 'B87654323', 'mainland');
  perform public.f(e, 'purchase', a, '2026-02-01', '[{"account_no":"60000001","amount":4000,"tax_code":"IGIC7_ISP"}]'); perform public.f(e, 'purchase', b, '2026-02-01', '[{"account_no":"62300001","amount":4000,"tax_code":"IGIC7_ISP"}]');
  assert public.m347(e) = 'A Servicios Ficticios SL 4000.00' and (select f.reverse_charge = 4000 from erp.form_347(e, 2026) f), 'entre territorios, solo los servicios y marcados: ' || public.m347(e);
  select partner_id into x from erp.create_partner(e, 'customer', 'Clientes varios (ficticios)'); perform public.f(e, 'sale', x, '2026-06-01', '[{"account_no":"70000001","amount":4000,"tax_code":"IGIC7"}]');
  assert (select f.missing_vat_no and f.total = 4280 from erp.form_347(e, 2026) f where f.op_key = 'B'), 'sin NIF, se marca';
end $$;

\echo 'G. El caso del Taller y el permiso'
do $$ begin
  assert (select amount from erp.case_expected where case_key = 'taller_atlantico' and kind = 'withholding' and code = '4.111') = 0, 'la factura de diciembre está sin pagar';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ begin
  assert not exists (select 1 from erp.withholding_events(public.e('D'))) and not exists (select 1 from erp.withholding_annual(public.e('D'), 2026)) and not exists (select 1 from erp.withholding_waiting(public.e('A'), '2026-04-01')), 'otro usuario no ve nada';
end $$;
\echo 'FASE 146 OK'
