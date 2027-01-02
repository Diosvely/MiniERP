-- =====================================================================
-- PRUEBAS FASE 114 · Financiera III: moneda extranjera (plan PYMES)
-- (migración 0130 · v0.91.0 · ADR 0102)
-- ---------------------------------------------------------------------
-- Diseño v0.91.0 (20-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo»:
--   1. venta 9.090,91; cobro parcial 5.714,29 con baja de 5.454,55 y 259,74 a la 768; compra 4.716,98; anticipo
--      1.869,16; pago 4.807,69 con 90,71 a la 668;
--   2. cierre (erp.fx_year_end): +67,34 a la 768; el cliente queda en 3.703,70 y su tipo en libros en 1,08; el anticipo
--      (407) sigue en 1.869,16; el paso 12 del asistente pasa de pendiente a hecho;
--   3. totales de 2026: 768 = 327,08, 668 = 90,71, banco −962,56 (queda en 1.755,28);
--   4. un cobro posterior al cierre (prueba, no del caso): 4.000 USD a 1,12 = 3.571,43, baja de 3.703,70 y 132,27 a la
--      668 (usa el tipo en libros puesto al día, no el inicial);
--   5. errores: un cobro en USD a una factura en euros, uno en euros a una en USD, cambiar la divisa de una factura,
--      cobrar más de lo pendiente, cierre sin tipo, cierre dos veces, anular suelto el asiento del cierre;
--   6. regresión: una factura y un cobro en euros dan lo mismo que antes (tipo 1, sin diferencias);
--   7. RLS: otra empresa no ve las puestas al día ni las facturas; el borrado completo deja 0 filas.
-- La conversión y la diferencia como funciones puras las comprueba Vitest (tests/fx.test.js).
--   v0.92.0 · AF-131: un anticipo en divisa, con aviso (5 bis). Desde la v1.21.12 vale lo que pasa por el banco (ADR 0143).
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'fabrica@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 5)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create table public.num (k text primary key, v numeric);
grant all on public.num to authenticated;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
grant execute on function public.falla(text, text) to authenticated;
-- Saldo de las subcuentas que empiezan por un prefijo (Debe − Haber), en una empresa, entre dos fechas
create or replace function public.saldo(e uuid, pref text, hasta date default '2026-12-31', desde date default '2000-01-01') returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id where j.company_id = e and j.status = 'posted' and g.account_no like pref || '%'
    and j.posting_date between desde and hasta;
$$;
-- Las líneas de los asientos de un día cuya descripción encaja: «cuenta D importe · cuenta H importe» (cuenta a 3 cifras)
create or replace function public.lineas(e uuid, fecha date, descr text) returns text language sql as $$
  select string_agg(left(g.account_no, 3) || case when l.debit > 0 then ' D ' || l.debit else ' H ' || l.credit end, ' · ' order by j.entry_no, l.line_no)
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.posting_date = fecha and j.description ilike descr;
$$;
grant execute on function public.saldo(uuid, text, date, date), public.lineas(uuid, date, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, completo ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e),
    ('CU', (select id from erp.business_partners where company_id = e and name = 'Hot Sauce Imports (ficticio)')),
    ('SP', (select id from erp.business_partners where company_id = e and name = 'Spice Traders (ficticio)')),
    ('CH', (select id from erp.business_partners where company_id = e and name = 'Chili Growers Co. (ficticio)')),
    ('FV', (select id from erp.invoices where company_id = e and currency_code = 'USD' and invoice_type = 'sale')),
    ('FC', (select id from erp.invoices where company_id = e and currency_code = 'USD' and invoice_type = 'purchase' and not is_advance)),
    ('FA', (select id from erp.invoices where company_id = e and currency_code = 'USD' and is_advance));
  assert (select count(*) from erp.invoices where company_id = e and currency_code = 'USD') = 3, 'tres facturas en dólares';
  assert (select count(distinct n) from erp.case_entries where company_id = e and n between 50 and 54) = 5, 'pasos 50 a 54 del caso';
  assert (select checklist_code from erp.case_steps where case_key = 'salsas_laurisilva' and n = 55) = 'fx_differences', 'el paso 55 va con el asistente';
  assert (select count(*) from erp.business_partners where company_id = e and name like '%(ficticio)' and tax_territory = 'non_eu') = 3,
    'las tres empresas extranjeras llevan «(ficticio)»';
  assert not exists (select 1 from erp.invoice_fx_revaluations where company_id = e), 'el 31-12 lo hace quien estudia';
  insert into public.num values ('entries', (select count(*) from erp.journal_entries where company_id = e));
  perform erp.fx_case_salsas(e);
  assert (select count(*) from erp.journal_entries where company_id = e) = (select v from public.num where k = 'entries'), 'se puede cargar dos veces';
end $$;

-- ---------- 1. Las operaciones del año ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); i erp.invoices; begin
  -- Venta
  select * into i from erp.invoices where id = (select v from public.ctx where k = 'FV');
  assert i.currency_code = 'USD' and i.fx_rate = 1.10 and i.book_fx_rate = 1.10 and i.total_amount_fc = 10000, 'venta: 10.000 USD a 1,10';
  assert i.total_amount = 9090.91 and i.total_tax = 0, 'venta: 9.090,91, exenta';
  assert public.lineas(e, '2026-09-15', 'Exportación de salsas%') = '701 H 9090.91 · 430 D 9090.91', 'venta: 430 D / 701 H 9.090,91';
  assert (select tax_code from erp.invoice_tax_lines where invoice_id = i.id) = 'IGIC_EXP', 'exportación exenta';
  -- Cobro parcial
  assert public.lineas(e, '2026-10-15', 'Cobro factura%Hot Sauce%') = '572 D 5714.29 · 430 H 5454.55 · 768 H 259.74',
    'cobro: 572 D 5.714,29 / 430 H 5.454,55 · 768 H 259,74';
  assert (select amount || '/' || amount_fc || '/' || currency_code || '/' || fx_rate from erp.payments
          where company_id = e and payment_date = '2026-10-15') = '5714.29/6000.00/USD/1.050000', 'el cobro guarda divisa, tipo y euros del banco';
  assert (select amount || '/' || amount_fc || '/' || fx_difference from erp.payment_applications
          where invoice_id = (select v from public.ctx where k = 'FV')) = '5454.55/6000.00/259.74', 'la aplicación: baja, divisa y diferencia';
  -- Compra
  select * into i from erp.invoices where id = (select v from public.ctx where k = 'FC');
  assert i.total_amount = 4716.98 and i.total_amount_fc = 5000 and i.fx_rate = 1.06, 'compra: 5.000 USD a 1,06 = 4.716,98';
  assert public.lineas(e, '2026-11-15', 'Especias%') = '601 D 4716.98 · 400 H 4716.98', 'compra: 601 D / 400 H 4.716,98';
  -- Anticipo
  select * into i from erp.invoices where id = (select v from public.ctx where k = 'FA');
  assert i.total_amount = 1869.16 and i.fx_rate = 1.07, 'anticipo: 2.000 USD a 1,07 = 1.869,16';
  assert public.saldo(e, '407') = 1869.16, 'la 407 queda en 1.869,16';
  assert public.lineas(e, '2026-12-01', 'Pago factura CG-%') = '400 D 1869.16 · 572 H 1869.16', 'el pago del anticipo: sin diferencia';
  -- Pago
  assert public.lineas(e, '2026-12-20', 'Pago factura ST-%') = '400 D 4716.98 · 668 D 90.71 · 572 H 4807.69',
    'pago: 400 D 4.716,98 · 668 D 90,71 / 572 H 4.807,69';
  assert (select pending_fc || '/' || pending_eur from erp.fx_open_items(e, '2026-12-31') where invoice_id = (select v from public.ctx where k = 'FV'))
         = '4000.00/3636.36', 'quedan 4.000 USD por cobrar: 3.636,36 en libros';
  assert (select count(*) from erp.fx_open_items(e, '2026-12-31') where pending_fc <> 0) = 1, 'solo el cliente sigue vivo';
