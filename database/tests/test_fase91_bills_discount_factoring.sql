-- =====================================================================
-- PRUEBAS FASE 91 · Cartera de efectos II: descuento y factoring (migración 0107 · v0.64.1 · ADR 0074)
-- ---------------------------------------------------------------------
-- Una empresa canaria ficticia:
--   1. descuenta dos letras: 4311, la liquidación del banco (572 + 6653 + 626 = 5208) y el riesgo vivo; no se descuenta
--      un efecto vencido ni con intereses que se comen el nominal; la remesa se deshace y se rehace;
--   2. una letra descontada vence y se atiende (5208 D / 4311 H, sin dinero); la otra sale impagada: el banco carga el
--      nominal (5208 D / 572 H) y la devolución; se deshace y se repite repercutiendo la comisión;
--   3. factoring sin recurso: baja del crédito (572 + 6657 + 626 / 430), la factura cobrada; se anula y vuelve;
--   4. factoring con recurso: 432 y 5209; el factor cobra (5209 D / 432 H); se deshace; el factor devuelve la factura
--      (430 D / 432 H y 5209 D / 572 H; v0.88.0, AF-61);
--   5. el auditor avisa de los efectos vencidos sin su paso; SEG-35: la conciliación no registra contra la 5208/5209;
--   6. otro usuario no descuenta ni cede nada.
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
declare e uuid; cli uuid; prov uuid; f1 uuid; f2 uuid; l1 uuid; l2 uuid; r uuid;
begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Descuentos Canarios SL (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('empresa', e);
  perform erp.create_fiscal_year(e, 2026);
  perform erp.setup_taxes(e);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('70500001', 'Prestaciones de servicios'), ('57200001', 'Banco Sur'), ('57000001', 'Caja')) as s(no, name);
  select partner_id into cli  from erp.create_partner(e, 'customer', 'Cliente Delta (ficticio)', 'B11111119');
  select partner_id into prov from erp.create_partner(e, 'vendor', 'Suministros Épsilon (ficticio)', 'B12345674');
  insert into public.ctx values ('cliente', cli), ('proveedor', prov);
  f1 := public.factura(e, 'sale', cli, '2026-03-02', '[{"account_no":"70500001","amount":1000,"tax_code":"IGIC7"}]');   -- 1.070
  f2 := public.factura(e, 'sale', cli, '2026-03-05', '[{"account_no":"70500001","amount":500,"tax_code":"IGIC7"}]');    -- 535
  insert into public.ctx values ('f3', public.factura(e, 'sale', cli, '2026-03-06', '[{"account_no":"70500001","amount":2000,"tax_code":"IGIC7"}]')),   -- 2.140
                                ('f4', public.factura(e, 'sale', cli, '2026-03-07', '[{"account_no":"70500001","amount":1000,"tax_code":"IGIC7"}]'));  -- 1.070
  l1 := public.efecto(e, 'receivable', 'bill', 'L-1', cli, '2026-03-02', '2026-05-02', jsonb_build_array(jsonb_build_object('invoice_id', f1, 'amount', 1070)));
  l2 := public.efecto(e, 'receivable', 'bill', 'L-2', cli, '2026-03-05', '2026-04-30', jsonb_build_array(jsonb_build_object('invoice_id', f2, 'amount', 535)));
  insert into public.ctx values ('l1', l1), ('l2', l2);

  -- 1. Descuento
  assert public.falla(format('select erp.discount_bills(%L, %L, %L, %L, %s, %s)', e, '57200001', '2026-03-10', array[l1, l2], 1600, 5),
         'less than the nominal'), 'los intereses no se comen el nominal';
  assert public.falla(format('select erp.discount_bills(%L, %L, %L, %L, %s)', e, '57200001', '2026-05-01', array[l1, l2], 20),
         'matured bill cannot be discounted'), 'no se descuenta un efecto vencido';
  select remittance_id into r from erp.discount_bills(e, '57200001', '2026-03-10', array[l1, l2], 20, 5);
  assert public.mayor(e, '43100001') = 0 and public.mayor(e, '43110001') = 1605, 'los efectos pasan a la 4311';
  assert public.mayor(e, '57200001') = 1580 and public.mayor(e, '66530001') = 20 and public.mayor(e, '62600001') = 5,
    'el banco abona el líquido; intereses a la 6653 y comisión a la 626';
  assert public.mayor(e, '52080001') = -1605, 'se debe al banco el nominal (5208)';
  assert public.estado(l1) = 'discounted', 'descontado';
  assert (select amount from erp.bills_risk(e) where kind = 'discount') = 1605, 'riesgo vivo del descuento';
  perform erp.undo_remittance(r);
  assert public.mayor(e, '43110001') = 0 and public.mayor(e, '52080001') = 0 and public.mayor(e, '57200001') = 0
     and public.estado(l1) = 'portfolio', 'la remesa al descuento se deshace entera';
  select remittance_id into r from erp.discount_bills(e, '57200001', '2026-03-10', array[l1, l2], 20, 5);
  insert into public.ctx values ('remesa', r);
  raise notice 'OK  · 1. remesa al descuento (4311, 572 + 6653 + 626 / 5208), riesgo vivo y deshacer';
