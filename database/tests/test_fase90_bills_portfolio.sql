-- =====================================================================
-- PRUEBAS FASE 90 · Cartera de efectos I: letras y pagarés (migración 0106 · v0.64.0 · ADR 0073)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (04-12-2026; D1 a D8). Una empresa canaria ficticia:
--   1. acepta una letra y un pagaré de su cliente por dos facturas: las facturas quedan cobradas «con efecto» y la
--      deuda pasa a la 4310; no se repite el número ni se pasa de lo pendiente; el retraso medio no cuenta la aceptación;
--   2. los manda al Banco Sur en una remesa al cobro (4312); el banco cobra la letra con su comisión (626);
--   3. el pagaré sale impagado con la comisión de devolución repercutida (4315); se cobra después; se deshacen los pasos;
--   4. los candados: la remesa no se deshace con un efecto cobrado, los asientos no se anulan desde el diario ni la
--      aceptación desde Cobros y pagos; no hay impagado antes del vencimiento ni comisión en cartera;
--   5. una letra a pagar a un proveedor (400 D / 401 H) y su pago; anular la aceptación devuelve la factura a pendiente;
--   6. la previsión de tesorería ve los efectos; el modo estricto controla la 431 y los pasos funcionan;
--   7. otro usuario no ve ni toca nada.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'lector@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null);

create or replace function public.factura(e uuid, tipo text, tercero uuid, fecha date, lineas jsonb,
                                          retencion text default null, clase text default 'invoice', corrige uuid default null)
returns uuid language sql as $$
  select invoice_id from erp.post_invoice(jsonb_build_object(
    'company_id', e, 'invoice_type', tipo, 'document_kind', clase, 'partner_id', tercero,
    'external_document_no', case tipo when 'purchase' then 'P-' || substr(md5(random()::text), 1, 8) end,
    'invoice_date', fecha, 'description', 'Prueba', 'withholding_code', retencion,
    'corrected_invoice_id', corrige, 'lines', lineas));
$$;
-- Asiento de un pago en texto
create or replace function public.asiento_pago(p uuid) returns text language sql as $$
  select string_agg(g.account_no || case when l.debit > 0 then ' D ' || l.debit else ' H ' || l.credit end, ' | ' order by l.line_no)
  from erp.payments py join erp.journal_lines l on l.entry_id = py.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id where py.id = p;
$$;
create or replace function public.pago(e uuid, tipo text, tercero uuid, fecha date, caja text, apps jsonb) returns uuid language sql as $$
  select payment_id from erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', tipo, 'partner_id', tercero,
    'payment_date', fecha, 'cash_account_no', caja, 'applications', apps));
$$;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
create or replace function public.item(e uuid, f uuid, d date) returns record language sql as $$
  select (o.pending, o.status, o.days_overdue, o.due_date)::record from erp.open_items(e, d) o where o.invoice_id = f;
$$;
grant execute on function public.factura(uuid, text, uuid, date, jsonb, text, text, uuid), public.asiento_pago(uuid),
  public.pago(uuid, text, uuid, date, text, jsonb), public.falla(text, text) to authenticated;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;

create or replace function public.saldo(e uuid, cuenta text, d date) returns numeric language sql as $$
  select erp.cash_balance((select id from erp.gl_accounts where company_id = e and account_no = cuenta), d);
$$;
create or replace function public.mayor(e uuid, cuenta text) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  where j.company_id = e and j.status = 'posted' and l.gl_account_id = (select id from erp.gl_accounts where company_id = e and account_no = cuenta);
$$;

grant execute on function public.saldo(uuid, text, date), public.mayor(uuid, text) to authenticated;


create or replace function public.estado(b uuid) returns text language sql as $$ select status from erp.bills where id = b $$;
create or replace function public.efecto(e uuid, dir text, ins text, no text, tercero uuid, emision date, vto date, apps jsonb)
returns uuid language sql as $$
  select bill_id from erp.create_bill(jsonb_build_object('company_id', e, 'direction', dir, 'instrument', ins, 'bill_no', no,
    'partner_id', tercero, 'issue_date', emision, 'due_date', vto, 'applications', apps));
