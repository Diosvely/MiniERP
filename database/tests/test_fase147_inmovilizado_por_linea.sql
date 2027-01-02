-- =====================================================================
-- PRUEBAS FASE 147 · Cada bien con su línea de factura, leasing con impuesto no deducible y anticipos del 100 % (plan PYMES)
-- (migración 0165 · v1.21.10 · ADR 0141 · auditoría 07)
-- ---------------------------------------------------------------------
-- Las cifras salen de la norma y de cuentas hechas a mano, no del código:
--   1. leasing: 900 de principal y 100 de intereses con IVA 21 % y prorrata 60 %: deuda 900, interés 100, 472 126, 631 84, acreedor 1.210;
--   2. abono de 1.200 antes de usar una máquina de 12.000: 180 al mes y 10.800 al final; tope de la reversión con otra vida útil: 1.920;
--   3. una factura con dos bienes: el abono baja el suyo, y la venta conjunta se reparte por líneas;
--   4. anticipo del 100 %: la factura final suma cero y el coste (10.840) y la deducción (1.260) salen una vez.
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
-- lo que dice el almacén (y el coste de un activo) de cada línea
grant execute on all functions in schema public to authenticated;
set role authenticated;

reset role;
create or replace function public.asi(i uuid) returns text language sql security definer as $$ select string_agg(g.account_no||case when l.debit>0 then ' D '||l.debit else ' H '||l.credit end,' | ' order by l.line_no) from erp.invoices x join erp.journal_lines l on l.entry_id=x.entry_id join erp.gl_accounts g on g.id=l.gl_account_id where x.id=i $$;
create or replace function public.ficha(n text, cta text, coste numeric, adq date, ini date, vida int, fac uuid default null, res numeric default 0) returns uuid language sql as $$ select asset_id from erp.create_fixed_asset(jsonb_build_object('company_id',v('e'),'name',n,'asset_account_no',cta,'cost',coste,'acquisition_date',adq,'start_date',ini,'useful_life_months',vida,'invoice_id',fac,'residual_value',res)) $$;
create or replace function public.emp(n text, p numeric default null, i text default 'VAT') returns void language plpgsql as $$ declare y int; begin perform nueva(n,i,p); perform erp.create_posting_account(v('e'),a,a) from unnest(array['21300001','23900001','62800001']) a;
 for y in 2027..2031 loop begin perform erp.create_fiscal_year(v('e'),y); exception when others then null; end; end loop; 
 for y in 2027..2028 loop if p is not null then perform erp.set_pro_rata(v('e'),i,y,p); end if; end loop; end $$;
create or replace function public.leas(pr text) returns uuid language sql as $$ select (erp.loan_create(pr::jsonb||jsonb_build_object('company_id',v('e'),'kind','leasing','lender','Leasing (ficticio)','useful_life_months',60))->>'loan_id')::uuid $$;
create or replace function public.cuota(l uuid, doc text, c text default 'VAT21') returns uuid language sql as $$ select (erp.loan_instalment_invoice(jsonb_build_object('loan_id',l,'partner_id',v('a'),'external_document_no',doc,'tax_code',c))->>'invoice_id')::uuid $$;
grant execute on all functions in schema public to authenticated;
set role authenticated;

