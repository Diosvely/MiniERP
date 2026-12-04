-- =====================================================================
-- PRUEBAS FASE 89 · Tesorería III: la conciliación bancaria (migración 0105 · v0.62.2 · ADR 0071)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (04-12-2026; K1 a K5, AF-51 y SEG-34). Una empresa canaria ficticia concilia su Banco Sur:
--   1. noviembre: el extracto de práctica (semilla 42) esconde 5 diferencias: un pago en tránsito, un error de
--      transcripción, una comisión, unos intereses y el cobro de una factura sin registrar;
--   2. el automático empareja lo seguro; la comisión y los intereses (con retención a la 473) se registran desde la
--      conciliación; el cobro, por el módulo de cobros; el error, anulando el pago y haciéndolo bien;
--   3. el estado cuadra; no se cierra con líneas del banco sin explicar; cerrada no se toca; se reabre con motivo;
--   4. diciembre empieza con el saldo de noviembre y trae el pago en tránsito; el auditor (K5) avisa sin conciliar;
--   5. el extracto escrito a mano (K1) y sus controles; los periodos no se solapan;
--   6. AF-51: un anticipo de inmovilizado a la 239, descontado en la misma subcuenta; SEG-34;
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

create or replace function public.linea(st uuid, texto text) returns uuid language sql as $$
  select id from erp.bank_statement_lines where statement_id = st and concept like texto || '%' order by line_no limit 1;
$$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$
declare e uuid; cli uuid; prov uuid; f1 uuid; f2 uuid; p1 uuid; p2 uuid; pay1 uuid; w uuid; st uuid; st2 uuid; st3 uuid;
        rep jsonb; n int; l_fee uuid; l_int uuid; l_col uuid; l_typo uuid; adv uuid; amt numeric;
begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Concilia Canaria SL (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('empresa', e);
  perform erp.create_fiscal_year(e, 2026);
  perform erp.setup_taxes(e);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('70500001', 'Prestaciones de servicios'), ('62200001', 'Reparaciones'), ('62600001', 'Servicios bancarios'),
    ('76900001', 'Otros ingresos financieros'), ('57200001', 'Banco Sur'), ('10000001', 'Capital social'),
    ('23900001', 'Anticipos para inmovilizaciones materiales'), ('21300001', 'Maquinaria')) as s(no, name);
  select partner_id into cli  from erp.create_partner(e, 'customer', 'Cliente Delta (ficticio)', 'B11111119');
  select partner_id into prov from erp.create_partner(e, 'creditor', 'Taller Épsilon (ficticio)', 'B12345674');
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-10-01', 'Aportación') returning id into w;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
    (w, e, 1, (select id from erp.gl_accounts where company_id = e and account_no = '57200001'), 10000, 0),
    (w, e, 2, (select id from erp.gl_accounts where company_id = e and account_no = '10000001'), 0, 10000);
  perform erp.post_entry(w);

  f1 := public.factura(e, 'sale', cli, '2026-11-02', '[{"account_no":"70500001","amount":1000,"tax_code":"IGIC7"}]');   -- 1.070
  f2 := public.factura(e, 'sale', cli, '2026-11-05', '[{"account_no":"70500001","amount":500,"tax_code":"IGIC7"}]');    -- 535, sin cobrar
  p1 := public.factura(e, 'purchase', prov, '2026-11-03', '[{"account_no":"62200001","amount":2000,"tax_code":"IGIC7"}]'); -- 2.140
  p2 := public.factura(e, 'purchase', prov, '2026-11-20', '[{"account_no":"62200001","amount":300,"tax_code":"IGIC7"}]');  -- 321
  perform public.pago(e, 'collection', cli, '2026-11-10', '57200001', jsonb_build_array(jsonb_build_object('invoice_id', f1, 'amount', 1070)));
  pay1 := public.pago(e, 'payment', prov, '2026-11-12', '57200001', jsonb_build_array(jsonb_build_object('invoice_id', p1, 'amount', 2140)));
  perform public.pago(e, 'payment', prov, '2026-11-28', '57200001', jsonb_build_array(jsonb_build_object('invoice_id', p2, 'amount', 321)));

  -- ---------- 1. El extracto de práctica ----------
  st := erp.generate_practice_statement(e, '57200001', '2026-11-01', '2026-11-30', 42);
  assert (select hidden_differences from erp.bank_statements where id = st) = 5, 'cinco diferencias escondidas';
  assert (select opening_balance from erp.bank_statements where id = st) = 10000, 'apertura: el saldo de la 572 al 31-10';
  assert (select count(*) from erp.bank_statement_lines where statement_id = st) = 5, 'cobro, pago, comisión, intereses y el cobro sin registrar';
  assert not exists (select 1 from erp.bank_statement_lines where statement_id = st and amount = -321), 'el pago del 28-11, en tránsito';
  select amount into amt from erp.bank_statement_lines where statement_id = st and amount not in (1070, -2140, 535)
     and concept not like 'Comisión%' and concept not like 'Liquidación%';
  assert amt in (1007, -2104), 'el error de transcripción, más pequeño y con dos cifras cambiadas: ' || coalesce(amt::text, '—');
  assert public.falla(format('select erp.generate_practice_statement(%L, %L, %L, %L)', e, '57200001', '2026-11-15', '2026-12-15'),
         'already a bank statement'), 'los periodos no se solapan';
  raise notice 'OK  · el extracto de práctica: 5 diferencias (tránsito, error, comisión, intereses y cobro); no se solapa';