end $$;

-- ---------- 2. El cierre ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; pv record; begin
  assert (select status || '/' || step from erp.closing_checklist(e, 2026) where code = 'fx_differences') = 'pending/12', 'paso 12 pendiente';
  assert (select detail->'currencies' from erp.closing_checklist(e, 2026) where code = 'fx_differences') = '["USD"]', 'pide el tipo del dólar';
  assert (select string_agg(step || ':' || code, ' ' order by step) from erp.closing_checklist(e, 2026) where step >= 11)
         = '11:financial_assets 12:fx_differences 13:audit_checks 14:corporate_tax 15:close', 'los pasos del 11 al 15';
  -- La vista previa, antes de confirmar
  select * into pv from erp.fx_year_end_preview(e, '2026-12-31', '{"USD": 1.08}');
  assert pv.pending_fc = 4000 and pv.book_rate = 1.10 and pv.book_eur = 3636.36 and pv.new_eur = 3703.70 and pv.difference = 67.34 and not pv.done,
    'vista previa: 3.636,36 → 3.703,70, +67,34';
  assert (select count(*) from erp.fx_year_end_preview(e, '2026-12-31', '{}')) = 1
     and (select difference from erp.fx_year_end_preview(e, '2026-12-31', '{}')) is null, 'sin tipo, la vista previa no calcula';
  assert public.falla(format('select erp.fx_year_end(%L, %L, %L::jsonb)', e, '2026-12-31', '{}'), 'closing rate of USD'), 'sin tipo de cierre: error';
  r := erp.fx_year_end(e, '2026-12-31', '{"USD": 1.08}');
  assert (r->>'gain')::numeric = 67.34 and (r->>'loss')::numeric = 0, 'cierre: +67,34';
  assert public.lineas(e, '2026-12-31', 'Diferencias de cambio%') = '430 D 67.34 · 768 H 67.34', 'cierre: 430 D / 768 H 67,34';
  assert (select pending_eur || '/' || book_fx_rate from erp.fx_open_items(e, '2026-12-31') where invoice_id = (select v from public.ctx where k = 'FV'))
         = '3703.70/1.080000', 'el cliente queda en 3.703,70 y el tipo en libros, en 1,08';
  assert (select book_fx_rate from erp.invoices where id = (select v from public.ctx where k = 'FV')) = 1.08, 'la ficha: tipo en libros 1,08';
  assert (select fx_rate from erp.invoices where id = (select v from public.ctx where k = 'FV')) = 1.10, 'el tipo inicial no cambia';
  assert (select pending from erp.open_items(e, '2026-12-31') where invoice_id = (select v from public.ctx where k = 'FV')) = 3703.70,
    'las partidas abiertas (y la antigüedad) ya ven 3.703,70';
  assert public.saldo(e, '407') = 1869.16, 'el anticipo no se reconvierte: sigue en 1.869,16';
  assert (select book_fx_rate from erp.invoices where id = (select v from public.ctx where k = 'FA')) = 1.07, 'ni su tipo';
  assert not exists (select 1 from erp.invoice_fx_revaluations where invoice_id in ((select v from public.ctx where k = 'FA'), (select v from public.ctx where k = 'FC'))),
    'las facturas ya pagadas y el anticipo no se ponen al día';
  assert (select status from erp.closing_checklist(e, 2026) where code = 'fx_differences') = 'done', 'paso 12 hecho';
  assert public.falla(format('select erp.fx_year_end(%L, %L, %L::jsonb)', e, '2026-12-31', '{"USD": 1.08}'), 'already posted'), 'dos veces: error';
  assert public.falla(format('select erp.reverse_entry(%L, %L, %L)', (select entry_id from erp.invoice_fx_revaluations where company_id = e),
    '2026-12-31', 'x'), 'year closing'), 'el asiento del cierre no se anula suelto';
  assert (select string_agg(kind || ':' || difference, ' ' order by event_date) from erp.invoice_fx_history((select v from public.ctx where k = 'FV')))
         = 'invoice:0 collection:259.74 revaluation:67.34', 'la historia de la factura';
  assert not exists (select 1 from erp.run_audit_checks(e, 2026, '2026-12-31') c where c.code = 'controlled'
                     and c.details::text ilike '%Diferencias de cambio%'),
    'el asiento del cierre no cuenta como manual (puede mover la 430, que es controlada)';
