-- =====================================================================
-- FASE 148 · v1.21.11 · ABONOS DE PROVEEDOR EN EL ALMACÉN Y CIERRE POR CUENTA (auditoría 08, ADR 0142)
-- ---------------------------------------------------------------------
-- Las cifras salen de la norma, no del código:
--   1 y 2. ICAC 14-4-2015, norma undécima, 5 y 7: una devolución o un rappel baja el valor de las existencias; lo ya gastado, el consumo.
--   3. un vale devuelto entero deja el consumo en cero; el valor nunca baja de cero.
--   4. el mes cuadra cuenta por cuenta y, cerrado, no admite compras; aviso del saldo anterior de la 31.
--   5. PGC, NRV 10.ª, 2: el deterioro de materias primas, solo si el producto se venderá por debajo de su coste.
--   6. las dos compras de Salsas que dejaban sin cierre su mes.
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
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
create or replace function public.alm(p_nombre text, p_metodo text default 'average', p_terr text default 'canary_islands') returns void language plpgsql as $$
declare e uuid; begin
  perform public.empresa(p_nombre, p_terr); e := public.v('e');
  insert into erp.cost_centers (company_id, code, name, kind, sort) values (e, '01', 'Taller', 'production', 1);
  perform erp.create_posting_account(e, a, n) from (values ('60100001','Compras MP'),('60200001','Compras OA'),('60810001','Devol MP'),('60910001','Rappels MP'),('31000001','MP'),('32000001','OA'),('11300001','Reservas')) s(a,n)
    where not exists (select 1 from erp.gl_accounts g where g.company_id=e and g.account_no=a);
  perform erp.save_stock_settings(jsonb_build_object('company_id', e, 'start_date', '2026-01-01', 'year', 2026, 'method', p_metodo));
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'M', 'name', 'Material', 'unit', 'kg', 'stock_account', '310', 'purchase_account', '601'));
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'N', 'name', 'Otro', 'unit', 'kg', 'stock_account', '320', 'purchase_account', '602'));
end $$;
create or replace function public.cm(p_doc text, p_f date, p_q numeric, p_a numeric, p_mat text default 'M', p_tipo text default 'IGIC0', p_ant uuid default null) returns uuid language sql as $$
  select public.compra(p_doc, p_f, jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('account_no', case p_mat when 'M' then '60100001' else '60200001' end, 'amount', p_a, 'tax_code', p_tipo, 'material', p_mat, 'quantity', p_q)))) $$;
create or replace function public.mv(p_k text, p_f date, p_q numeric, p_de uuid default null, p_mat text default 'M') returns uuid language sql as $$
  select (erp.stock_post_move(jsonb_strip_nulls(jsonb_build_object('company_id', public.v('e'), 'material', p_mat, 'kind', p_k, 'date', p_f, 'qty', p_q, 'center', '01', 'return_of', p_de)))->>'id')::uuid $$;
create or replace function public.asiento(p_f date, p_l jsonb) returns uuid language plpgsql as $$
declare j uuid; begin
  insert into erp.journal_entries(company_id, fiscal_year_id, posting_date, description) select public.v('e'), id, p_f, 'Manual' from erp.fiscal_years where company_id=public.v('e') returning id into j;
  insert into erp.journal_lines(entry_id, company_id, line_no, gl_account_id, debit, credit) select j, public.v('e'), x.n, g.id, (x.l->>1)::numeric, (x.l->>2)::numeric from jsonb_array_elements(p_l) with ordinality x(l,n) join erp.gl_accounts g on g.company_id=public.v('e') and g.account_no=x.l->>0;
  perform erp.post_entry(j); return j; end $$;
create or replace function public.intenta(p text) returns text language plpgsql as $$
declare r text; begin execute p into r; return 'OK '||coalesce(left(r,250),''); exception when others then return 'ERROR: '||left(sqlerrm,260); end $$;
create or replace function public.falla(p_sql text, p_msg text) returns boolean language plpgsql as $$
begin execute p_sql; return false; exception when others then
  if position(p_msg in sqlerrm) = 0 then raise notice 'otro error: %', sqlerrm; end if; return position(p_msg in sqlerrm) > 0; end $$;