-- ---------- 1. Leasing: el impuesto no deducible es gasto, no menos deuda ----------
do $$
declare z record; l uuid; f uuid; i int; q text; nd numeric := 0;
begin
  for z in select * from (values ('VAT', 'VAT21', 21, 60, 126, 84, 1210), ('VAT', 'VAT21', 21, 100, 210, 0, 1210), ('VAT', 'VAT21', 21, 0, 0, 210, 1210), ('IGIC', 'IGIC7', 7, 60, 42, 28, 1070))
           x(imp, cod, tipo, pct, ded, nd, total) loop
    perform public.emp('Leasing ' || z.pct, z.pct, z.imp);
    perform public.pon('a', (select partner_id from erp.create_partner(public.v('e'), 'creditor', 'Leasing (ficticio)', 'B12345674')));
    l := public.leas('{"description":"Máquina","start_date":"2026-01-01","periods":10,"fair_value":10000,"instalment":1000,"purchase_option":584.01,"rate":12,"rate_basis":"contract"}');
    f := public.cuota(l, 'L1', z.cod);
    assert public.saldo('524') + public.saldo('174') = -9100 and public.saldo('662') = 100 and public.saldo('472') = z.ded and public.saldo('631') = z.nd and public.saldo('410') = -z.total,
      z.imp || ' ' || z.pct || ': ' || public.asi(f);
    -- deshacer la cuota lo deja todo como estaba
    perform erp.loan_cancel(l);
    assert public.saldo('524') = -10000 and public.saldo('631') = 0 and public.saldo('472') = 0, 'cuota deshecha: ' || public.saldo('631');
    for i in 1..10 loop f := public.cuota(l, 'M' || i, z.cod); end loop;
    assert public.saldo('524') = 0 and public.saldo('174') = 0, 'la deuda acaba en cero, y queda ' || public.saldo('524');
    assert abs(public.saldo('631') - round(10584.01 * z.tipo / 100 * (100 - z.pct) / 100, 2)) <= 0.05, 'gasto total ' || public.saldo('631');
    assert (select cost from erp.fixed_assets where company_id = public.v('e')) = 10000, 'el coste del bien no cambia';
    assert (select status from erp.run_audit_checks(public.v('e'), 2026) where code = 'financing_ledger') = 'ok', 'financiación cuadrada';
  end loop;
  -- con deuda a largo y con intereses ya devengados al cierre: 524 o 174 bajan solo el principal
  perform public.emp('Leasing largo', 60);
  perform public.pon('a', (select partner_id from erp.create_partner(public.v('e'), 'creditor', 'Leasing (ficticio)', 'B12345674')));
  l := public.leas('{"description":"Nave","start_date":"2026-01-15","first_due_date":"2027-01-14","frequency":1,"periods":3,"fair_value":10000,"instalment":4000}');
  perform erp.loan_year_end(public.v('e'), '2026-12-31');
  assert public.saldo('527') < 0 and public.saldo('174') < 0, 'hay intereses devengados y deuda a largo';
  f := public.cuota(l, 'N1');
  assert public.saldo('527', '2026-01-01', '2027-12-31') = 0 and public.saldo('631', '2026-01-01', '2027-12-31') = 336, 'IVA 840 al 60 %: 336 de gasto · ' || public.asi(f);
  assert public.saldo('524', '2026-01-01', '2027-12-31') + public.saldo('174', '2026-01-01', '2027-12-31') = -(select balance from erp.loan_schedule where loan_id = l and n = 1), 'la deuda es la del cuadro';
  -- la segunda, ya reclasificada, sale de la deuda a corto
  -- v1.21.12: antes de la cuota de 2028 va el ajuste de 2027
  perform erp.loan_year_end(public.v('e'), '2027-12-31');
  f := public.cuota(l, 'N2');
  assert public.asi(f) not like '%174%' and public.saldo('524', '2026-01-01', '2028-12-31') + public.saldo('174', '2026-01-01', '2028-12-31') = -(select balance from erp.loan_schedule where loan_id = l and n = 2), 'y también la segunda · ' || public.asi(f);
  raise notice 'OK 1 · leasing con impuesto no deducible';
end $$;

-- Una cuota registrada antes de esta versión (todo el impuesto a la deuda): el auditor la ve y al deshacerla vuelve a su sitio
do $$
declare l uuid; f uuid;
begin
  perform public.emp('Leasing de antes', 60);
  perform public.pon('a', (select partner_id from erp.create_partner(public.v('e'), 'creditor', 'Leasing (ficticio)', 'B12345674')));
  l := public.leas('{"description":"Máquina","start_date":"2026-01-01","periods":10,"fair_value":10000,"instalment":1000,"purchase_option":584.01,"rate":12,"rate_basis":"contract"}');
  f := public.cuota(l, 'L1');
  perform public.pon('f', f); perform public.pon('l', l);