end $$;

-- ---------- 3. Totales de 2026 ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert public.saldo(e, '768') = -327.08, '768 = 259,74 + 67,34 = 327,08';
  assert public.saldo(e, '668') = 90.71, '668 = 90,71';
  assert -public.saldo(e, '768') - public.saldo(e, '668') = 236.37, 'resultado financiero neto por el tipo de cambio: +236,37';
  assert (select sum(case when j.description ilike any (array['Cobro factura F-%Hot Sauce%', 'Pago factura CG-%', 'Pago factura ST-%']) then l.debit - l.credit else 0 end)
          from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
          where j.company_id = e and g.account_no = '57200001') = -962.56, 'banco: +5.714,29 − 1.869,16 − 4.807,69 = −962,56';
  assert public.saldo(e, '57200001') = 19750 - 12717.80 - 4314.36 - 962.56, 'el banco queda en 1.755,28 (no en negativo)';
  assert (select balance from erp.v_partners where id = (select v from public.ctx where k = 'CU')) = 3703.70, 'el cliente queda en 3.703,70 €';
  assert (select balance from erp.v_partners where id = (select v from public.ctx where k = 'SP')) = 0, 'el proveedor pagado queda a 0';
end $$;

-- ---------- 4. Un cobro posterior al cierre (prueba, no del caso; se deshace) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); p uuid; begin
  if not exists (select 1 from erp.fiscal_years where company_id = e and year = 2027) then
    perform erp.create_fiscal_year(e, 2027);
  end if;
  select payment_id into p from erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'collection',
    'partner_id', (select v from public.ctx where k = 'CU'), 'payment_date', '2027-01-15', 'cash_account_no', '57200001',
    'currency_code', 'USD', 'fx_rate', 1.12,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', (select v from public.ctx where k = 'FV'), 'amount_fc', 4000))));
  assert public.lineas(e, '2027-01-15', 'Cobro factura%') = '572 D 3571.43 · 668 D 132.27 · 430 H 3703.70',
    'cobro de 2027: 572 D 3.571,43 · 668 D 132,27 / 430 H 3.703,70 (tipo en libros 1,08, no 1,10)';
  assert (select pending_fc || '/' || pending_eur from erp.fx_open_items(e, '2027-12-31') where invoice_id = (select v from public.ctx where k = 'FV'))
         = '0.00/0.00', 'la factura queda cobrada, sin céntimos sueltos';
  assert public.falla(format('select erp.fx_year_end_undo(%L, %L)', e, '2026-12-31'), 'payments in a foreign currency after'),
    'con un cobro posterior, el cierre no se deshace';
  perform erp.cancel_payment(p, '2027-01-15', 'prueba');
  assert (select pending_fc || '/' || pending_eur from erp.fx_open_items(e, '2027-12-31') where invoice_id = (select v from public.ctx where k = 'FV'))
         = '4000.00/3703.70', 'anulado, vuelve a quedar pendiente';