-- un abono de la compra p_de: con cantidad es una devolución; sin ella, una rebaja
create or replace function public.ab(p_de text, p_f date, p_cta text, p_a numeric, p_q numeric default null, p_mat text default 'M', p_doc text default null, p_tipo text default 'IGIC0') returns uuid language sql as $$
  select public.rect((select id from erp.invoices where company_id = public.v('e') and external_document_no = p_de), p_f,
    jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('account_no', p_cta, 'amount', p_a, 'tax_code', p_tipo, 'material', p_mat, 'quantity', p_q))), coalesce(p_doc, 'R-' || p_de)) $$;
create or replace function public.m(p_mes int default 1) returns jsonb language sql as $$ select erp.stock_month(public.v('e'), 2026, p_mes) $$;
create or replace function public.n(p jsonb, p_k text) returns numeric language sql as $$ select (p #>> string_to_array(p_k, '.'))::numeric $$;
create or replace function public.val(p_mat text default 'M') returns numeric language sql as $$
  select s.balance_value from erp.stock_moves s join erp.materials m on m.id = s.material_id where s.company_id = public.v('e') and m.code = p_mat order by s.move_date desc, s.seq desc limit 1 $$;
create or replace function public.rec(p_f date, p_q numeric, p_mat text default 'M') returns void language sql as $$
  select erp.stock_count(jsonb_build_object('company_id', public.v('e'), 'material', p_mat, 'date', p_f, 'counted', p_q)) $$;
create or replace function public.aud(p_c text) returns text language sql as $$ select status || ' ' || coalesce(items, 0) from erp.run_audit_checks(public.v('e'), 2026) where code = p_c $$;

-- ---------- 1. Abonos del proveedor (ICAC 14-4-2015, norma undécima, 5 y 7), en los dos métodos ----------
do $$ declare t text; c text; u uuid; s jsonb; begin
  foreach t in array array['average', 'fifo'] loop
    -- rebaja: 100 kg por 1.000, se gastan 40 y rebajan 100: quedan 60 kg por 540 y el consumo neto es 360
    perform public.alm('Rebaja ' || t, t); perform public.cm('1', '2026-01-02', 100, 1000); u := public.mv('issue', '2026-01-05', 40);
    perform public.ab('1', '2026-01-20', '60910001', 100); s := public.m();
    assert public.val() = 540 and public.n(s, 'consumption') - public.n(s, 'spent_credits') = 360 and public.n(s, 'purchases_kardex') = 900, t || ' rebaja: ' || s::text;
    assert (s#>>'{check,balanced}')::boolean and s#>>'{purchases_check,0,account}' = '601' and public.n(s, 'purchases_check.0.financial') = 900, 'la 609 cuenta con la 601';
    -- si el vale vuelve, vuelve ya rebajado: 100 kg por 900 y ningún consumo
    perform public.mv('return', '2026-01-25', 40, u); s := public.m();
    assert public.val() = 900 and public.n(s, 'consumption') = public.n(s, 'spent_credits'), t || ' vuelve rebajado: ' || public.val();
    perform erp.stock_close_month(public.v('e'), 2026, 1);
    assert public.saldo('310') = 900 and public.saldo('611') = -900, '310 con 900';

    -- devolución de 20 de los 100 kg, en la 601, la 608 o la 609
    foreach c in array array['60100001', '60810001', '60910001'] loop
      perform public.alm('Devol ' || t || c, t); perform public.cm('1', '2026-01-02', 100, 1000); perform public.ab('1', '2026-01-20', c, 200, 20);
      perform erp.stock_close_month(public.v('e'), 2026, 1);
      assert public.saldo('310') = 800 and public.saldo('60') + public.saldo('61') = 0, c || ' devolución: 310 con 800 y nada gastado: ' || public.saldo('310');
    end loop;
    -- sin decir el material, no: el almacén se quedaría con 1.000
    perform public.alm('Sin material ' || t, t); perform public.cm('1', '2026-01-02', 100, 1000);
    foreach c in array array['60100001', '60800001', '60810001', '60910001'] loop
      assert public.falla(format('select public.ab(''1'', ''2026-01-20'', %L, 200, null, null)', c), 'choose the material'), c || ' sin material';
    end loop;
    assert public.falla('select public.ab(''1'', ''2026-01-20'', ''60820001'', 200, 20)', 'not') and public.falla('select public.ab(''1'', ''2026-01-20'', ''60800001'', 200, 20)', 'a credit memo of material M goes to account 601'), 'una 608 que no es de la 601';
    assert public.falla('select public.ab(''1'', ''2026-01-20'', ''60200001'', 200, 20, ''N'')', 'did not bring material N'), 'un material que esa factura no trajo';
    assert public.falla('select public.ab(''1'', ''2026-01-20'', ''60810001'', 1010, 101)', 'Not enough stock'), 'más de lo que hay';
  end loop;
end $$;

-- ---------- 2. Dos compras a distinto precio: cada método con lo suyo ----------
do $$ declare s jsonb; begin
  -- sin gastar nada, devolver 10 kg de la compra cara (16) saca 160, también a precio medio
  perform public.alm('Dos medio'); perform public.cm('1', '2026-01-02', 100, 1000); perform public.cm('2', '2026-01-03', 50, 800); perform public.ab('2', '2026-01-10', '60810001', 160, 10);
  assert public.val() = 1640 and public.n(public.m(), 'spent_credits') = 0, 'medio, nada gastado: ' || public.val();
  -- gastado el 40 %, el 60 % de la compra sigue dentro: 10 × 12 + 10 × (10 − 12) × 60 % = 108 salen y 8 suben el consumo
  perform public.alm('Dos medio 2'); perform public.cm('1', '2026-01-02', 100, 1000); perform public.cm('2', '2026-01-03', 50, 800); perform public.mv('issue', '2026-01-05', 60); perform public.ab('1', '2026-01-10', '60810001', 100, 10); s := public.m();
  assert public.val() = 972 and public.n(s, 'spent_credits') = -8 and (s#>>'{check,balanced}')::boolean, 'medio, gastado el 40 %: ' || public.val();
  -- FIFO: se gastó de la primera; lo devuelto sale de lo que queda de ella
  perform public.alm('Dos fifo', 'fifo'); perform public.cm('1', '2026-01-02', 100, 1000); perform public.cm('2', '2026-01-03', 50, 800); perform public.mv('issue', '2026-01-05', 60); perform public.ab('1', '2026-01-10', '60810001', 100, 10); s := public.m();
  assert public.val() = 1100 and public.n(s, 'spent_credits') = 0, 'FIFO: ' || public.val();
  -- FIFO: la primera ya se gastó entera; su rebaja es toda menos consumo, y la de la segunda toda menos almacén
  perform public.alm('Rebajas fifo', 'fifo'); perform public.cm('1', '2026-01-02', 100, 1000); perform public.cm('2', '2026-01-03', 50, 800); perform public.mv('issue', '2026-01-05', 100);
  perform public.ab('1', '2026-01-10', '60910001', 50); assert public.val() = 800 and public.n(public.m(), 'spent_credits') = 50, 'rebaja de lo gastado';
  perform public.ab('2', '2026-01-11', '60910001', 50); assert public.val() = 750 and public.n(public.m(), 'spent_credits') = 50, 'rebaja de lo que queda';
  -- un rappel sin factura concreta: 150 sobre 150 kg comprados, con 50 dentro: 50 de almacén y 100 de consumo
  perform public.alm('Rappel'); perform public.cm('1', '2026-01-02', 100, 1000); perform public.cm('2', '2026-01-03', 50, 800); perform public.mv('issue', '2026-01-05', 100);
  perform erp.post_invoice(jsonb_build_object('company_id', public.v('e'), 'invoice_type', 'purchase', 'document_kind', 'credit_memo', 'partner_id', public.v('p'), 'corrected_reference', 'Rappel 2026',
    'external_document_no', 'RAP', 'invoice_date', '2026-01-31', 'lines', '[{"account_no": "60910001", "amount": 150, "tax_code": "IGIC0", "material": "M"}]'::jsonb)); s := public.m();
  assert public.val() = 550 and public.n(s, 'spent_credits') = 100 and (s#>>'{check,balanced}')::boolean, 'rappel: ' || public.val();
  -- con prorrata del 60 %, el impuesto no deducible entra y sale con su material: 1.000 + 84 y, al devolver la mitad, 542
  perform public.alm('Prorrata', 'average', 'mainland'); perform erp.set_pro_rata(public.v('e'), 'VAT', 2026, 60);
  perform public.cm('1', '2026-01-02', 100, 1000, 'M', 'VAT21'); perform public.ab('1', '2026-01-10', '60810001', 500, 50, 'M', null, 'VAT21'); s := public.m();
  assert public.val() = 542 and public.n(s, 'spent_credits') = 0 and (s#>>'{check,balanced}')::boolean, 'prorrata: ' || public.val() || ' ' || (s->'check')::text;
  -- el abono de un material en varias líneas de la factura pide elegir
  perform public.alm('Varias'); perform public.compra('1', '2026-01-02', '[{"account_no":"60100001","amount":100,"tax_code":"IGIC0","material":"M","quantity":10},{"account_no":"60100001","amount":200,"tax_code":"IGIC0","material":"M","quantity":10}]');
  assert public.falla('select public.ab(''1'', ''2026-01-10'', ''60810001'', 20, 1)', 'in several lines'), 'hay que elegir la línea';
  perform public.rect((select id from erp.invoices where company_id = public.v('e') and external_document_no = '1'), '2026-01-10', '[{"account_no":"60810001","amount":20,"tax_code":"IGIC0","material":"M","quantity":1,"corrected_line_no":2}]');
  assert public.val() = 280, 'sale a 20, el precio de la segunda línea: ' || public.val();
end $$;

-- ---------- 3. Céntimos: un vale devuelto entero deja el consumo en cero ----------
do $$ declare t text; u uuid; i int; begin
  foreach t in array array['average', 'fifo'] loop
    perform public.alm('Céntimos ' || t, t); perform public.cm('1', '2026-01-02', 3, 10); u := public.mv('issue', '2026-01-03', 3);
    for i in 1 .. 3 loop perform public.mv('return', '2026-01-04', 1, u); end loop;
    assert public.val() = 10 and public.n(public.m(), 'consumption') = 0, t || ': ' || public.val();
    -- y en salidas pequeñas el valor nunca queda por debajo de cero
    perform public.alm('Pequeñas ' || t, t); perform public.cm('1', '2026-01-02', 1000, 5.5);
    for i in 1 .. 99 loop perform public.mv('issue', '2026-01-03', 10); end loop;
    assert (select min(balance_value) from erp.stock_moves where company_id = public.v('e')) >= 0 and public.val() between 0.01 and 0.10, t || ' pequeñas: ' || public.val();
  end loop;
end $$;
-- lo registrado antes conserva su regla y su valor
do $$ declare u uuid; begin
  perform public.alm('Antigua'); perform public.cm('1', '2026-01-02', 3, 10); u := public.mv('issue', '2026-01-03', 1);
  update erp.stock_moves set value_rule = 1 where company_id = public.v('e');
  perform public.mv('return', '2026-01-04', 1, u);
  assert (select amount from erp.stock_moves where id = u) = 3.33 and public.val() = 10, 'regla antigua';
end $$;

-- ---------- 4. El cuadre por cuenta y el mes cerrado ----------
do $$ declare s jsonb; begin
  perform public.alm('Cuentas'); perform public.cm('1', '2026-01-02', 10, 100); perform public.cm('2', '2026-01-02', 10, 100, 'N');
  perform public.asiento('2026-01-20', '[["60200001", 30, 0], ["60100001", 0, 30]]'); s := public.m();
  assert public.n(s, 'check.difference') = 0 and not (s#>>'{check,balanced}')::boolean, 'el total cuadra y las cuentas no';
  assert public.falla('select erp.stock_close_month(public.v(''e''), 2026, 1)', 'not by account: 601 -30.00, 602 30.00'), 'y lo dice';
  perform public.asiento('2026-01-20', '[["60100001", 30, 0], ["60200001", 0, 30]]'); perform erp.stock_close_month(public.v('e'), 2026, 1);
  assert public.falla('select public.compra(''3'', ''2026-01-25'', ''[{"account_no":"60100001","amount":50,"tax_code":"IGIC0"}]'')', 'is closed: reopen it'), 'una compra en el mes cerrado';
  assert public.falla('select public.asiento(''2026-01-25'', ''[["60810001", 0, 5], ["57200001", 5, 0]]'')', 'is closed: reopen it'), 'ni un asiento en la 608';
  perform public.compra('4', '2026-01-25', '[{"account_no":"60000001","amount":50,"tax_code":"IGIC0"}]');   -- mercaderías: no son del almacén
  perform public.compra('5', '2026-02-25', '[{"account_no":"60100001","amount":50,"tax_code":"IGIC0"}]');
  assert erp.stock_open_months(public.v('e'), 2026) = '02/2026', 'febrero no cuadra: ' || coalesce(erp.stock_open_months(public.v('e'), 2026), '—');
  -- saldo anterior de la 31
  perform public.empresa('Saldo'); perform erp.create_posting_account(public.v('e'), a, a) from unnest(array['31000001', '11300001']) a;
  perform public.asiento('2026-01-15', '[["31000001", 300, 0], ["11300001", 0, 300]]');
  s := erp.save_stock_settings(jsonb_build_object('company_id', public.v('e'), 'start_date', '2026-02-01', 'year', 2026, 'method', 'average'));
  assert public.n(s, 'previous_balance.0.balance') = 300 and public.n(erp.stock_overview(public.v('e')), 'previous_balance.0.balance') = 300, 'avisa de los 300 de antes';
  perform erp.create_posting_account(public.v('e'), '61100001', 'Variación'); perform public.asiento('2026-02-01', '[["61100001", 300, 0], ["31000001", 0, 300]]');
  assert erp.stock_overview(public.v('e'))->'previous_balance' = '[]', 'y calla cuando ya no está';
end $$;

-- ---------- 5. El cierre del ejercicio, el deterioro y el auditor ----------
do $$ declare c jsonb; r record; l jsonb; begin
  perform public.alm('Cierre'); perform public.cm('1', '2026-12-02', 100, 1000); perform public.mv('issue', '2026-12-05', 40);
  c := erp.year_closing_preview(public.v('e'), 2026);
  assert not (c->>'can_close')::boolean and exists (select 1 from jsonb_array_elements(c->'checks') x where x->>'code' = 'stock_months_open' and x->>'severity' = 'error' and x->>'detail' = '12/2026'), 'diciembre abierto: no se cierra';
  assert (select status from erp.closing_checklist(public.v('e'), 2026) k where k.code = 'inventory') = 'pending', 'y el paso 8 falta';
  l := '[{"account_no": "31000001", "final_value": 600, "impairment": 50, "below_cost": true}]';
  for r in select g from generate_series(1, 11) g loop perform erp.stock_close_month(public.v('e'), 2026, r.g); end loop;
  assert public.falla(format('select erp.post_inventory(jsonb_build_object(''company_id'', public.v(''e''), ''count_date'', ''2026-12-31'', ''lines'', %L::jsonb))', l), 'kardex'), 'con el mes abierto, la 310 aún no tiene su saldo';
  perform erp.stock_close_month(public.v('e'), 2026, 12);
  assert erp.stock_open_months(public.v('e'), 2026) is null and public.aud('inventory_ledger') = 'ok 0' and public.aud('controlled') = 'ok 0', 'la 310 es la del kárdex: ' || public.aud('inventory_ledger');
  -- NRV 10.ª, 2: solo si el producto en el que entra se venderá por debajo de su coste
  assert public.falla(format('select erp.post_inventory(jsonb_build_object(''company_id'', public.v(''e''), ''count_date'', ''2026-12-31'', ''lines'', %L::jsonb))', l #- '{0,below_cost}'), 'sold below cost'), 'hay que confirmarlo';
  assert public.falla(format('select erp.post_inventory(jsonb_build_object(''company_id'', public.v(''e''), ''count_date'', ''2026-12-31'', ''lines'', %L::jsonb))', jsonb_set(l, '{0,final_value}', '700')), 'warehouse close'), 'el recuento es el del kárdex';
  select * into r from erp.post_inventory(jsonb_build_object('company_id', public.v('e'), 'count_date', '2026-12-31', 'lines', l));
  assert r.variation = 0 and public.saldo('310') = 600 and public.saldo('391') = -50 and public.saldo('6932') = 50 and public.saldo('611') = -600, 'deterioro 693 / 391 y la existencia, sin repetir';
  assert public.aud('inventory_ledger') = 'ok 0', 'el auditor lo conoce';
end $$;
-- dos cuentas 300 comparten la 390: el deterioro anterior se revierte una sola vez
do $$ declare l jsonb := '[{"account_no": "30000001", "final_value": 100, "impairment": 10}, {"account_no": "30000002", "final_value": 100}]'; begin
  perform public.empresa('Comparten'); perform erp.create_fiscal_year(public.v('e'), 2027);
  perform erp.create_posting_account(public.v('e'), a, 'Mercaderías') from unnest(array['30000001', '30000002']) a;
  perform erp.post_inventory(jsonb_build_object('company_id', public.v('e'), 'count_date', '2026-12-31', 'lines', l));
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, entry_type) select public.v('e'), id, '2027-01-01', 'Apertura', 'opening' from erp.fiscal_years where company_id = public.v('e') and year = 2027;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) select j.id, j.company_id, row_number() over (), g.id, x.d, x.h from erp.journal_entries j, (values ('30000001', 100, 0), ('30000002', 100, 0), ('39000001', 0, 10), ('57200001', 0, 190)) x(a, d, h), erp.gl_accounts g
    where j.company_id = public.v('e') and j.entry_type = 'opening' and g.company_id = j.company_id and g.account_no = x.a;
  perform erp.post_entry((select id from erp.journal_entries where company_id = public.v('e') and entry_type = 'opening'));
  perform erp.post_inventory(jsonb_build_object('company_id', public.v('e'), 'count_date', '2027-12-31', 'lines', l));
  assert public.saldo('390', '2027-01-01', '2027-12-31') = -10 and public.saldo('7931', '2027-01-01', '2027-12-31') = -10, 'la 390 vuelve a 10: ' || public.saldo('390', '2027-01-01', '2027-12-31');
end $$;

-- ---------- 6. Salsas: noviembre de 2026 y febrero de 2027 cuadran ----------
do $$ declare i int; begin
  perform public.pon('e', (erp.create_case_company('salsas_laurisilva', 'full')->>'company_id')::uuid);
  for i in 1 .. 4 loop perform erp.case_continue(public.v('e'), 1); end loop;
end $$;
do $$ declare e uuid := public.v('e'); s jsonb; x text; begin
  s := erp.stock_month(e, 2026, 11); assert (s#>>'{check,balanced}')::boolean and public.n(s, 'consumption') = 4716.98, 'especias: ' || (s->'check')::text;
  s := erp.stock_month(e, 2027, 2); assert (s#>>'{check,balanced}')::boolean and public.n(s, 'purchases_kardex') = 5000, 'pimienta, a su valor razonable: ' || (s->'check')::text;
  select string_agg(c.status || ' ' || c.items, ', ') into x from erp.run_audit_checks(e, 2026) c where c.code in ('inventory_ledger');
  assert x = 'ok 0', 'existencias de Salsas: ' || x;
end $$;
\echo FASE 148: TODO OK