end $$;
reset role;
set session_replication_role = replica;
update erp.journal_lines x set gl_account_id = (select id from erp.gl_accounts where company_id = public.v('e') and account_no = '52400001')
where x.entry_id = (select entry_id from erp.invoices where id = public.v('f')) and x.gl_account_id = (select id from erp.gl_accounts where company_id = public.v('e') and account_no = '63100001');
set session_replication_role = origin;
set role authenticated;
do $$ begin
  assert (select status || ' ' || abs(difference) from erp.run_audit_checks(public.v('e'), 2026) where code = 'financing_ledger') like '%84.00', 'el auditor ve los 84';
  perform erp.loan_cancel(public.v('l'));
  assert public.saldo('524') = -10000 and public.saldo('631') = 0, 'deshecha: ' || public.saldo('524');
end $$;

-- ---------- 2. Abono antes de la puesta en uso, y tope de la reversión ----------
do $$
declare z record; f uuid; a uuid; d date; r record;
begin
  for z in select * from (values ('antes', array['2026-02-15']::date[], 1200), ('dos', array['2026-01-20', '2026-02-15']::date[], 600), ('el mismo día', array['2026-03-01']::date[], 1200)) x(k, dias, imp) loop
    perform public.emp('Abono ' || z.k);
    f := public.compra('M1', '2026-01-01', jsonb_build_array(public.linea('21300001', 12000, null, 'VAT21')));
    a := public.ficha('Máquina', '21300001', 12000, '2026-01-01', '2026-03-01', 60, f);
    foreach d in array z.dias loop perform public.rect(f, d, jsonb_build_array(public.linea('21300001', z.imp, null, 'VAT21')), 'R' || d); end loop;
    assert erp.asset_cost_at(a, '2026-01-10') = 12000 and erp.asset_cost_at(a, '2026-03-31') = 10800, z.k || ': coste';
    assert erp.asset_depr_at(a, '2026-02-28') = 0 and erp.asset_depr_at(a, '2026-03-31') = 180 and erp.asset_depr_at(a, '2031-02-28') = 10800, z.k || ': ' || erp.asset_depr_at(a, '2026-03-31');
    perform erp.post_depreciation(public.v('e'), '2026-03-31');
    assert public.saldo('281') = -180 and erp.asset_net_value_at(a, '2026-03-31') = 10620, 'en libros';
  end loop;
  -- después de empezar no es retroactivo: marzo sigue en 200 y acaba en 10.800
  perform public.emp('Abono después');
  f := public.compra('M1', '2026-01-01', jsonb_build_array(public.linea('21300001', 12000, null, 'VAT21')));
  a := public.ficha('Máquina', '21300001', 12000, '2026-01-01', '2026-03-01', 60, f);
  perform erp.post_depreciation(public.v('e'), '2026-03-31');
  perform public.rect(f, '2026-03-31', jsonb_build_array(public.linea('21300001', 1200, null, 'VAT21')));
  assert erp.asset_depr_at(a, '2026-03-31') = 200 and erp.asset_depr_at(a, '2026-04-30') = round(200 + 10600 / 59.0, 2) and erp.asset_depr_at(a, '2031-02-28') = 10800, 'después: ' || erp.asset_depr_at(a, '2026-04-30');

  -- deterioro y cambio de vida útil a la vez: sin deterioro valdría 9.600 - 1.920 = 7.680, así que se revierte 1.920 como mucho
  perform public.emp('Tope');
  a := public.ficha('Máquina', '21300001', 12000, '2026-01-01', '2026-01-01', 60);
  perform erp.post_depreciation(public.v('e'), '2026-12-31');
  perform erp.impair_asset(jsonb_build_object('asset_id', a, 'impairment_date', '2026-12-31', 'recoverable_value', 7200));
  perform erp.estimate_change(jsonb_build_object('asset_id', a, 'date', '2027-01-01', 'new_life_months', 72, 'reason', 'Se usa menos de lo previsto'));
  perform erp.post_depreciation(public.v('e'), '2027-12-31');
  select * into r from erp.reverse_asset_impairment(jsonb_build_object('asset_id', a, 'reversal_date', '2027-12-31', 'recoverable_value', 9000));
  assert r.amount = 1920 and r.net_book_value = 7680 and r.capped, 'tope con otra vida: ' || r.amount;
  -- y sin cambiar nada, el de siempre: 1.800 y 7.200
  perform public.emp('Tope simple');
  a := public.ficha('Máquina', '21300001', 12000, '2026-01-01', '2026-01-01', 60);
  perform erp.post_depreciation(public.v('e'), '2026-12-31');
  perform erp.impair_asset(jsonb_build_object('asset_id', a, 'impairment_date', '2026-12-31', 'recoverable_value', 7200));
  perform erp.post_depreciation(public.v('e'), '2027-12-31');
  select * into r from erp.reverse_asset_impairment(jsonb_build_object('asset_id', a, 'reversal_date', '2027-12-31', 'recoverable_value', 9000));
  assert r.amount = 1800 and r.net_book_value = 7200, 'tope simple: ' || r.amount;
  raise notice 'OK 2 · abonos y tope de la reversión';