$$;
grant execute on function public.estado(uuid), public.efecto(uuid, text, text, text, uuid, date, date, jsonb) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$
declare e uuid; cli uuid; prov uuid; f1 uuid; f2 uuid; f3 uuid; pc uuid; l1 uuid; p1 uuid; l9 uuid; r uuid; n int; x record;
begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Cartera Canaria SL (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('empresa', e);
  perform erp.create_fiscal_year(e, 2026);
  perform erp.setup_taxes(e);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('70500001', 'Prestaciones de servicios'), ('62200001', 'Reparaciones'), ('57200001', 'Banco Sur'),
    ('57000001', 'Caja')) as s(no, name);
  select partner_id into cli  from erp.create_partner(e, 'customer', 'Cliente Delta (ficticio)', 'B11111119');
  select partner_id into prov from erp.create_partner(e, 'vendor', 'Suministros Épsilon (ficticio)', 'B12345674');
  insert into public.ctx values ('cliente', cli), ('proveedor', prov);
  f1 := public.factura(e, 'sale', cli, '2026-03-02', '[{"account_no":"70500001","amount":1000,"tax_code":"IGIC7"}]');   -- 1.070
  f2 := public.factura(e, 'sale', cli, '2026-03-05', '[{"account_no":"70500001","amount":500,"tax_code":"IGIC7"}]');    -- 535
  f3 := public.factura(e, 'sale', cli, '2026-03-06', '[{"account_no":"70500001","amount":100,"tax_code":"IGIC7"}]');    -- 107
  insert into public.ctx values ('f1', f1), ('f2', f2), ('f3', f3);

  -- 1. Aceptación
  l1 := public.efecto(e, 'receivable', 'bill', 'L-1', cli, '2026-03-02', '2026-05-02', jsonb_build_array(jsonb_build_object('invoice_id', f1, 'amount', 1070)));
  p1 := public.efecto(e, 'receivable', 'promissory', 'P-1', cli, '2026-03-05', '2026-04-30', jsonb_build_array(jsonb_build_object('invoice_id', f2, 'amount', 535)));
  insert into public.ctx values ('l1', l1), ('p1', p1);
  assert public.mayor(e, '43100001') = 1605, 'la 4310 recoge los dos efectos';
  assert public.mayor(e, (select account_no from erp.gl_accounts g join erp.business_partners b on b.gl_account_id = g.id where b.id = cli)) = 107,
    'en la 430 solo queda la factura sin efecto';
  assert (select status from erp.open_items(e, '2026-03-31') where invoice_id = f1) = 'paid', 'la factura queda cobrada con el efecto';
  assert public.estado(l1) = 'portfolio', 'en cartera';
  assert erp.partner_payment_delay(cli) = 0, 'aceptar un efecto no cuenta para el retraso medio';
  assert public.falla(format('select public.efecto(%L, %L, %L, %L, %L, %L, %L, %L)', e, 'receivable', 'bill', 'L-1', cli,
           '2026-03-06', '2026-05-06', jsonb_build_array(jsonb_build_object('invoice_id', f3, 'amount', 107))), 'already a bill with number'),
    'el número no se repite';
  assert public.falla(format('select public.efecto(%L, %L, %L, %L, %L, %L, %L, %L)', e, 'receivable', 'bill', 'L-2', cli,
           '2026-03-06', '2026-05-06', jsonb_build_array(jsonb_build_object('invoice_id', f1, 'amount', 10))), 'only has 0'),
    'no se pasa de lo pendiente';
  assert public.falla(format('select public.efecto(%L, %L, %L, %L, %L, %L, %L, %L)', e, 'receivable', 'bill', 'L-2', prov,
           '2026-03-06', '2026-05-06', jsonb_build_array(jsonb_build_object('invoice_id', f3, 'amount', 107))), 'needs a customer or debtor'),
    'un efecto a cobrar es de un cliente';
  assert public.falla(format('select public.efecto(%L, %L, %L, %L, %L, %L, %L, %L)', e, 'receivable', 'bill', 'L-2', cli,
           '2026-03-06', '2026-03-01', jsonb_build_array(jsonb_build_object('invoice_id', f3, 'amount', 107))), 'cannot be earlier than the issue'),
    'el vencimiento no es antes de la emisión';
  raise notice 'OK  · 1. aceptación: facturas cobradas con efecto y deuda en la 4310';

  -- 2. Remesa al cobro y cobro con comisión
  select remittance_id into r from erp.remit_bills(e, '57200001', '2026-03-10', array[l1, p1]);
  insert into public.ctx values ('remesa', r);
  assert public.mayor(e, '43100001') = 0 and public.mayor(e, '43120001') = 1605, 'la remesa pasa los efectos a la 4312';
  assert public.estado(l1) = 'collection' and public.estado(p1) = 'collection', 'en gestión de cobro';
  assert public.falla(format('select erp.remit_bills(%L, %L, %L, %L)', e, '57200001', '2026-03-11', array[l1]), 'Only receivable bills in portfolio'),
    'no se remesa dos veces';
  assert public.falla(format('select erp.remit_bills(%L, %L, %L, %L)', e, '57000001', '2026-03-11', array[l1]), 'bank account (572)'),
    'la remesa va a un banco';
  assert public.falla(format('select erp.bill_unpaid(%L, %L)', p1, '2026-04-20'), 'only from its due date'), 'no hay impagado antes del vencimiento';
  perform erp.settle_bill(l1, '2026-05-02', null, 5);
  assert public.mayor(e, '57200001') = 1065 and public.mayor(e, '62600001') = 5, 'el banco abona el neto y cobra su comisión';
  assert public.mayor(e, '43120001') = 535 and public.estado(l1) = 'paid', 'la letra, cobrada';
  raise notice 'OK  · 2. remesa al cobro (4312) y cobro con comisión (626)';