end $$;

do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); l1 uuid := (select v from public.ctx where k = 'l1');
        l2 uuid := (select v from public.ctx where k = 'l2'); r uuid := (select v from public.ctx where k = 'remesa');
begin
  -- 2. Vencimiento atendido e impagado de un descontado
  assert public.falla(format('select erp.settle_bill(%L, %L)', l1, '2026-05-01'), 'from its due date'), 'se atiende al vencimiento';
  assert public.falla(format('select erp.settle_bill(%L, %L, null, 3)', l1, '2026-05-02'), 'no bank fee'), 'sin comisión al vencer';
  perform erp.settle_bill(l1, '2026-05-02');
  assert public.mayor(e, '43110001') = 535 and public.mayor(e, '52080001') = -535 and public.mayor(e, '57200001') = 1580,
    'atendido: 5208 D / 4311 H, sin dinero';
  perform erp.bill_unpaid(l2, '2026-04-30', 4, false);
  assert public.mayor(e, '43150001') = 535 and public.mayor(e, '43110001') = 0 and public.mayor(e, '52080001') = 0,
    'impagado: a la 4315 y se cancela la deuda con el banco';
  assert public.mayor(e, '57200001') = 1041 and public.mayor(e, '62600001') = 9, 'el banco carga el nominal y la devolución';
  assert public.falla(format('select erp.undo_remittance(%L)', r), 'already collected or unpaid'), 'la remesa ya no se deshace';
  perform erp.undo_bill_step(l2);
  assert public.estado(l2) = 'discounted' and public.mayor(e, '52080001') = -535 and public.mayor(e, '57200001') = 1580, 'se deshace el impagado';
  perform erp.bill_unpaid(l2, '2026-04-30', 4, true);
  assert public.mayor(e, '43150001') = 539 and public.mayor(e, '62600001') = 5, 'con la comisión repercutida al cliente';
  perform erp.recover_bill(l2, '2026-05-20', '57000001');
  assert public.mayor(e, '57000001') = 539 and public.mayor(e, '43150001') = 0, 'y se cobra después';
  raise notice 'OK  · 2. descontado atendido (5208/4311) e impagado (4315; 5208 D / 572 H)';
end $$;

do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); cli uuid := (select v from public.ctx where k = 'cliente');
        f3 uuid := (select v from public.ctx where k = 'f3'); f4 uuid := (select v from public.ctx where k = 'f4');
        fs uuid; fc uuid; c430 text; b572 numeric; b430 numeric;
