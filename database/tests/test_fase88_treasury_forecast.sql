-- =====================================================================
-- PRUEBAS FASE 88 · Tesorería II: la previsión a 13 semanas (migración 0104 · v0.62.1 · ADR 0070)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (03-12-2026; H1 a H6 y G1). Una empresa canaria ficticia con fecha de trabajo 02-12-2026
-- (semana 1: del lunes 30-11 al 06-12; semana 13: hasta el 28-02-2027):
--   1. G1: en modo guiado la caja en negativo se contabiliza (y cash_check dice que no se bloquea); en estricto, no;
--   2. H2: un cliente que tardó 20 días en pagar; su factura que vence el 10-12 cae en la semana 5 con el retraso real
--      y en la 2 al vencimiento; H1: la vencida sin cobrar va aparte (semana 0); la de compra vencida, a la semana 1;
--   3. las cuotas de un préstamo mensual (31-12, 31-01 y 28-02: semanas 5, 9 y 13);
--   4. la nómina de noviembre sin pagar (465, semana 1), su Seguridad Social (31-12) y su IRPF (30-01), y las de
--      diciembre a febrero repetidas, «estimado» (H3); el IGIC del trimestre estimado con 477 − 472 (H6);
--   5. un alquiler manual mensual (H4), el crédito disponible y lo que no deja hacer;
--   6. otro usuario no ve la previsión ni toca las partidas.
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

create or replace function public.semanas(e uuid, linea text, modo text default 'delay') returns text language sql as $$
  select coalesce(string_agg(week_no || ':' || amount || case when estimated then '*' else '' end, ' ' order by week_no, flow_date, amount), '')
  from erp.cash_forecast(e, '2026-12-02', modo) where line = linea;