end $$;

-- ---------- 3. Cada bien con su línea ----------
reset role;
create or replace function public.ficha_linea(n text, coste numeric, fac uuid, linea int) returns uuid language sql as $$ select asset_id from erp.create_fixed_asset(jsonb_build_object('company_id', public.v('e'), 'name', n,
  'asset_account_no', '21300001', 'cost', coste, 'acquisition_date', '2026-01-01', 'start_date', '2026-01-01', 'useful_life_months', 60, 'invoice_id', fac, 'invoice_line_no', linea)) $$;
create or replace function public.coste(a uuid) returns numeric language sql as $$ select cost from erp.fixed_assets where id = a $$;
grant execute on all functions in schema public to authenticated;
set role authenticated;
do $$
declare z int; f uuid; g uuid; a uuid; b uuid; r record; dos jsonb := jsonb_build_array(public.linea('21300001', 6000, null, 'VAT21'), public.linea('21300001', 4000, null, 'VAT21')); ab jsonb := public.linea('21300001', 600, null, 'VAT21');
begin
  -- el abono baja el bien B, se dé de alta antes o después
  for z in 1..2 loop
    perform public.emp('Dos bienes ' || z);
    f := public.compra('D1', '2026-01-01', dos);
    if z = 1 then a := public.ficha_linea('A', 6000, f, 1); b := public.ficha_linea('B', 4000, f, 2); else b := public.ficha_linea('B', 4000, f, 2); a := public.ficha_linea('A', 6000, f, 1); end if;
    perform public.rechaza(format('select public.rect(%L, ''2026-01-15'', %L)', f, jsonb_build_array(ab)), 'choose which one');
    perform public.rechaza(format('select public.rect(%L, ''2026-01-15'', %L)', f, jsonb_build_array(ab || '{"corrected_line_no": 7}')), 'has no line 7');
    perform public.rect(f, '2026-01-15', jsonb_build_array(ab || '{"corrected_line_no": 2}'), 'R1');
    assert public.coste(a) = 6000 and public.coste(b) = 3400, 'por la línea: ' || public.coste(a) || ' y ' || public.coste(b);
    perform public.rect(f, '2026-01-16', jsonb_build_array(ab || jsonb_build_object('credited_asset', a)), 'R2');
    assert public.coste(a) = 5400 and public.coste(b) = 3400, 'por el bien';
    assert public.saldo('213') = 8800, 'y cuadra con el mayor';
  end loop;
  -- solo A tiene ficha: el abono de B no la toca
  perform public.emp('Solo A');
  f := public.compra('D1', '2026-01-01', dos); a := public.ficha_linea('A', 6000, f, 1);
  perform public.rect(f, '2026-01-15', jsonb_build_array(ab || '{"corrected_line_no": 2}'));
  assert public.coste(a) = 6000, 'A no cambia';
  assert (select string_agg(line_no || ':' || coalesce(asset_name, '-'), ' ') from erp.credit_asset_options(f)) = '1:A 2:-', 'lo que ofrece la pantalla';
  -- dos unidades en una misma línea: hay que decir cuál
  perform public.emp('Dos unidades');
  f := public.compra('D1', '2026-01-01', jsonb_build_array(public.linea('21300001', 10000, null, 'VAT21')));
  a := public.ficha('Una', '21300001', 5000, '2026-01-01', '2026-01-01', 60, f); b := public.ficha('Otra', '21300001', 5000, '2026-01-01', '2026-01-01', 60, f);
  perform public.rechaza(format('select public.rect(%L, ''2026-01-15'', %L)', f, jsonb_build_array(ab)), 'choose which one');
  perform public.rect(f, '2026-01-15', jsonb_build_array(ab || jsonb_build_object('credited_asset', b)));
  assert public.coste(a) = 5000 and public.coste(b) = 4400, 'la elegida';
  perform public.rechaza(format('select public.ficha(''X'', ''21700001'', 100, ''2026-01-01'', ''2026-01-01'', 60, %L)', f), 'has no line on account');

  -- venta conjunta: A por 5.000 y B por 3.500, con un año amortizado (4.800 y 3.200 de valor neto)
  perform public.emp('Venta conjunta');
  f := public.compra('D1', '2026-01-01', dos); a := public.ficha_linea('A', 6000, f, 1); b := public.ficha_linea('B', 4000, f, 2);
  perform erp.post_depreciation(public.v('e'), '2026-12-31');
  g := public.venta('2026-12-31', '2026-12-31', jsonb_build_array(public.linea('21300001', 5000, null, 'VAT21'), public.linea('21300001', 3500, null, 'VAT21')));
  perform public.rechaza(format('select erp.dispose_asset(%L)', jsonb_build_object('asset_id', a, 'disposal_date', '2026-12-31', 'invoice_id', g)), 'choose the line');
  select * into r from erp.dispose_asset(jsonb_build_object('asset_id', a, 'disposal_date', '2026-12-31', 'invoice_id', g, 'invoice_line_no', 1));
  assert r.result = 200, 'A gana 200 y sale ' || r.result;
  perform public.rechaza(format('select erp.dispose_asset(%L)', jsonb_build_object('asset_id', b, 'disposal_date', '2026-12-31', 'invoice_id', g, 'invoice_line_no', 1)), 'already used');
  select * into r from erp.dispose_asset(jsonb_build_object('asset_id', b, 'disposal_date', '2026-12-31', 'invoice_id', g, 'invoice_line_no', 2));
  assert r.result = 300 and public.saldo('213') = 0 and public.saldo('771') = -500, 'B gana 300 y la cuenta queda a cero';
  -- la factura de un bien ya vendido no se abona por detrás
  perform public.rechaza(format('select public.rect(%L, ''2027-02-01'', %L)', g, jsonb_build_array(public.linea('21300001', 5000, null, 'VAT21') || '{"corrected_line_no": 1}')), 'undo the disposal');
  perform erp.cancel_disposal(a);
  perform public.rect(g, '2026-12-31', jsonb_build_array(public.linea('21300001', 1000, null, 'VAT21') || '{"corrected_line_no": 1}'));
  select * into r from erp.dispose_asset(jsonb_build_object('asset_id', a, 'disposal_date', '2026-12-31', 'invoice_id', g, 'invoice_line_no', 1));
  assert r.result = -800 and public.saldo('213') = 0, 'el precio, menos lo abonado: ' || r.result;

  -- la venta y la baja, en el mismo ejercicio
  perform public.emp('Años');
  f := public.compra('D1', '2026-01-01', jsonb_build_array(public.linea('21300001', 6000, null, 'VAT21'))); a := public.ficha_linea('A', 6000, f, null);
  perform erp.post_depreciation(public.v('e'), '2026-12-31');
  g := public.venta('2027-01-10', '2027-01-10', jsonb_build_array(public.linea('21300001', 5000, null, 'VAT21')));
  perform public.rechaza(format('select erp.dispose_asset(%L)', jsonb_build_object('asset_id', a, 'disposal_date', '2026-12-31', 'invoice_id', g)), 'another fiscal year');
  perform public.rect(g, '2027-01-11', jsonb_build_array(public.linea('21300001', 5000, null, 'VAT21')));
  perform public.rechaza(format('select erp.dispose_asset(%L)', jsonb_build_object('asset_id', a, 'disposal_date', '2027-01-11', 'invoice_id', g)), 'fully credited');
  -- facturada en enero, pero vendida y contabilizada el 31 de diciembre
  g := public.venta('2027-01-12', '2026-12-31', jsonb_build_array(public.linea('21300001', 5000, null, 'VAT21')));
  select * into r from erp.dispose_asset(jsonb_build_object('asset_id', a, 'disposal_date', '2026-12-31', 'invoice_id', g));
  assert r.result = 200 and public.saldo('213') = 0, 'la 213 de 2026 queda a cero';
  raise notice 'OK 3 · cada bien con su línea';
