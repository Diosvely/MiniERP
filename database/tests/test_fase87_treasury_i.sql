-- =====================================================================
-- PRUEBAS FASE 87 · Tesorería I (migración 0103 · v0.62.0 · ADR 0069)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (03-12-2026; G1 a G4). Los casos de La Brújula (datos ficticios), en una empresa canaria:
--   1. las fichas: cada 57 tiene la suya sola (570 caja, 572 banco); la póliza, a mano; no vale una cuenta que no toca;
--   2. la caja (error E1): un pago de 1.712 con 100 en caja: aviso antes (cash_check) y no se registra en ningún modo
--      (la 570 bloquea los saldos al revés desde la v0.13.0); una cuenta corriente pasa su límite: solo aviso;
--   3. el traspaso (error E2): del Banco Sur al Norte deja el descubierto en 0; anularlo lo devuelve;
--   4. el anticipo de un cliente con IGIC (H-007): factura de anticipo a la 438 con su IGIC, cobro, factura final que lo
--      descuenta; la 438 queda a cero, la comprobación del auditor en verde; no se descuenta dos veces ni con otro tipo;
--   5. el historial (H-011): anular un pago vinculado no borra nada y la factura vuelve a pendiente;
--   6. otro usuario no ve nada ni puede traspasar.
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

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$
declare e uuid; cli uuid; prov uuid; fa uuid; ff uuid; fp uuid; p uuid; n int; c jsonb; manual uuid; pl uuid;
begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Tesorería Canaria SL (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('empresa', e);
  perform erp.create_fiscal_year(e, 2026);
  perform erp.setup_taxes(e);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('70500001', 'Prestaciones de servicios'), ('62300001', 'Servicios profesionales'), ('62200001', 'Reparaciones'),
    ('57000001', 'Caja'), ('57200001', 'Banco Sur'), ('57200002', 'Banco Norte'), ('52010001', 'Póliza de crédito'),
    ('43800001', 'Anticipos de clientes'), ('10000001', 'Capital social')) as s(no, name);
  select partner_id into cli  from erp.create_partner(e, 'customer', 'Cliente Delta (ficticio)', 'B11111119');
  select partner_id into prov from erp.create_partner(e, 'creditor', 'Taller Épsilon (ficticio)', 'B12345674');

  -- ---------- 1. Las fichas ----------
  assert (select string_agg(g.account_no || ':' || ca.kind, ',' order by g.account_no) from erp.cash_accounts ca
          join erp.gl_accounts g on g.id = ca.gl_account_id where ca.company_id = e)
       = '57000001:cash,57200001:bank,57200002:bank', 'cada 57 con su ficha, sola (G4); la póliza todavía no';
  perform erp.save_cash_account(jsonb_build_object('company_id', e, 'account_no', '52010001', 'kind', 'credit_line',
    'bank_name', 'Banco Sur (ficticio)', 'limit_amount', 20000));
  perform erp.save_cash_account(jsonb_build_object('company_id', e, 'account_no', '57200002', 'kind', 'bank',
    'bank_name', 'Banco Norte (ficticio)', 'iban', 'es00 0000 0000 0000 0000 0000', 'limit_amount', 1000));
  assert (select iban from erp.cash_accounts ca join erp.gl_accounts g on g.id = ca.gl_account_id
          where g.company_id = e and g.account_no = '57200002') = 'ES0000000000000000000000', 'el IBAN, sin espacios y en mayúsculas';
  assert public.falla(format('select erp.save_cash_account(%L)', jsonb_build_object('company_id', e, 'account_no', '62300001', 'kind', 'bank')),
         'cannot be a bank account'), 'una cuenta de gastos no es un banco';
  assert public.falla(format('select erp.save_cash_account(%L)', jsonb_build_object('company_id', e, 'account_no', '57200001', 'kind', 'cash')),
         'cannot be a cash account'), 'la 572 no es una caja';
  raise notice 'OK  · las fichas: 570 caja, 572 bancos (solas); la póliza 5201, a mano; nada que no toque';

  -- Apertura: 100 en caja, 50.000 en el Sur y 0 en el Norte
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Aportación') returning id into manual;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
    (manual, e, 1, (select id from erp.gl_accounts where company_id = e and account_no = '57000001'), 100, 0),
    (manual, e, 2, (select id from erp.gl_accounts where company_id = e and account_no = '57200001'), 50000, 0),
    (manual, e, 3, (select id from erp.gl_accounts where company_id = e and account_no = '10000001'), 0, 50100);
  perform erp.post_entry(manual);

  -- ---------- 2. La caja (E1) y el límite de la cuenta corriente ----------
  fp := public.factura(e, 'purchase', prov, '2026-12-15', '[{"account_no":"62200001","amount":1600,"tax_code":"IGIC7"}]');   -- 1.712
  c := erp.cash_check(e, '57000001', '2026-12-15', 1712);
  assert (c->>'warning') = 'cash_negative' and (c->>'after')::numeric = -1612, 'aviso: la caja quedaría en −1.612 ' || c::text;
  -- G1: no se registra en ningún modo (la 570 bloquea los saldos al revés desde la v0.13.0)
  assert public.falla(format('select public.pago(%L, %L, %L, %L, %L, %L)', e, 'payment', prov, '2026-12-15', '57000001',
           jsonb_build_array(jsonb_build_object('invoice_id', fp, 'amount', 1712))), 'blocked for inverse balances'),
         'guiado: no se paga en efectivo más de lo que hay';
  perform erp.set_control_mode(e, 'strict');
  assert public.falla(format('select public.pago(%L, %L, %L, %L, %L, %L)', e, 'payment', prov, '2026-12-15', '57000001',
           jsonb_build_array(jsonb_build_object('invoice_id', fp, 'amount', 1712))), 'blocked for inverse balances'),
         'estricto: tampoco';
  perform erp.set_control_mode(e, 'guided');
  c := erp.cash_check(e, '57200002', '2026-12-20', 1500);
  assert (c->>'warning') = 'over_limit' and (c->>'limit')::numeric = 1000, 'el Norte pasaría su límite de 1.000: aviso (G2)';
  assert (erp.cash_check(e, '57200002', '2026-12-20', 900)->>'warning') is null, 'dentro del límite, nada';
  raise notice 'OK  · caja: −1.612 → aviso antes y no se registra en ningún modo; cuenta corriente sobre su límite: solo aviso';

  -- ---------- 3. Traspasos (E2) ----------
  p := public.pago(e, 'payment', prov, '2026-12-15', '57200002', jsonb_build_array(jsonb_build_object('invoice_id', fp, 'amount', 1712)));
  assert public.saldo(e, '57200002', '2026-12-31') = -1712, 'el Norte paga sin fondos: descubierto';
  select transfer_id, entry_no into p, n from erp.post_cash_transfer(jsonb_build_object('company_id', e, 'transfer_date', '2026-12-16',
    'from_account_no', '57200001', 'to_account_no', '57200002', 'amount', 1712));
  assert public.saldo(e, '57200002', '2026-12-31') = 0 and public.saldo(e, '57200001', '2026-12-31') = 50000 - 1712,
         'traspaso Sur → Norte: el descubierto, a cero';
  assert (select description from erp.cash_transfers where id = p) = 'Traspaso 57200001 → 57200002';
  assert public.falla(format('select erp.post_cash_transfer(%L)', jsonb_build_object('company_id', e, 'transfer_date', '2026-12-16',
           'from_account_no', '57200001', 'to_account_no', '57200001', 'amount', 1)), 'two different accounts'), 'a sí misma, no';
  assert public.falla(format('select erp.post_cash_transfer(%L)', jsonb_build_object('company_id', e, 'transfer_date', '2026-12-16',
           'from_account_no', '62300001', 'to_account_no', '57200001', 'amount', 1)), 'active cash account'), 'desde un gasto, no';
  assert public.falla(format('select erp.post_cash_transfer(%L)', jsonb_build_object('company_id', e, 'transfer_date', '2026-12-16',
           'from_account_no', '57000001', 'to_account_no', '57200001', 'amount', 500)), 'blocked for inverse balances'),
         'sacar de la caja lo que no hay, tampoco';
  -- disponer de la póliza y anular un traspaso
  perform erp.post_cash_transfer(jsonb_build_object('company_id', e, 'transfer_date', '2026-12-17',
    'from_account_no', '52010001', 'to_account_no', '57200002', 'amount', 3000));
  assert public.mayor(e, '52010001') = -3000, 'la póliza dispuesta: 3.000 acreedora';
  n := erp.cancel_cash_transfer(p, '2026-12-18', 'Error');
  assert public.saldo(e, '57200002', '2026-12-31') = 3000 - 1712, 'anulado el traspaso, vuelve el descubierto (tapado por la póliza)';
  assert public.falla(format('select erp.cancel_cash_transfer(%L)', p), 'already cancelled');
  raise notice 'OK  · traspasos: Sur → Norte tapa el descubierto; póliza dispuesta; anulación con contraasiento';

  -- ---------- 4. Anticipo de un cliente con IGIC (H-007) ----------
  fa := (select invoice_id from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli,
          'invoice_date', '2026-11-02', 'description', 'Anticipo del 30 %', 'is_advance', true,
          'lines', '[{"account_no":"43800001","amount":3000,"tax_code":"IGIC7"}]'::jsonb)));
  assert (select is_advance from erp.invoices where id = fa) and (select total_amount from erp.invoices where id = fa) = 3210,
         'factura de anticipo: 3.000 + 210 de IGIC devengado';
  assert public.mayor(e, '43800001') = -3000, 'la 438 acreedora por la base';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli,
           'invoice_date', '2026-11-02', 'description', 'x', 'is_advance', true,
           'lines', '[{"account_no":"70500001","amount":10,"tax_code":"IGIC7"}]'::jsonb)), 'goes to account 438'),
         'un anticipo no va a ventas';
  perform public.pago(e, 'collection', cli, '2026-11-03', '57200001', jsonb_build_array(jsonb_build_object('invoice_id', fa, 'amount', 3210)));
  assert (select pending from erp.pending_advances(e, cli)) = 3000, 'pendiente de descontar: 3.000';
  assert (select account_no from erp.pending_advances(e, cli)) like '438%', 'la cuenta del anticipo para descontarlo';
  -- La factura final: 10.000 de servicio, descontado el anticipo
  ff := (select invoice_id from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli,
          'invoice_date', '2026-12-01', 'description', 'Servicio completo',
          'lines', jsonb_build_array(jsonb_build_object('account_no', '70500001', 'amount', 10000, 'tax_code', 'IGIC7'),
                                     jsonb_build_object('account_no', '43800001', 'amount', 3000, 'tax_code', 'IGIC7',
                                                        'advance_invoice_id', fa)))));
  assert (select total_base from erp.invoices where id = ff) = 7000 and (select total_amount from erp.invoices where id = ff) = 7490,
         'final: 10.000 − 3.000 = 7.000 de base, 490 de IGIC: 7.490 a cobrar';
  assert public.mayor(e, '43800001') = 0, 'la 438, a cero';
  assert public.mayor(e, '70500001') = -10000, 'la venta, entera: 10.000';
  assert not exists (select 1 from erp.pending_advances(e, cli)), 'nada pendiente de descontar';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli,
           'invoice_date', '2026-12-02', 'description', 'x', 'lines', jsonb_build_array(
             jsonb_build_object('account_no', '70500001', 'amount', 5000, 'tax_code', 'IGIC7'),
             jsonb_build_object('account_no', '43800001', 'amount', 1, 'tax_code', 'IGIC7', 'advance_invoice_id', fa)))), 'left to deduct'),
         'no se descuenta dos veces';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli,
           'invoice_date', '2026-12-02', 'description', 'x', 'lines', jsonb_build_array(
             jsonb_build_object('account_no', '70500001', 'amount', 5000, 'tax_code', 'IGIC7'),
             jsonb_build_object('account_no', '43800001', 'amount', 1, 'tax_code', 'IGIC3', 'advance_invoice_id', fa)))), 'same tax code'),
         'ni con otro tipo de IGIC';
  assert (select status from erp.run_audit_checks(e, 2026) where code = 'advances_ledger') = 'ok', 'el auditor, en verde';
  raise notice 'OK  · anticipo con IGIC: 3.000 + 210 → cobrado → descontado en la final (7.000 + 490); la 438 a cero';

  -- ---------- 5. El historial (H-011) ----------
  fp := public.factura(e, 'purchase', prov, '2026-12-20', '[{"account_no":"62300001","amount":100,"tax_code":"IGIC7"}]');   -- 107
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-12-21', 'Pago a mano') returning id into manual;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
    (manual, e, 1, (select gl_account_id from erp.business_partners where id = prov), 107, 0),
    (manual, e, 2, (select id from erp.gl_accounts where company_id = e and account_no = '57200001'), 0, 107);
  perform erp.post_entry(manual);
  pl := erp.link_payment(jsonb_build_object('company_id', e, 'entry_id', manual, 'partner_id', prov,
          'applications', jsonb_build_array(jsonb_build_object('invoice_id', fp, 'amount', 107))));
  assert (select status from erp.open_items(e, '2026-12-31') where invoice_id = fp) = 'paid';
  perform erp.cancel_payment(pl, '2026-12-22', 'Vinculado a la factura equivocada');
  assert exists (select 1 from erp.payments where id = pl and cancelled_on = '2026-12-22' and cancel_reason = 'Vinculado a la factura equivocada'),
         'el pago anulado sigue ahí, con fecha y motivo';
  assert (select unapplied_on from erp.payment_applications where payment_id = pl and invoice_id = fp) = '2026-12-21',
         'la aplicación, desaplicada (desde la fecha del pago: el vínculo era un error)';
  assert (select status from erp.open_items(e, '2026-12-31') where invoice_id = fp) <> 'paid', 'la factura vuelve a pendiente';
  assert (select cancelled_on from erp.v_payments where id = pl) = '2026-12-22', 'y la lista lo enseña';
  pl := erp.link_payment(jsonb_build_object('company_id', e, 'entry_id', manual, 'partner_id', prov,
          'applications', jsonb_build_array(jsonb_build_object('invoice_id', fp, 'amount', 107))));
  assert (select status from erp.open_items(e, '2026-12-31') where invoice_id = fp) = 'paid', 'se puede volver a vincular bien';
  raise notice 'OK  · H-011: anular un vínculo no borra nada; la factura vuelve a pendiente y se puede volver a vincular';
end $$;

-- ---------- 6. Otro usuario no ve nada ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$
declare e uuid := (select v from public.ctx where k = 'empresa');
begin
  assert not exists (select 1 from erp.cash_accounts where company_id = e), 'no ve las fichas';
  assert not exists (select 1 from erp.cash_transfers where company_id = e), 'ni los traspasos';
  assert public.falla(format('select erp.post_cash_transfer(%L)', jsonb_build_object('company_id', e, 'transfer_date', '2026-12-16',
           'from_account_no', '57200001', 'to_account_no', '57200002', 'amount', 1)), 'No permission'), 'ni puede traspasar';
  assert public.falla(format('select erp.cash_check(%L, %L, %L, 1)', e, '57000001', '2026-12-31'), 'Not allowed'), 'ni mirar la caja';
  raise notice 'OK  · otro usuario no ve ni toca la tesorería de otra empresa';
end $$;