end $$;

do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); st uuid; rep jsonb; n int; amt numeric; pay uuid;
        cli uuid; prov uuid; f2 uuid; p1 uuid; typo uuid; fx uuid; st2 uuid;
begin
  st := (select id from erp.bank_statements where company_id = e);
  cli := (select id from erp.business_partners where company_id = e and name like 'Cliente%');
  prov := (select id from erp.business_partners where company_id = e and name like 'Taller%');
  -- ---------- 2. Emparejar y registrar ----------
  n := erp.auto_match(st);
  assert n = 1, 'el automático empareja el único movimiento seguro (el otro tiene el error): ' || n;
  rep := erp.reconciliation_report(st);
  assert (rep->>'bank_unmatched')::int = 4 and (rep->>'balanced')::boolean, 'cuadra, pero quedan 4 líneas del banco ' || rep::text;
  assert public.falla(format('select erp.close_reconciliation(%L)', st), 'statement lines without a match'), 'no se cierra con el banco sin explicar';
  assert public.falla(format('select erp.post_bank_line(%L, %L)', public.linea(st, 'Comisión'), '57200001'), 'own module'), 'otra 57, no';
  perform erp.post_bank_line(public.linea(st, 'Comisión'), '62600001');
  perform erp.post_bank_line(public.linea(st, 'Liquidación'), '76900001', 19);
  assert exists (select 1 from erp.gl_accounts where company_id = e and account_no like '473%'), 'la retención, a la 473';
  assert public.mayor(e, '76900001') = -round((select amount from erp.bank_statement_lines where id = public.linea(st, 'Liquidación')) / 0.81, 2),
         'el ingreso, por el bruto';
  -- el cobro sin registrar: por el módulo de cobros, y el automático lo empareja
  f2 := (select id from erp.invoices where company_id = e and invoice_type = 'sale' order by invoice_date desc limit 1);
  perform public.pago(e, 'collection', cli, '2026-11-28', '57200001', jsonb_build_array(jsonb_build_object('invoice_id', f2, 'amount', 535)));
  assert erp.auto_match(st) = 1, 'el cobro, emparejado';
  -- el error: se anula el pago mal apuntado y se hace bien
  select amount into amt from erp.bank_statement_lines where statement_id = st and match_id is null;
  typo := (select id from erp.bank_statement_lines where statement_id = st and match_id is null);
  if amt < 0 then
    pay := (select id from erp.payments where company_id = e and payment_date = '2026-11-12');
    p1 := (select id from erp.invoices where company_id = e and invoice_type = 'purchase' order by invoice_date limit 1);
    perform erp.cancel_payment(pay, '2026-11-12', 'Importe mal apuntado');
    perform public.pago(e, 'payment', prov, '2026-11-12', '57200001', jsonb_build_array(jsonb_build_object('invoice_id', p1, 'amount', -amt)));
  else
    pay := (select id from erp.payments where company_id = e and payment_date = '2026-11-10');
    fx := (select id from erp.invoices where company_id = e and invoice_type = 'sale' order by invoice_date limit 1);
    perform erp.cancel_payment(pay, '2026-11-10', 'Importe mal apuntado');
    perform public.pago(e, 'collection', cli, '2026-11-10', '57200001', jsonb_build_array(jsonb_build_object('invoice_id', fx, 'amount', amt)));
  end if;
  assert erp.auto_match(st) = 1, 'el pago bien hecho, emparejado';
  -- el pago anulado y su contraasiento se emparejan entre sí (sin línea del banco)
  perform erp.match_lines(st, '{}', (select array_agg(l.journal_line_id) from erp.statement_ledger(st) l
                                     where l.match_id is null and abs(l.amount) = abs(case when amt < 0 then 2140 else 1070 end)));
  assert public.falla(format('select erp.match_lines(%L, %L, %L)', st, '{}',
           (select array_agg(l.journal_line_id) from erp.statement_ledger(st) l where l.match_id is null)), 'at least one'), 'un apunte solo, no';
  raise notice 'OK  · automático, comisión y intereses desde aquí, el cobro por su módulo y el error corregido';

  -- ---------- 3. El estado y el cierre ----------
  rep := erp.reconciliation_report(st);
  assert (rep->>'bank_unmatched')::int = 0 and (rep->>'ledger_unmatched')::int = 1 and (rep->>'ledger_out_pending')::numeric = -321,
         'solo queda el pago en tránsito ' || rep::text;
  assert (rep->>'books')::numeric = public.saldo(e, '57200001', '2026-11-30')
     and (rep->>'adjusted')::numeric = (rep->>'bank_closing')::numeric - 321 and (rep->>'balanced')::boolean, 'banco − tránsito = 572';
  assert (select status from erp.run_audit_checks(e, 2026, '2026-11-30') where code = 'bank_reconciliation') = 'warning', 'K5: sin conciliar, aviso';
  perform erp.close_reconciliation(st);
  assert (select status from erp.run_audit_checks(e, 2026, '2026-11-30') where code = 'bank_reconciliation') = 'ok', 'K5: conciliado';
  assert public.falla(format('select erp.auto_match(%L)', st), 'is closed'), 'cerrada no se toca';
  assert public.falla(format('select erp.reopen_reconciliation(%L, %L)', st, ' '), 'Write why'), 'reabrir pide motivo';
  perform erp.reopen_reconciliation(st, 'Revisar la comisión');
  assert (select reopen_reason from erp.bank_statements where id = st) = 'Revisar la comisión', 'y queda el motivo';
  assert public.falla(format('select erp.unmatch(%L)', (select match_id from erp.bank_statement_lines where id = public.linea(st, 'Comisión'))),
           'reverse its entry'), 'lo registrado desde aquí se anula en el diario';
  perform erp.close_reconciliation(st);
  raise notice 'OK  · el estado cuadra (banco − tránsito = 572), no se cierra a medias, cerrada no se toca, se reabre con motivo';

  -- ---------- 4. Diciembre ----------
  st2 := erp.generate_practice_statement(e, '57200001', '2026-12-01', '2026-12-31', 7);
  assert (select opening_balance from erp.bank_statements where id = st2) = (select closing_balance from erp.bank_statements where id = st),
         'diciembre empieza donde acabó noviembre';
  assert exists (select 1 from erp.bank_statement_lines where statement_id = st2 and amount = -321 and booking_date = '2026-12-01'),
         'el pago en tránsito llega al banco';
  assert erp.auto_match(st2) >= 1, 'el automático de diciembre';
  assert exists (select 1 from erp.statement_ledger(st2) l where l.amount = -321 and l.match_id is not null),
         'y se empareja con su apunte de noviembre';
  assert (erp.reconciliation_report(st2)->>'opening_ok')::boolean, 'la apertura coincide';
  assert (erp.reconciliation_report(st)->>'ledger_unmatched')::int = 1, 'noviembre, ya cerrada, sigue como se cerró';
  raise notice 'OK  · diciembre: apertura = cierre de noviembre; el tránsito llega y se empareja';