$$;
grant execute on function public.semanas(uuid, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$
declare e uuid; cli uuid; prov uuid; fa uuid; fb uuid; fc uuid; fd uuid; w uuid; r record; it uuid; c jsonb; net numeric; ss numeric; irpf numeric;
begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Previsión Canaria SL (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('empresa', e);
  perform erp.create_fiscal_year(e, 2026);
  perform erp.setup_taxes(e);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('70500001', 'Prestaciones de servicios'), ('62200001', 'Reparaciones'), ('62100001', 'Arrendamientos'),
    ('57000001', 'Caja'), ('57200001', 'Banco Sur'), ('57200002', 'Banco Norte'), ('52010001', 'Póliza de crédito'),
    ('10000001', 'Capital social')) as s(no, name);
  select partner_id into cli  from erp.create_partner(e, 'customer', 'Cliente Delta (ficticio)', 'B11111119');
  select partner_id into prov from erp.create_partner(e, 'creditor', 'Taller Épsilon (ficticio)', 'B12345674');
  perform erp.save_cash_account(jsonb_build_object('company_id', e, 'account_no', '52010001', 'kind', 'credit_line', 'limit_amount', 20000));
  perform erp.save_cash_account(jsonb_build_object('company_id', e, 'account_no', '57200002', 'kind', 'bank', 'limit_amount', 1000));
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Aportación') returning id into w;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
    (w, e, 1, (select id from erp.gl_accounts where company_id = e and account_no = '57000001'), 100, 0),
    (w, e, 2, (select id from erp.gl_accounts where company_id = e and account_no = '57200001'), 50000, 0),
    (w, e, 3, (select id from erp.gl_accounts where company_id = e and account_no = '10000001'), 0, 50100);
  perform erp.post_entry(w);

  -- ---------- 1. G1: la caja en negativo, solo bloqueada en modo estricto ----------
  fd := public.factura(e, 'purchase', prov, '2026-11-25', '[{"account_no":"62200001","amount":200,"tax_code":"IGIC7"}]');   -- 214
  c := erp.cash_check(e, '57000001', '2026-11-26', 150);
  assert (c->>'warning') = 'cash_negative' and not (c->>'blocked')::boolean and c->>'mode' = 'guided', 'guiado: aviso sin bloqueo ' || c::text;
  perform erp.set_control_mode(e, 'strict');
  assert (erp.cash_check(e, '57000001', '2026-11-26', 150)->>'blocked')::boolean, 'estricto: se bloqueará';
  assert public.falla(format('select public.pago(%L, %L, %L, %L, %L, %L)', e, 'payment', prov, '2026-11-26', '57000001',
           jsonb_build_array(jsonb_build_object('invoice_id', fd, 'amount', 150))), 'blocked for inverse balances'), 'estricto: no se contabiliza';
  perform erp.set_control_mode(e, 'guided');
  perform public.pago(e, 'payment', prov, '2026-11-26', '57000001', jsonb_build_array(jsonb_build_object('invoice_id', fd, 'amount', 150)));
  assert public.saldo(e, '57000001', '2026-11-26') = -50, 'guiado: la caja queda en −50 y saldrá en Saldos al revés';
  assert exists (select 1 from erp.balance_anomalies(e, 2026, null, '2026-11-30') a
                 where a.account_no = '57000001'), 'y Saldos al revés la señala';
  raise notice 'OK  · G1: guiado se contabiliza y se señala; estricto no se contabiliza';

  -- ---------- 2. Cobros y pagos (H1, H2) ----------
  fa := public.factura(e, 'sale', cli, '2026-09-01', '[{"account_no":"70500001","amount":1000,"tax_code":"IGIC7"}]');   -- 1.070
  perform public.pago(e, 'collection', cli, '2026-09-21', '57200001', jsonb_build_array(jsonb_build_object('invoice_id', fa, 'amount', 1070)));
  assert erp.partner_payment_delay(cli) = 20, 'el cliente tardó 20 días';
  fc := public.factura(e, 'sale', cli, '2026-11-20', '[{"account_no":"70500001","amount":500,"tax_code":"IGIC7"}]');    -- 535, vencida
  update erp.business_partners set payment_days = 15 where id = cli;
  fb := public.factura(e, 'sale', cli, '2026-11-25', '[{"account_no":"70500001","amount":2000,"tax_code":"IGIC7"}]');   -- 2.140, vence el 10-12
  assert public.semanas(e, 'collections') = '5:2140.00', 'con el retraso real: el 30-12, semana 5 ' || public.semanas(e, 'collections');
  assert public.semanas(e, 'collections', 'due') = '2:2140.00', 'al vencimiento: el 10-12, semana 2';
  assert public.semanas(e, 'overdue_collections') = '0:535.00', 'la vencida sin cobrar, aparte (H1)';
  assert public.semanas(e, 'payments') = '1:-64.00', 'lo que queda de la compra vencida, a la semana 1';
  raise notice 'OK  · cobros con el retraso real (semana 5) o al vencimiento (2); lo vencido, aparte; los pagos vencidos, ya';

  -- ---------- 3. Un préstamo mensual ----------
  perform erp.loan_create(jsonb_build_object('company_id', e, 'description', 'Préstamo Sur', 'lender', 'Banco Sur (ficticio)',
    'principal', 12000, 'rate', 6, 'periods', 12, 'frequency', 12, 'start_date', '2026-12-01', 'bank_account_no', '57200001'));
  assert public.semanas(e, 'loans') = (select string_agg(((s.due_date - date '2026-11-30') / 7 + 1) || ':' || (-s.payment), ' ' order by s.n)
           from erp.loan_schedule s where s.company_id = e and s.due_date <= '2027-02-28'), 'cuotas: ' || public.semanas(e, 'loans');
  assert public.semanas(e, 'loans') like '5:% 9:% 13:%', 'a fin de mes: 31-12, 31-01 y 28-02 (semanas 5, 9 y 13)';
  raise notice 'OK  · las cuotas del préstamo, en las semanas 5, 9 y 13';

  -- ---------- 4. Nóminas, Seguridad Social, IRPF e IGIC (H3, H6) ----------
  perform erp.save_employee(jsonb_build_object('company_id', e, 'name', 'Ana Ficticia', 'contract_type', 'indefinite', 'hire_date', '2025-03-01',
    'monthly_salary', 2000, 'extra_payments', 2, 'extra_prorated', true, 'irpf_pct', 12));
  select * into r from erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-11-15'));
  select sum(l.credit) filter (where g.account_no like '465%'), sum(l.credit) filter (where g.account_no like '476%'),
         sum(l.credit) filter (where g.account_no like '4751%')
    into net, ss, irpf
  from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
  where l.entry_id = (select entry_id from erp.payroll_runs where id = r.run_id);
  assert public.semanas(e, 'payroll') = format('1:%s 5:%s* 9:%s* 13:%s*', -net, -net, -net, -net), 'nóminas: ' || public.semanas(e, 'payroll');
  assert public.semanas(e, 'social_security') = format('5:%s 9:%s* 13:%s*', -ss, -ss, -ss), 'Seguridad Social: ' || public.semanas(e, 'social_security');
  assert public.semanas(e, 'withholdings') = format('9:%s 9:%s*', -irpf, -irpf), 'IRPF el 30-01: ' || public.semanas(e, 'withholdings');
  assert public.semanas(e, 'tax') = format('9:%s*', -((select sum(l.credit - l.debit) from erp.journal_lines l
           join erp.gl_accounts g on g.id = l.gl_account_id join erp.journal_entries j on j.id = l.entry_id
           where j.company_id = e and j.status = 'posted' and (g.account_no like '477%' or g.account_no like '472%')))),
         'IGIC del trimestre, estimado, el 30-01: ' || public.semanas(e, 'tax');
  raise notice 'OK  · nómina pendiente ya; repetida a fin de mes (estimado); Seguridad Social al mes siguiente; IRPF e IGIC el 30-01';

  -- ---------- 5. Partidas manuales, saldo inicial y crédito ----------
  it := erp.save_forecast_item(jsonb_build_object('company_id', e, 'item_date', '2026-12-05', 'amount', -800,
    'description', 'Alquiler del local', 'repeat', 'monthly'));
  assert public.semanas(e, 'manual') = '1:-800.00 6:-800.00 10:-800.00', 'el alquiler, el 5 de cada mes: ' || public.semanas(e, 'manual');
  perform erp.save_forecast_item(jsonb_build_object('id', it, 'company_id', e, 'item_date', '2026-12-05', 'amount', -800,
    'description', 'Alquiler del local', 'repeat', 'monthly', 'repeat_until', '2027-01-31'));
  assert public.semanas(e, 'manual') = '1:-800.00 6:-800.00', 'hasta enero';
  assert public.falla(format('select erp.save_forecast_item(%L)', jsonb_build_object('company_id', e, 'item_date', '2026-12-05', 'amount', 0,
           'description', 'x')), 'cannot be zero'), 'importe cero, no';
  assert public.falla(format('select erp.save_forecast_item(%L)', jsonb_build_object('company_id', e, 'item_date', '2026-12-05', 'amount', 5,
           'description', ' ')), 'Write what the forecast item is'), 'sin concepto, no';
  assert (select amount from erp.cash_forecast(e, '2026-12-02') where line = 'opening')
       = public.saldo(e, '57000001', '2026-12-02') + public.saldo(e, '57200001', '2026-12-02') + public.saldo(e, '57200002', '2026-12-02'),
         'saldo inicial: caja y bancos';
  assert (select amount from erp.cash_forecast(e, '2026-12-02') where line = 'credit') = 21000, 'crédito: 1.000 de descubierto y 20.000 de póliza';
  assert (select count(*) from erp.cash_forecast(e, '2026-12-02') where week_no > 13 or flow_date > '2027-02-28') = 0, 'nada después de la semana 13';
  raise notice 'OK  · alquiler mensual (y hasta una fecha), saldo inicial de caja y bancos, crédito 21.000';
end $$;

-- ---------- 6. Otro usuario ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$
declare e uuid := (select v from public.ctx where k = 'empresa');
begin
  assert public.falla(format('select * from erp.cash_forecast(%L)', e), 'Not allowed'), 'otro usuario no ve la previsión';
  assert not exists (select 1 from erp.cash_forecast_items), 'ni las partidas';
  assert public.falla(format('select erp.save_forecast_item(%L)', jsonb_build_object('company_id', e, 'item_date', '2026-12-05', 'amount', 5,
           'description', 'x')), 'No permission'), 'ni las crea';
  raise notice 'OK  · otro usuario no ve ni toca nada';
end $$;

reset role;
\echo '✓ fase 88 · Tesorería II: la previsión a 13 semanas'