end $$;

-- ---------- 5. Errores ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); eur uuid; cust uuid; begin
  -- Una factura en euros del mismo cliente extranjero
  select invoice_id into eur from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', (select v from public.ctx where k = 'CU'),
    'invoice_date', '2026-12-28', 'lines', jsonb_build_array(jsonb_build_object('account_no', '70100001', 'amount', 100, 'tax_code', 'IGIC_EXP'))));
  assert (select currency_code || '/' || fx_rate || '/' || book_fx_rate || '/' || coalesce(total_amount_fc::text, 'null') from erp.invoices where id = eur)
         = 'EUR/1.000000/1.000000/null', 'en euros: EUR, tipo 1';
  assert public.falla(format('select erp.post_payment(%L::jsonb)', jsonb_build_object('company_id', e, 'payment_type', 'collection',
    'partner_id', (select v from public.ctx where k = 'CU'), 'payment_date', '2026-12-29', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.08,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', eur, 'amount_fc', 50)))), 'is in EUR'), 'un cobro en USD a una factura en euros: error';
  assert public.falla(format('select erp.post_payment(%L::jsonb)', jsonb_build_object('company_id', e, 'payment_type', 'collection',
    'partner_id', (select v from public.ctx where k = 'CU'), 'payment_date', '2026-12-31', 'cash_account_no', '57200001',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', (select v from public.ctx where k = 'FV'), 'amount', 50)))), 'is in USD'),
    'un cobro en euros a una factura en USD: error';
  assert public.falla(format('select erp.post_payment(%L::jsonb)', jsonb_build_object('company_id', e, 'payment_type', 'collection',
    'partner_id', (select v from public.ctx where k = 'CU'), 'payment_date', '2026-12-31', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.08,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', (select v from public.ctx where k = 'FV'), 'amount_fc', 4000.01)))), 'only has 4000.00 USD pending'),
    'cobrar más de lo pendiente: error';
  assert public.falla(format('select erp.post_payment(%L::jsonb)', jsonb_build_object('company_id', e, 'payment_type', 'collection',
    'partner_id', (select v from public.ctx where k = 'CU'), 'payment_date', '2026-12-30', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.08,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', (select v from public.ctx where k = 'FV'), 'amount_fc', 10)))), 'revalued at year end'),
    'un cobro con fecha anterior al cierre ya hecho: error';
  assert public.falla(format('select erp.post_payment(%L::jsonb)', jsonb_build_object('company_id', e, 'payment_type', 'collection',
    'partner_id', (select v from public.ctx where k = 'CU'), 'payment_date', '2026-12-31', 'cash_account_no', '57200001', 'currency_code', 'USD',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', (select v from public.ctx where k = 'FV'), 'amount_fc', 10)))), 'exchange rate of the day'),
    'sin tipo: error';
  assert public.falla(format('select erp.post_invoice(%L::jsonb)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', (select v from public.ctx where k = 'CU'),
    'invoice_date', '2026-12-28', 'currency_code', 'USD', 'lines', jsonb_build_array(jsonb_build_object('account_no', '70100001', 'amount', 100, 'tax_code', 'IGIC_EXP')))),
    'exchange rate of the day'), 'una factura en divisa sin tipo: error';
  assert public.falla(format('select erp.post_invoice(%L::jsonb)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', (select v from public.ctx where k = 'CU'),
    'invoice_date', '2026-12-28', 'currency_code', 'EUR', 'fx_rate', 1.1, 'lines', jsonb_build_array(jsonb_build_object('account_no', '70100001', 'amount', 100, 'tax_code', 'IGIC_EXP')))),
    'rate 1'), 'en euros, el tipo es 1';
  assert public.falla(format('update erp.invoices set currency_code = %L where id = %L', 'GBP', (select v from public.ctx where k = 'FV')), 'permission denied'),
    'desde la web no se puede tocar una factura';
  -- La vista previa de una factura en divisa enseña los euros, y el IGIC va sobre la base en euros
  select partner_id into cust from erp.create_partner(e, 'customer', 'Cliente de Londres (ficticio)', null, 'non_eu');
  assert (select string_agg(account_no || ':' || debit || ':' || credit, ' ' order by line_no)
          from erp.preview_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cust, 'invoice_date', '2026-12-28',
            'currency_code', 'gbp', 'fx_rate', 0.85, 'lines', jsonb_build_array(jsonb_build_object('account_no', '70100001', 'amount', 850, 'tax_code', 'IGIC_EXP'))))
          where line_role <> 'tax_exempt') like '%1000.00%', 'vista previa: 850 GBP a 0,85 = 1.000,00 €';
end $$;

-- Ni siquiera con permisos de escritura sobre la tabla (el disparador lo impide)
reset role;
do $$ begin
  assert public.falla(format('update erp.invoices set currency_code = %L where id = %L', 'GBP', (select v from public.ctx where k = 'FV')), 'cannot be changed'),
    'cambiar la divisa de una factura: error';
  assert public.falla(format('update erp.invoices set book_fx_rate = 2 where id = %L', (select v from public.ctx where k = 'FV')), 'cannot be changed'),
    'ni el tipo en libros a mano';
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- El IGIC, sobre la base en euros (una venta con IGIC 7 % a un cliente de Canarias facturada en dólares)
do $$ declare e uuid := (select v from public.ctx where k = 'E'); c uuid; f uuid; i erp.invoices; begin
  select partner_id into c from erp.create_partner(e, 'customer', 'Cliente canario en dólares (ficticio)', 'B38999991');
  select invoice_id into f from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale',
    'partner_id', c, 'invoice_date', '2026-12-28', 'currency_code', 'USD', 'fx_rate', 1.10,
    'lines', jsonb_build_array(jsonb_build_object('account_no', '70100001', 'amount', 1000, 'tax_code', 'IGIC7'))));
  select * into i from erp.invoices where id = f;
  assert i.total_base = 909.09 and i.total_tax = 63.64 and i.total_amount = 972.73, 'IGIC 7 % sobre 909,09 € = 63,64';
  assert i.total_amount_fc = 1070.00, 'en divisa: 1.000 + 63,64 × 1,10 = 1.070,00 USD';
end $$;

-- ---------- 5 bis. v1.21.12 · ADR 0143 (cambia la AF-131): un anticipo vale lo que salió del banco, con aviso ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); ch uuid := (select v from public.ctx where k = 'CH'); f uuid; r record; begin
  select invoice_id into f from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice',
    'partner_id', ch, 'invoice_date', '2026-12-10', 'external_document_no', 'CG-2026-1210', 'is_advance', true,
    'description', 'Otro anticipo de chiles · 1.000 USD a 1,07 (tipo ficticio)', 'currency_code', 'USD', 'fx_rate', 1.07,
    'lines', jsonb_build_array(jsonb_build_object('account_no', (select g.account_no from erp.gl_accounts g where g.company_id = e
      and g.account_type = 'posting' and g.account_no like '407%' order by g.account_no limit 1), 'amount', 1000, 'tax_code', 'IGIC_NS'))));
  assert (select total_amount from erp.invoices where id = f) = 934.58, 'el anticipo: 1.000 USD a 1,07 = 934,58';
  -- se paga otro día, a otro tipo (1,03): del banco salen 970,87 y eso vale el anticipo
  select * into r from erp.post_payment_fx(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', ch,
    'payment_date', '2026-12-12', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.03,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount_fc', 1000))));
  assert r.warnings @> '[{"code": "advance_at_bank_rate"}]', 'avisa: el anticipo se ajusta al tipo del banco';
  assert (r.warnings->0->>'rate_given')::numeric = 1.03 and (r.warnings->0->>'invoice_rate')::numeric = 1.07, 'con el tipo escrito y el de la factura';
  assert public.lineas(e, '2026-12-12', 'Pago factura CG-2026-1210%') = '400 D 934.58 · 407 D 36.29 · 572 H 970.87', 'la diferencia, al anticipo: ' || public.lineas(e, '2026-12-12', 'Pago factura CG-2026-1210%');
  assert (select fx_difference from erp.payment_applications where invoice_id = f) = 0, 'diferencia 0';
  assert (select amount || '/' || fx_rate from erp.payments where entry_id = (select je.id from erp.journal_entries je where je.company_id = e
          and je.posting_date = '2026-12-12' and je.description ilike 'Pago factura CG-2026-1210%')) = '970.87/1.030000', 'el pago: 970,87 al tipo 1,03';
  -- una factura normal sigue al tipo del día, sin aviso (la regla de siempre)
end $$;

-- ---------- 6. Regresión: en euros, todo igual ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); f uuid; c uuid; begin
  select partner_id into c from erp.create_partner(e, 'customer', 'Cliente en euros (ficticio)', 'B38999983');
  f := erp.case_invoice(e, 'sale', c, '2026-12-28', null, 'Venta en euros',
         '[{"account_no": "70100001", "amount": 1000, "tax_code": "IGIC7"}]');
  assert (select total_amount from erp.invoices where id = f) = 1070, 'una venta en euros: 1.000 + IGIC 70 = 1.070';
  perform erp.case_payment(e, 'collection', c, '2026-12-29', f);
  assert public.lineas(e, '2026-12-29', 'Cobro factura F-%Cliente en euros%') = '572 D 1070.00 · 430 H 1070.00', 'el cobro en euros: sin diferencia';
  assert (select currency_code || '/' || fx_rate || '/' || coalesce(amount_fc::text, 'null') from erp.payments where company_id = e and payment_date = '2026-12-29')
         = 'EUR/1.000000/null', 'el pago en euros: EUR y tipo 1';
  assert (select fx_difference from erp.payment_applications where invoice_id = f) = 0, 'sin diferencia de cambio';
  assert not exists (select 1 from erp.fx_open_items(e, '2026-12-31') where invoice_id = f), 'no sale entre las de divisa';
end $$;

-- ---------- 7. RLS y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.invoice_fx_revaluations where company_id = e), 'RLS: otra empresa no ve las puestas al día';
  assert not exists (select 1 from erp.fx_open_items(e, '2026-12-31')), 'ni las facturas en divisa';
  assert not exists (select 1 from erp.fx_year_end_preview(e, '2026-12-31', '{"USD": 1.08}')), 'ni la vista previa del cierre';
  assert not exists (select 1 from erp.invoice_fx_history((select v from public.ctx where k = 'FV'))), 'ni la historia de la factura';
  assert public.falla(format('select erp.fx_year_end(%L, %L, %L::jsonb)', e, '2026-12-31', '{"USD": 1}'), 'permission'), 'ni hace el cierre';
  assert public.falla(format('select erp.fx_year_end_undo(%L, %L)', e, '2026-12-31'), 'permission'), 'ni lo deshace';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; t text; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  foreach t in array array['invoice_fx_revaluations', 'payment_applications', 'payments', 'invoices'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'borrado: ' || t;
  end loop;
end $$;

\echo '=========== TODAS LAS PRUEBAS DE LA FASE 114 (MONEDA EXTRANJERA) PASARON ==========='