end $$;

do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); p1 uuid := (select v from public.ctx where k = 'p1');
        l1 uuid := (select v from public.ctx where k = 'l1'); r uuid := (select v from public.ctx where k = 'remesa');
begin
  -- 3. Impagado con gastos repercutidos, cobro posterior y deshacer
  perform erp.bill_unpaid(p1, '2026-04-30', 3, true);
  assert public.mayor(e, '43150001') = 538 and public.mayor(e, '43120001') = 0, 'el impagado, a la 4315 con los gastos repercutidos';
  assert public.mayor(e, '57200001') = 1062 and public.mayor(e, '62600001') = 5, 'el banco cobra la devolución; no va a la 626';
  perform erp.recover_bill(p1, '2026-05-15', '57000001');
  assert public.mayor(e, '43150001') = 0 and public.mayor(e, '57000001') = 538 and public.estado(p1) = 'recovered', 'se cobra el impagado';
  perform erp.undo_bill_step(p1);
  assert public.estado(p1) = 'unpaid' and public.mayor(e, '43150001') = 538, 'deshacer el cobro del impagado';
  perform erp.undo_bill_step(p1);
  assert public.estado(p1) = 'collection' and public.mayor(e, '43150001') = 0 and public.mayor(e, '43120001') = 535, 'deshacer el impagado';
  assert (select expenses from erp.bills where id = p1) = 0, 'sin gastos repercutidos';
  perform erp.bill_unpaid(p1, '2026-04-30', 4, false);
  assert public.mayor(e, '62600001') = 9 and public.mayor(e, '43150001') = 535, 'sin repercutir: la comisión, a la 626';
  raise notice 'OK  · 3. impagado (4315), gastos repercutidos o a la 626, cobro posterior y deshacer';

  -- 4. Candados
  assert public.falla(format('select erp.undo_remittance(%L)', r), 'already collected or unpaid'), 'la remesa no se deshace con efectos movidos';
  assert public.falla(format('select erp.reverse_entry(%L)', (select entry_id from erp.bill_events where bill_id = l1 and event = 'collect')),
         'belongs to a bill'), 'el cobro no se anula desde el diario';
  assert public.falla(format('select erp.cancel_payment(%L)', (select payment_id from erp.bills where id = l1)), 'bill portfolio'),
    'la aceptación no se anula desde Cobros y pagos';
  assert public.falla(format('select erp.settle_bill(%L, %L)', l1, '2026-05-03'), 'not pending'), 'un efecto cobrado no se cobra otra vez';
  assert public.falla(format('select erp.bill_unpaid(%L, %L)', l1, '2026-05-03'), 'not pending'), 'ni sale impagado';
  raise notice 'OK  · 4. candados: remesa, diario, Cobros y pagos y estados imposibles';
end $$;

do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); prov uuid := (select v from public.ctx where k = 'proveedor');
        cli uuid := (select v from public.ctx where k = 'cliente'); f3 uuid := (select v from public.ctx where k = 'f3');
        c1 uuid; lp uuid; l3 uuid; n int; tot numeric;