begin
  c430 := (select g.account_no from erp.gl_accounts g join erp.business_partners b on b.gl_account_id = g.id where b.id = cli);
  b572 := public.mayor(e, '57200001');
  -- 3. Factoring sin recurso
  select bill_id into fs from erp.factor_invoices(jsonb_build_object('company_id', e, 'bill_no', 'FS-1', 'partner_id', cli,
    'recourse', false, 'bank_account_no', '57200001', 'op_date', '2026-03-15', 'due_date', '2026-05-15', 'interest', 30, 'fee', 10,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f3, 'amount', 2140))));
  assert public.mayor(e, '57200001') = b572 + 2100 and public.mayor(e, '66570001') = 30, 'el factor adelanta; intereses a la 6657';
  assert public.mayor(e, c430) = 1070 and public.estado(fs) = 'paid', 'sin recurso: el crédito se da de baja';
  assert (select status from erp.open_items(e, '2026-03-31') where invoice_id = f3) = 'paid', 'la factura, cobrada';
  perform erp.undo_bill_step(fs, '2026-03-16', 'Prueba');
  assert public.estado(fs) = 'cancelled' and public.mayor(e, '57200001') = b572 and public.mayor(e, '66570001') = 0, 'se anula entera';
  assert (select status from erp.open_items(e, '2026-03-31') where invoice_id = f3) = 'pending', 'y la factura vuelve a pendiente';
  assert (select cancelled_on from erp.bill_remittances where id = (select remittance_id from erp.bills where id = fs)) is not null, 'la operación queda deshecha';
  assert public.falla(format('select erp.factor_invoices(%L)', jsonb_build_object('company_id', e, 'bill_no', 'FX', 'partner_id',
           (select v from public.ctx where k = 'proveedor'), 'bank_account_no', '57200001', 'op_date', '2026-03-15', 'due_date', '2026-05-15',
           'applications', '[]'::jsonb)), 'customer invoices'), 'el factoring es de facturas de clientes';

  -- 4. Factoring con recurso
  select bill_id into fc from erp.factor_invoices(jsonb_build_object('company_id', e, 'bill_no', 'FC-1', 'partner_id', cli,
    'recourse', true, 'bank_account_no', '57200001', 'op_date', '2026-03-15', 'due_date', '2026-05-15', 'interest', 15, 'fee', 5,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f4, 'amount', 1070))));
  insert into public.ctx values ('fc', fc);
  assert public.mayor(e, '43200001') = 1070 and public.mayor(e, '52090001') = -1070, 'con recurso: 432 y deuda con el factor (5209)';
  assert public.mayor(e, '57200001') = b572 + 1050 and public.estado(fc) = 'factored', 'el factor adelanta el líquido';
  assert (select amount from erp.bills_risk(e) where kind = 'factoring') = 1070, 'riesgo vivo del factoring';
  assert public.falla(format('select erp.undo_remittance(%L)', (select remittance_id from erp.bills where id = fc)), 'from the bill portfolio'),
    'el factoring no se deshace como una remesa';
  perform erp.settle_bill(fc, '2026-05-15');
  assert public.mayor(e, '43200001') = 0 and public.mayor(e, '52090001') = 0 and public.estado(fc) = 'paid', 'el cliente paga al factor';
  perform erp.undo_bill_step(fc);
  b430 := public.mayor(e, c430);
  perform erp.bill_unpaid(fc, '2026-05-15');
  assert public.mayor(e, '43200001') = 0 and public.mayor(e, '52090001') = 0, 'el factor devuelve la factura';
  -- v0.88.0 (AF-61): una factura cedida no es un efecto: vuelve al cliente (430 D / 432 H), no a la 4315
  assert public.mayor(e, c430) = b430 + 1070 and public.mayor(e, '43150001') = 0 and public.mayor(e, '57200001') = b572 + 1050 - 1070,
    'nos carga lo adelantado; la deuda vuelve al cliente (430)';
  raise notice 'OK  · 3-4. factoring sin recurso (baja) y con recurso (432/5209; cobro y devolución)';
end $$;

-- 5. Auditor y SEG-35
do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); cli uuid := (select v from public.ctx where k = 'cliente');
        f9 uuid; l9 uuid; r record;
begin
  f9 := public.factura(e, 'sale', cli, '2026-03-20', '[{"account_no":"70500001","amount":100,"tax_code":"IGIC7"}]');
  l9 := public.efecto(e, 'receivable', 'bill', 'L-9', cli, '2026-03-20', '2026-04-20', jsonb_build_array(jsonb_build_object('invoice_id', f9, 'amount', 107)));
  select * into r from erp.run_audit_checks(e, 2026, '2026-04-10') x where x.code = 'bills_overdue';
  assert r.status = 'ok', 'antes del vencimiento, nada que avisar';
  select * into r from erp.run_audit_checks(e, 2026, '2026-06-30') x where x.code = 'bills_overdue';
  assert r.status = 'warning' and r.items = 1 and r.details->0->>'bill_no' = 'L-9', 'la letra vencida en cartera';
  raise notice 'OK  · 5. auditor: efectos vencidos sin su paso';
end $$;
do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); st uuid;
begin
  st := erp.generate_practice_statement(e, '57200001', '2026-03-01', '2026-03-31', 7);
  assert public.falla(format('select erp.post_bank_line(%L, %L)',
           (select id from erp.bank_statement_lines where statement_id = st and match_id is null limit 1), '52080001'), 'own module'),
    'SEG-35: la conciliación no registra contra la 5208';
  raise notice 'OK  · SEG-35: la 5208/5209 y la 239/209, por su módulo';
end $$;

-- ---------- 6. Otro usuario ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$
declare e uuid := (select v from public.ctx where k = 'empresa');
begin
  assert not exists (select 1 from erp.bills_risk(e)), 'no ve el riesgo';
  assert public.falla(format('select erp.discount_bills(%L, %L, %L, %L, %s)', e, '57200001', '2026-06-01', array[(select v from public.ctx where k = 'l1')], 1),
         'No permission'), 'ni descuenta';
  assert public.falla(format('select erp.factor_invoices(%L)', jsonb_build_object('company_id', e, 'bill_no', 'X')), 'No permission'), 'ni cede facturas';
  assert public.falla(format('select erp.settle_bill(%L, %L)', (select v from public.ctx where k = 'fc'), '2026-06-01'), 'not found'), 'ni toca el factoring';
  raise notice 'OK  · otro usuario no descuenta ni cede nada';
end $$;

reset role;
\echo '✓ fase 91 · Cartera de efectos II: descuento y factoring'