end $$;

-- ---------- 4. Anticipo del 100 % ----------
do $$
declare z record; f uuid; g uuid; k uuid;
begin
  for z in select * from (values ('VAT', 'VAT21', 1260, 840), ('IGIC', 'IGIC7', 420, 280)) x(imp, cod, ded, nd) loop
    perform public.emp('Anticipo ' || z.imp, 60, z.imp);
    f := public.compra('ANT', '2026-01-10', jsonb_build_array(public.linea('23900001', 10000, null, z.cod)), '{"is_advance": true}');
    g := public.compra('FIN', '2026-02-10', jsonb_build_array(public.linea('21300001', 10000, null, z.cod), public.linea('23900001', 10000, f, z.cod)));
    assert public.saldo('239') = 0 and public.saldo('213') = 10000 + z.nd and public.saldo('472') = z.ded, z.imp || ': ' || public.asi(g);
    assert (select nondeductible from erp.v_invoice_line_costs where invoice_id = g and line_no = 1) = z.nd, 'el coste que propone la ficha';
    assert (select total_amount from erp.invoices where id = g) = 0 and erp.invoice_pending(g) = 0, 'nada que pagar';
    assert (select status from erp.open_items(public.v('e'), '2026-12-31') o where o.invoice_id = g) = 'paid', 'consta pagada';
    -- y en ventas: el ingreso sale de la 438
    f := public.venta('2026-01-10', '2026-01-10', jsonb_build_array(public.linea('43800001', 1000, null, z.cod)), '{"is_advance": true}');
    g := public.venta('2026-02-10', '2026-02-10', jsonb_build_array(public.linea('70500001', 1000, null, z.cod), public.linea('43800001', 1000, f, z.cod)));
    assert public.saldo('438') = 0 and public.saldo('705') = -1000, 'venta: ' || public.asi(g);
    k := public.rect(g, '2026-03-01', jsonb_build_array(public.linea('70500001', 1000, null, z.cod), public.linea('43800001', 1000, f, z.cod)));
    assert public.saldo('438') = -1000 and public.saldo('705') = 0, 'y su rectificativa lo devuelve: ' || public.asi(k);
    assert (select count(*) from erp.run_audit_checks(public.v('e'), 2026) c where c.code in ('advances_ledger', 'partners', 'vat_input', 'vat_output', 'financing_ledger', 'anomalies') and c.status <> 'ok') = 0, 'el auditor no ve nada';
  end loop;
  perform public.rechaza(format('select public.venta(''2026-02-10'', ''2026-02-10'', %L)', jsonb_build_array(public.linea('70500001', 1000), public.linea('43800001', 1000))), 'not valid');
  raise notice 'OK 4 · anticipos del 100 %%';
end $$;
reset role;
\echo 'FASE 147 OK'