begin
  -- 5. Letra a pagar y anulación de una aceptación
  c1 := public.factura(e, 'purchase', prov, '2026-03-03', '[{"account_no":"62200001","amount":2000,"tax_code":"IGIC7"}]');   -- 2.140
  lp := public.efecto(e, 'payable', 'bill', 'LP-1', prov, '2026-03-03', '2026-06-03', jsonb_build_array(jsonb_build_object('invoice_id', c1, 'amount', 2140)));
  assert public.mayor(e, '40100001') = -2140, 'el proveedor pasa a la 401';
  assert (select status from erp.open_items(e, '2026-03-31') where invoice_id = c1) = 'paid', 'la factura de compra queda pagada con el efecto';
  assert public.falla(format('select erp.bill_unpaid(%L, %L)', lp, '2026-06-03'), 'Only receivable'), 'un efecto a pagar no sale impagado';
  perform erp.settle_bill(lp, '2026-06-03', '57200001');
  assert public.mayor(e, '40100001') = 0 and public.estado(lp) = 'paid', 'la letra a pagar, pagada (401 D / 572 H)';

  l3 := public.efecto(e, 'receivable', 'bill', 'L-3', cli, '2026-03-06', '2026-06-06', jsonb_build_array(jsonb_build_object('invoice_id', f3, 'amount', 107)));
  assert public.falla(format('select erp.bill_unpaid(%L, %L, 2)', l3, '2026-06-06'), 'sent to the bank'), 'sin remesa no hay comisión de devolución';
  perform erp.undo_bill_step(l3, '2026-03-07', 'Número equivocado');
  assert public.estado(l3) = 'cancelled', 'el efecto queda anulado';
  assert (select status from erp.open_items(e, '2026-03-31') where invoice_id = f3) = 'pending', 'la factura vuelve a pendiente';
  assert public.mayor(e, '43100001') = 0, 'la 4310 vuelve a cero';
  l3 := public.efecto(e, 'receivable', 'bill', 'L-3', cli, '2026-03-08', '2026-06-06', jsonb_build_array(jsonb_build_object('invoice_id', f3, 'amount', 107)));
  insert into public.ctx values ('l3', l3);
  raise notice 'OK  · 5. letra a pagar (401) y anulación de una aceptación (la factura vuelve a pendiente)';

  -- 6. Previsión y modo estricto
  select count(*), sum(amount) into n, tot from erp.cash_forecast(e, '2026-04-01', 'due') where doc_id = l3 and line = 'collections';
  assert n = 1 and tot = 107, 'la previsión cuenta la letra en cartera';
  assert not exists (select 1 from erp.cash_forecast(e, '2026-04-01', 'due') where doc_id = f3), 'y no la factura (ya cobrada con el efecto)';
  assert exists (select 1 from erp.cash_forecast(e, '2026-07-01', 'due')
                 where line = 'overdue_collections' and doc_id = (select v from public.ctx where k = 'p1') and amount = 535),
    'el impagado, como cobro vencido';
  perform erp.set_control_mode(e, 'strict');
  perform erp.remit_bills(e, '57200001', '2026-04-02', array[l3]);
  assert public.estado(l3) = 'collection', 'en modo estricto los pasos de la cartera funcionan';
  raise notice 'OK  · 6. previsión con los efectos; modo estricto';
end $$;

-- La 431 controlada en modo estricto: un asiento manual no la mueve
do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); j uuid;
begin
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e), '2026-04-03', 'Manual a la 4310') returning id into j;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
    (j, e, 1, (select id from erp.gl_accounts where company_id = e and account_no = '43100001'), 1, 0),
    (j, e, 2, (select id from erp.gl_accounts where company_id = e and account_no = '70500001'), 0, 1);
  insert into public.ctx values ('manual', j);
end $$;
reset role;
do $$
declare h jsonb := erp.entry_controlled_lines((select v from public.ctx where k = 'manual'));
begin
  -- (el bloqueo es un trigger diferido al final de la transacción: aquí se comprueba la regla que aplica)
  assert h->0->>'account_no' = '43100001' and h->0->'modules' ? 'bills', 'la 4310 la mueve la Cartera de efectos';
  assert erp.entry_is_manual((select v from public.ctx where k = 'manual')), 'un asiento a mano es manual';
  assert not erp.entry_is_manual((select entry_id from erp.bill_events where event = 'collect' limit 1)), 'el cobro de un efecto no';
  assert not erp.entry_is_manual((select entry_id from erp.bill_remittances limit 1)), 'ni una remesa';
  raise notice 'OK  · la 431 es cuenta controlada (Cartera de efectos)';
end $$;
set role authenticated;

-- ---------- 7. Otro usuario ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); l3 uuid := (select v from public.ctx where k = 'l3');
begin
  assert not exists (select 1 from erp.bills) and not exists (select 1 from erp.bill_events) and not exists (select 1 from erp.bill_remittances),
    'no ve los efectos';
  assert public.falla(format('select erp.settle_bill(%L, %L, %L)', l3, '2026-06-06', '57200001'), 'not found'), 'ni los cobra';
  assert public.falla(format('select erp.undo_bill_step(%L)', l3), 'not found'), 'ni los deshace';
  assert public.falla(format('select erp.undo_remittance(%L)', (select v from public.ctx where k = 'remesa')), 'not found'), 'ni deshace remesas';
  assert public.falla(format('select erp.remit_bills(%L, %L, %L, %L)', e, '57200001', '2026-06-01', array[l3]), 'No permission'), 'ni remesa';
  assert public.falla(format('select public.efecto(%L, %L, %L, %L, %L, %L, %L, %L)', e, 'receivable', 'bill', 'X', (select v from public.ctx where k = 'cliente'),
           '2026-06-01', '2026-07-01', jsonb_build_array(jsonb_build_object('invoice_id', (select v from public.ctx where k = 'f1'), 'amount', 1))), 'No permission'),
    'ni crea efectos';
  raise notice 'OK  · otro usuario no ve ni toca nada';
end $$;

reset role;
\echo '✓ fase 90 · Cartera de efectos I: letras y pagarés'