end $$;

do $$
declare e uuid := (select v from public.ctx where k = 'empresa'); st uuid; prov uuid; adv uuid;
begin
  prov := (select id from erp.business_partners where company_id = e and name like 'Taller%');
  -- ---------- 5. A mano o con la plantilla (K1) ----------
  perform erp.create_posting_account(e, '57200002', 'Banco Norte');
  assert public.falla(format('select erp.save_statement(%L)', jsonb_build_object('company_id', e, 'account_no', '57200002',
           'period_from', '2026-11-01', 'period_to', '2026-11-30', 'opening_balance', 0, 'closing_balance', 99,
           'lines', jsonb_build_array(jsonb_build_object('booking_date', '2026-11-05', 'concept', 'Ingreso', 'amount', 100)))),
         'closing balance does not match'), 'el saldo final tiene que cuadrar';
  assert public.falla(format('select erp.save_statement(%L)', jsonb_build_object('company_id', e, 'account_no', '57200002',
           'period_from', '2026-11-01', 'period_to', '2026-11-30',
           'lines', jsonb_build_array(jsonb_build_object('booking_date', '2026-12-05', 'concept', 'Ingreso', 'amount', 100)))),
         'within the period'), 'las fechas, dentro del periodo';
  st := erp.save_statement(jsonb_build_object('company_id', e, 'account_no', '57200002', 'period_from', '2026-11-01',
          'period_to', '2026-11-30', 'opening_balance', 0, 'closing_balance', 100,
          'lines', jsonb_build_array(jsonb_build_object('booking_date', '2026-11-05', 'concept', 'Ingreso', 'amount', 100))));
  assert (select source from erp.bank_statements where id = st) = 'manual', 'a mano';
  perform erp.delete_statement(st);
  assert public.falla(format('select erp.generate_practice_statement(%L, %L, %L, %L)', e, '62200001', '2026-11-01', '2026-11-30'),
         'open bank account'), 'solo cuentas en banco';
  raise notice 'OK  · el extracto a mano cuadra y está dentro del periodo; se borra; solo bancos';

  -- ---------- 6. AF-51 y SEG-34 ----------
  perform erp.create_posting_account(e, '40700001', 'Anticipos a proveedores');
  perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'partner_id', prov,
    'invoice_date', '2026-11-16', 'external_document_no', 'ANT-239', 'is_advance', true,
    'lines', jsonb_build_array(jsonb_build_object('account_no', '23900001', 'amount', 3000, 'tax_code', 'IGIC7'))));
  adv := (select id from erp.invoices where company_id = e and external_document_no = 'ANT-239');
  assert (select account_no from erp.pending_advances(e, prov, 'purchase')) = '23900001', 'AF-51: anticipo de inmovilizado a la 239';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'partner_id', prov,
           'invoice_date', '2026-11-20', 'external_document_no', 'MAQ-1',
           'lines', jsonb_build_array(jsonb_build_object('account_no', '21300001', 'amount', 9000, 'tax_code', 'IGIC7'),
                                      jsonb_build_object('account_no', '40700001', 'amount', 3000, 'tax_code', 'IGIC7', 'advance_invoice_id', adv)))),
         'deducted on account 23900001'), 'se descuenta en la misma subcuenta';
  perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'partner_id', prov,
    'invoice_date', '2026-11-20', 'external_document_no', 'MAQ-1',
    'lines', jsonb_build_array(jsonb_build_object('account_no', '21300001', 'amount', 9000, 'tax_code', 'IGIC7'),
                               jsonb_build_object('account_no', '23900001', 'amount', 3000, 'tax_code', 'IGIC7', 'advance_invoice_id', adv))));
  assert public.mayor(e, '23900001') = 0 and public.mayor(e, '21300001') = 9000, 'la 239 vuelve a cero y la máquina, por su valor';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'partner_id', prov,
           'invoice_date', '2026-11-21', 'external_document_no', 'ANT-X', 'is_advance', true,
           'lines', jsonb_build_array(jsonb_build_object('account_no', '23900001', 'amount', 100, 'tax_code', 'IGIC7', 'advance_invoice_id', adv)))),
         'cannot deduct another advance'), 'SEG-34: una factura de anticipo no descuenta otro';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'partner_id', prov,
           'invoice_date', '2026-11-21', 'external_document_no', 'ANT-Y', 'is_advance', true,
           'lines', jsonb_build_array(jsonb_build_object('account_no', '62200001', 'amount', 100, 'tax_code', 'IGIC7')))),
         'goes to account 407/239/209'), 'el anticipo de compra, a la 407, 239 o 209';
  raise notice 'OK  · AF-51: anticipo de inmovilizado a la 239 y descuento en la misma subcuenta; SEG-34';
end $$;

-- ---------- 7. Otro usuario ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$
declare e uuid := (select v from public.ctx where k = 'empresa');
begin
  assert not exists (select 1 from erp.bank_statements) and not exists (select 1 from erp.bank_statement_lines), 'no ve los extractos';
  assert public.falla(format('select erp.reconciliation_report(%L)', (select id from erp.bank_statements limit 1)), 'not found'), 'ni el estado';
  assert public.falla(format('select erp.generate_practice_statement(%L, %L, %L, %L)', e, '57200001', '2027-01-01', '2027-01-31'),
         'No permission'), 'ni genera extractos';
  raise notice 'OK  · otro usuario no ve ni toca nada';
end $$;

reset role;
\echo '✓ fase 89 · Tesorería III: la conciliación bancaria'
