-- =====================================================================
-- PRUEBAS FASE 118 · Caso 4 de 5: una constructora (migración 0134 · v0.95.0 · ADR 0106)
-- ---------------------------------------------------------------------
-- Diseño v0.95.0 (21-12-2026). Con el caso «Construcciones Jable Oscuro, S. L. (ficticio)»:
--   1. la carga por meses;
--   2. la obra A, sus diez meses: ingreso, certificado y saldo con el cliente; a 31-12, 4309 = 20.000;
--   3. la obra B, sus siete meses: septiembre (ingreso 20.138,89 y provisión de 11.250) y las reversiones de 2.500;
--   4. facturas: la A sin cuota con IGIC_ISP_V, la B con 2.450 de IGIC; retenciones de 35.000, 12.250 y 12.000;
--   5. el año: 963.750 de ingresos, 860.000 de costes, 3.750 de provisión neta y resultado de 3.500; indicadores (§3.5);
--   6. errores: coste previsto en cero, liberar más retención de la que hay, revisar un contrato cerrado y otros;
--   7. las piezas, sueltas, en otra empresa: repetir el mes, rectificar, liberar, pasar a corto plazo y cerrar el contrato;
--   8. el arreglo de erp.create_partner: el siguiente tercero no salta detrás de la 4309 ni de las retenciones;
--   9. «hasta el cierre»: el avance de diciembre es de quien estudia;
--   10. RLS; 11. las funciones puras.
-- v0.96.0 (migración 0135) · AF-142: la inversión del sujeto pasivo pide cliente promotor o contratista y obra de edificación.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'super@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null)
on conflict (user_id) do update set app_role = excluded.app_role, max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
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
-- El movimiento (debe − haber) de una cuenta (prefijo) entre dos fechas, sin la apertura
create or replace function public.mov(e uuid, p text, d1 date, d2 date) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between d1 and d2 and g.account_no like p || '%';
$$;
grant execute on function public.mov(uuid, text, date, date) to authenticated;
-- El saldo (debe − haber) de una cuenta (prefijo) a una fecha, con la apertura
create or replace function public.saldo(e uuid, p text, d date) returns numeric language sql stable as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.posting_date <= d and g.account_no like p || '%';
$$;
grant execute on function public.saldo(uuid, text, date) to authenticated;
create or replace function public.kpi(k jsonb, c text) returns numeric language sql immutable as $$
  select (x->>'value')::numeric from jsonb_array_elements(k->'kpis') x where x->>'code' = c;
$$;
grant execute on function public.kpi(jsonb, text) to authenticated;
-- Un canal de una lista por su código: campo
create or replace function public.canal(l jsonb, c text, campo text) returns numeric language sql immutable as $$
  select (x->>campo)::numeric from jsonb_array_elements(l) x where x->>'code' = c;
$$;
grant execute on function public.canal(jsonb, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. La carga por meses ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('jable_oscuro', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  assert (r->>'left')::int = 11, 'nace con la apertura y enero: faltan 11 meses';
  assert (select name from erp.companies where id = e) = 'Construcciones Jable Oscuro, S. L. (ficticio)', 'el nombre, con «(ficticio)»';
  assert (select count(*) from erp.contracts where company_id = e) = 2, 'dos obras, dos contratos';
  -- v0.96.0 · AF-142: la nave sigue con inversión (el cliente promueve su nave y es edificación); la vivienda, de un particular, no
  assert exists (select 1 from erp.contracts where company_id = e and code = 'OBRAA' and customer_promoter and building_work and tax_code = 'IGIC_ISP_V')
     and exists (select 1 from erp.contracts where company_id = e and code = 'OBRAB' and not customer_promoter and building_work and tax_code = 'IGIC7'), 'AF-142: las dos respuestas de cada obra';
end $$;
select format('select erp.case_continue(%L, 2)', (select v from public.ctx where k = 'E')) from generate_series(1, 6) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert (erp.case_continue(e, 1)->>'left')::int = 0, 'cargado: no queda nada';
  assert not exists (select 1 from erp.case_progress(e) p where p.n not in (2, 11) and p.status <> 'done'), 'todos los pasos con asiento, hechos';
end $$;

-- ---------- 2. La obra A, mes a mes ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); x record; m erp.contract_months; v_from date; v_to date; begin
  for x in select * from (values (3, 40000, 48000, 48000, 70000, -22000), (4, 60000, 72000, 120000, 140000, -20000), (5, 70000, 84000, 204000, 210000, -6000),
      (6, 70000, 84000, 288000, 280000, 8000), (7, 60000, 72000, 360000, 350000, 10000), (8, 30000, 36000, 396000, 420000, -24000),
      (9, 70000, 84000, 480000, 490000, -10000), (10, 70000, 84000, 564000, 560000, 4000), (11, 70000, 84000, 648000, 630000, 18000),
      (12, 60000, 72000, 720000, 700000, 20000)) t(mes, coste, ingreso, acum, cert, saldo) loop
    v_from := make_date(2026, x.mes, 1); v_to := (v_from + interval '1 month')::date - 1;
    select cm.* into m from erp.contract_months cm join erp.contracts c on c.id = cm.contract_id where c.company_id = e and c.code = 'OBRAA' and cm.month = x.mes;
    assert m.income_month = x.ingreso and m.income = x.acum and m.certified = x.cert and m.balance = x.saldo and m.provision = 0, 'obra A, mes ' || x.mes;
    -- y lo mismo en los libros
    assert public.mov(e, '60_00001', v_from, v_to) + public.mov(e, '64_00001', v_from, v_to) = x.coste, 'obra A, coste del mes ' || x.mes;
    assert -public.mov(e, '70500001', v_from, v_to) = x.ingreso, 'obra A, 705 del mes ' || x.mes;
    assert public.saldo(e, '43090001', v_to) = greatest(x.saldo, 0) and -public.saldo(e, '49990001', v_to) = greatest(-x.saldo, 0), 'obra A, saldo con el cliente del mes ' || x.mes;
  end loop;
  assert public.saldo(e, '4309', '2026-12-31') = 20000, 'a 31-12, pendiente de certificar: 20.000';
end $$;

-- ---------- 3. La obra B, mes a mes: en septiembre se ve que va a perder dinero ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); x record; m erp.contract_months; v_from date; v_to date; begin
  for x in select * from (values (6, 30000, 270000, 33333.33, 35000, -1666.67, 0, 0), (7, 40000, 270000, 77777.78, 70000, 7777.78, 0, 0),
      (8, 30000, 270000, 111111.11, 105000, 6111.11, 0, 0), (9, 40000, 320000, 131250, 140000, -8750, 11250, 11250),
      (10, 40000, 320000, 168750, 175000, -6250, 8750, -2500), (11, 40000, 320000, 206250, 210000, -3750, 6250, -2500),
      (12, 40000, 320000, 243750, 245000, -1250, 3750, -2500)) t(mes, coste, previsto, acum, cert, saldo, prov, mueve) loop
    v_from := make_date(2026, x.mes, 1); v_to := (v_from + interval '1 month')::date - 1;
    select cm.* into m from erp.contract_months cm join erp.contracts c on c.id = cm.contract_id where c.company_id = e and c.code = 'OBRAB' and cm.month = x.mes;
    assert m.estimated_cost = x.previsto and m.income = x.acum and m.certified = x.cert and m.balance = x.saldo, 'obra B, mes ' || x.mes;
    assert m.provision = x.prov and m.provision_move = x.mueve, 'obra B, provisión del mes ' || x.mes;
    assert public.mov(e, '60_00002', v_from, v_to) + public.mov(e, '64_00002', v_from, v_to) = x.coste, 'obra B, coste del mes ' || x.mes;
    assert public.saldo(e, '43090002', v_to) = greatest(x.saldo, 0) and -public.saldo(e, '49990002', v_to) = greatest(-x.saldo, 0), 'obra B, saldo con el cliente del mes ' || x.mes;
    assert -public.saldo(e, '4994', v_to) = x.prov, 'obra B, 4994 del mes ' || x.mes;
    assert public.mov(e, '6954', v_from, v_to) = greatest(x.mueve, 0) and -public.mov(e, '79544', v_from, v_to) = greatest(-x.mueve, 0), 'obra B, dotación o reversión del mes ' || x.mes;
  end loop;
  assert -public.mov(e, '70500002', '2026-09-01', '2026-09-30') = 20138.89, 'septiembre: el ingreso del mes es 20.138,89';
  assert -public.saldo(e, '4999', '2026-12-31') = 1250 and -public.saldo(e, '4994', '2026-12-31') = 3750, 'a 31-12: facturado de más 1.250 y provisión 3.750';
  assert (select count(*) from erp.contract_revisions r join erp.contracts c on c.id = r.contract_id where c.company_id = e and c.code = 'OBRAB') = 2, 'el contrato guarda las dos previsiones';
end $$;

-- ---------- 4. Las facturas y las retenciones ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; begin
  assert (select count(*) from erp.v_invoices where company_id = e and contract_code = 'OBRAA' and invoice_type = 'sale') = 10, 'diez certificaciones de la obra A';
  assert not exists (select 1 from erp.v_invoices i join erp.invoice_tax_lines t on t.invoice_id = i.id where i.company_id = e and i.contract_code = 'OBRAA' and i.invoice_type = 'sale'
    and (t.tax_code <> 'IGIC_ISP_V' or t.tax_amount <> 0 or i.total_amount <> 70000 or i.retention_amount <> 3500 or i.amount_due <> 66500 or not i.reverse_charge_sale)),
    'la obra A se factura sin cuota, con IGIC_ISP_V, y el cliente retiene 3.500';
  assert (select count(*) from erp.v_invoices where company_id = e and contract_code = 'OBRAB' and total_tax = 2450 and retention_amount = 1750 and amount_due = 35700) = 7,
    'la obra B lleva 2.450 de IGIC sobre la certificación entera y el cliente retiene 1.750';
  assert public.saldo(e, '43060001', '2026-12-31') = 35000 and public.saldo(e, '43060002', '2026-12-31') = 12250, 'retenido por los clientes: 35.000 y 12.250, a largo plazo';
  assert -public.saldo(e, '4006', '2026-12-31') = 12000, 'retenido a la subcontrata: 12.000';
  r := erp.retentions_list(e, '2026-12-31');
  assert (r->>'receivable')::numeric = 47250 and (r->>'payable')::numeric = 12000 and (r->>'to_reclass')::numeric = 0, 'por cobrar 47.250 y por pagar 12.000';
  assert public.saldo(e, '430', '2026-12-31') = 20000 + 47250 + 2 * 66500 + 2 * 35700, 'el resto de la 430: las dos últimas certificaciones de cada obra';
  -- el libro registro y los modelos
  assert (select sum(tax_base) from erp.v_invoice_register where company_id = e and rate_category = 'reverse_charge_sale' and tax_amount = 0) = 700000, 'en el libro registro, como operación con inversión del sujeto pasivo';
  assert (select amount from erp.tax_form_boxes(e, 2026, 4) where concept like 'Ventas con inversión%') = 210000, '420 del 4T: 210.000 de ventas con inversión, sin cuota';
  assert (select base from erp.tax_form_lines(e, 'IGIC', '2026-10-01', '2026-12-31') where kind = 'out_rate' limit 1) = 35000, 'y no se mezclan con el régimen general';
  assert (select sum(abs(register_difference)) from erp.tax_settlements where company_id = e) = 0 and (select count(*) from erp.tax_settlements where company_id = e and status = 'posted') = 4,
    'cuatro liquidaciones del IGIC, sin diferencias con el libro registro';
end $$;

-- ---------- 5. El año y los indicadores ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); d jsonb; k jsonb; m int; c jsonb; begin
  assert -public.mov(e, '705', '2026-01-01', '2026-12-31') = 963750, 'ingresos: 963.750';
  assert public.mov(e, '60', '2026-01-01', '2026-12-31') + public.mov(e, '64_00001', '2026-01-01', '2026-12-31') + public.mov(e, '64_00002', '2026-01-01', '2026-12-31') = 860000, 'costes de obra: 860.000';
  assert public.mov(e, '6954', '2026-01-01', '2026-12-31') + public.mov(e, '79544', '2026-01-01', '2026-12-31') = 3750, 'provisión neta: 11.250 − 7.500 = 3.750';
  assert public.mov(e, '626', '2026-01-01', '2026-12-31') = 500, 'comisión del aval: 500';
  d := erp.departmental_pl(e, 2026);
  assert public.canal(d->'departments', 'OBRAA', 'result') = 120000 and public.canal(d->'departments', 'OBRAB', 'result') = -20000, 'margen: +120.000 y −20.000';
  assert public.canal(d->'departments', 'ESTR', 'result') = -96500, 'estructura: 96.500';
  assert (d#>>'{totals,result}')::numeric = 3500 and (d#>>'{totals,balanced}')::boolean and (d#>>'{totals,unassigned}')::numeric = 0, 'resultado del año: 3.500 = PyG';
  for m in 1..12 loop
    assert (erp.departmental_pl(e, 2026, m)#>>'{totals,balanced}')::boolean, 'el mes ' || m || ' cuadra con la PyG';
  end loop;
  -- §3.5 · los indicadores a 31-12
  c := erp.contracts_month(e, 2026, 12)->'contracts';
  assert public.canal(c, 'OBRAA', 'progress') = 60 and public.canal(c, 'OBRAA', 'cost_to_finish') = 400000 and public.canal(c, 'OBRAA', 'backlog') = 480000
     and public.canal(c, 'OBRAA', 'expected_margin_pct') = 16.67 and public.canal(c, 'OBRAA', 'balance') = 20000 and public.canal(c, 'OBRAA', 'actual_margin') = 120000, 'obra A: 60 %, 400.000, 480.000, 16,67 % y 20.000';
  assert public.canal(c, 'OBRAB', 'progress') = 81.25 and public.canal(c, 'OBRAB', 'cost_to_finish') = 60000 and public.canal(c, 'OBRAB', 'backlog') = 56250
     and public.canal(c, 'OBRAB', 'expected_margin_pct') = -6.67 and public.canal(c, 'OBRAB', 'balance') = -1250 and public.canal(c, 'OBRAB', 'actual_margin') = -20000, 'obra B: 81,25 %, 60.000, 56.250, −6,67 % y −1.250';
  k := erp.sector_kpis(e, 2026, 12);
  assert k->>'template' = 'construction' and public.kpi(k, 'backlog') = 536250 and public.kpi(k, 'cost_to_finish') = 460000, 'cartera pendiente: 536.250';
  assert public.kpi(k, 'to_certify') = 20000 and public.kpi(k, 'over_certified') = 1250 and public.kpi(k, 'retained_receivable') = 47250 and public.kpi(k, 'retained_payable') = 12000, 'saldos con los clientes y retenciones';
  assert public.kpi(k, 'expected_margin') = 12.00 and (k#>>'{facts,result}')::numeric = 3500, 'margen previsto de las dos obras: 180.000 de 1.500.000';
  -- lo contabilizado cuadra con su módulo
  assert not exists (select 1 from erp.run_audit_checks(e, 2026) q where q.code in ('vat_output', 'vat_input', 'partners', 'tax_quota', 'adjustments_ledger', 'provisions_ledger') and q.status <> 'ok'),
    'libro registro, terceros, 4309, 4994 y 4999: todo cuadra';
  assert not exists (select 1 from erp.integrity_checks(e, 2026) q where q.status not in ('ok', 'n/a')), 'las comprobaciones de integridad, en verde';
end $$;

-- ---------- 6. Errores ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); a uuid; b uuid; cli uuid; p jsonb; begin
  select id, partner_id into a, cli from erp.contracts where company_id = e and code = 'OBRAA';
  select id into b from erp.contracts where company_id = e and code = 'OBRAB';
  p := jsonb_build_object('company_id', e, 'code', 'OBRAC', 'name', 'Otra obra', 'partner_id', cli, 'price', 1000, 'estimated_cost', 800, 'start_date', '2026-01-01', 'end_date', '2026-12-31', 'tax_code', 'IGIC7');
  assert public.falla(format('select erp.save_contract(%L)', p || '{"estimated_cost": 0}'), 'estimated cost must be greater than zero'), 'coste previsto en cero';
  assert public.falla(format('select erp.save_contract(%L)', p || '{"price": 0}'), 'price of the contract'), 'precio en cero';
  assert public.falla(format('select erp.save_contract(%L)', p || '{"end_date": "2025-12-31"}'), 'start and the end'), 'acaba antes de empezar';
  assert public.falla(format('select erp.save_contract(%L)', p || '{"code": "OBRAA"}'), 'already used'), 'código repetido';
  assert public.falla(format('select erp.save_contract(%L)', p || '{"cost_accounts": ["695"]}'), 'groups of expenses'), 'una provisión no es un coste de obra';
  assert public.falla(format('select erp.contract_revise(%L, 0, %L)', a, '2027-01-15'), 'greater than zero'), 'revisar a cero';
  assert public.falla(format('select erp.contract_revise(%L, 500000, %L)', a, '2027-01-15'), 'already spent'), 'revisar por debajo de lo gastado';
  assert public.falla(format('select erp.contract_revise(%L, 1100000, %L)', a, '2026-12-15'), 'already has its contracts calculated'), 'revisar dentro de un mes ya calculado';
  assert public.falla(format('select erp.contract_month_end(%L, 2026, 11)', e), 'later month'), 'calcular un mes con otro posterior ya calculado';
  assert public.falla(format('select erp.contract_certify(%L)', jsonb_build_object('contract_id', a, 'date', '2026-12-31', 'amount', 500000.01)), 'already certified'), 'certificar más que el precio';
  assert public.falla(format('select erp.contract_close(%L, %L)', a, '2026-12-31'), 'not finished'), 'cerrar una obra a medias';
  p := jsonb_build_object('company_id', e, 'side', 'sale', 'partner_id', cli, 'date', '2026-12-31');
  assert public.falla(format('select erp.release_retention(%L)', p || '{"amount": 35000.01}'), 'Only 35000.00 is retained'), 'liberar más retención de la que hay';
  assert public.falla(format('select erp.release_retention(%L)', p || '{"amount": 0}'), 'greater than zero'), 'liberar cero';
  -- la inversión del sujeto pasivo, solo en ventas; y la certificación, solo a la cuenta de su contrato
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'partner_id', (select id from erp.business_partners where company_id = e and vat_registration_no = 'B38241022'),
    'external_document_no', 'X-1', 'invoice_date', '2026-12-31', 'lines', '[{"account_no": "60100001", "amount": 10, "tax_code": "IGIC_ISP_V"}]'::jsonb)), 'only for issued invoices'), 'IGIC_ISP_V no vale en compras';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli, 'contract_id', a, 'invoice_date', '2026-12-31',
    'lines', '[{"account_no": "70500001", "amount": 10, "tax_code": "IGIC_ISP_V"}]'::jsonb)), 'account of its contract'), 'la certificación no es ingreso';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli, 'invoice_date', '2026-12-31', 'retention_pct', 5,
    'lines', '[{"account_no": "70500001", "amount": 10, "tax_code": "IGIC_ISP_V"}]'::jsonb)), 'when the guarantee ends'), 'una retención necesita su vencimiento';
end $$;

-- ---------- 7. Las piezas en otra empresa: una instalación de tres meses ----------
do $$ declare e uuid; cli uuid; prov uuid; c uuid; r jsonb; i uuid; v uuid; n int; begin
  insert into erp.companies (name, industry, tax_territory, created_by) values ('Instalaciones (ficticio)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('T', e);
  perform erp.create_fiscal_year(e, 2026); perform erp.create_fiscal_year(e, 2027);
  perform erp.setup_taxes(e);
  assert not exists (select 1 from erp.tax_setup where company_id = e and tax_code = 'IGIC_ISP_V'), 'IGIC_ISP_V no entra en la configuración general';
  perform erp.create_posting_account(e, '57200001', 'Banco');
  select partner_id into cli from erp.create_partner(e, 'customer', 'Cliente Ficticio SL', 'B38241055');
  select partner_id into prov from erp.create_partner(e, 'vendor', 'Montajes Ficticios SL', 'B38241063');
  -- v0.96.0 · AF-142: la inversión pide las dos cosas, cliente promotor o contratista y obra de edificación
  assert public.falla(format('select erp.save_contract(%L)', jsonb_build_object('company_id', e, 'code', 'X1', 'name', 'Sin responder', 'partner_id', cli, 'price', 1000, 'estimated_cost', 800,
    'start_date', '2026-10-01', 'end_date', '2026-12-31', 'tax_code', 'IGIC_ISP_V')), 'reverse charge needs'), 'AF-142: sin las dos respuestas, no hay inversión';
  assert public.falla(format('select erp.save_contract(%L)', jsonb_build_object('company_id', e, 'code', 'X1', 'name', 'Reparar una máquina', 'partner_id', cli, 'price', 1000, 'estimated_cost', 800,
    'start_date', '2026-10-01', 'end_date', '2026-12-31', 'tax_code', 'IGIC_ISP_V', 'customer_promoter', true, 'building_work', false)), 'reverse charge needs'), 'AF-142: si no es edificación, tampoco';
  c := (erp.save_contract(jsonb_build_object('company_id', e, 'code', 'NOPRO', 'name', 'Reforma para una empresa que no promueve', 'partner_id', cli, 'price', 1000, 'estimated_cost', 800,
    'start_date', '2026-10-01', 'end_date', '2026-12-31', 'tax_code', 'IGIC7', 'customer_promoter', false, 'building_work', true))->>'id')::uuid;
  assert (select tax_code from erp.contracts where id = c) = 'IGIC7', 'AF-142: el cliente no es promotor, así que lleva el IGIC normal';
  assert (erp.contract_certify(jsonb_build_object('contract_id', c, 'date', '2026-10-05', 'amount', 100))->>'tax')::numeric = 7, 'y su factura, el 7 %';
  assert not exists (select 1 from erp.tax_setup where company_id = e and tax_code = 'IGIC_ISP_V'), 'y el código de la inversión sigue sin activarse';
  delete from public.ctx where k = 'T';
  -- otra empresa, para que las cuentas de lo que sigue empiecen de cero
  insert into erp.companies (name, industry, tax_territory, created_by) values ('Instalaciones Dos (ficticio)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('T', e);
  perform erp.create_fiscal_year(e, 2026); perform erp.create_fiscal_year(e, 2027);
  perform erp.setup_taxes(e);
  perform erp.create_posting_account(e, '57200001', 'Banco');
  select partner_id into cli from erp.create_partner(e, 'customer', 'Cliente Ficticio SL', 'B38241055');
  select partner_id into prov from erp.create_partner(e, 'vendor', 'Montajes Ficticios SL', 'B38241063');
  -- con dos síes, la inversión es obligatoria: aunque se elija el 7 %, el contrato va con IGIC_ISP_V
  c := (erp.save_contract(jsonb_build_object('company_id', e, 'code', 'inst', 'name', 'Instalación', 'partner_id', cli, 'price', 1000, 'estimated_cost', 800,
    'customer_promoter', true, 'building_work', true,
    'start_date', '2026-10-01', 'end_date', '2026-12-31', 'tax_code', 'IGIC7', 'retention_pct', 10, 'warranty_months', 6, 'cost_accounts', '["607"]'::jsonb))->>'id')::uuid;
  insert into public.ctx values ('C', c);
  assert exists (select 1 from erp.tax_setup where company_id = e and tax_code = 'IGIC_ISP_V'), 'se activa con el primer contrato que la usa';
  assert (select tax_code from erp.contracts where id = c) = 'IGIC_ISP_V', 'AF-142: promotor y edificación, inversión del sujeto pasivo';
  -- octubre: 200 de coste, 400 certificados
  perform erp.case_invoice(e, 'purchase', prov, '2026-10-20', 'M-1', 'Montaje', '[{"account_no": "60700001", "amount": 200, "tax_code": "IGIC7"}]');
  r := erp.contract_certify(jsonb_build_object('contract_id', c, 'date', '2026-10-31', 'amount', 400));
  assert (r->>'tax')::numeric = 0 and (r->>'retention')::numeric = 40 and (r->>'to_collect')::numeric = 360, 'certifica 400: retiene 40 y cobra 360';
  i := (r->>'invoice_id')::uuid;
  perform erp.contract_month_end(e, 2026, 10);
  assert -public.saldo(e, '705', '2026-10-31') = 250 and -public.saldo(e, '4999', '2026-10-31') = 150 and public.saldo(e, '4309', '2026-10-31') = 0, '25 % de 1.000 = 250; 150 certificados de más';
  assert jsonb_array_length(erp.contract_month_end(e, 2026, 10)->'entries') = 0, 'repetirlo no apunta nada si nada ha cambiado';
  -- llega otra factura de octubre: al repetir, solo la diferencia
  perform erp.case_invoice(e, 'purchase', prov, '2026-10-25', 'M-2', 'Más montaje', '[{"account_no": "60700001", "amount": 80, "tax_code": "IGIC7"}]');
  r := erp.contract_month_end(e, 2026, 10);
  assert jsonb_array_length(r->'entries') = 1 and -public.saldo(e, '705', '2026-10-31') = 350 and -public.saldo(e, '4999', '2026-10-31') = 50, 'ahora, 350 y 50';
  -- una rectificativa de 100: hereda el contrato y la retención
  select x.invoice_id into v from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'document_kind', 'credit_memo', 'partner_id', cli, 'invoice_date', '2026-11-05',
    'corrected_invoice_id', i, 'lines', '[{"account_no": "43090001", "amount": 100, "tax_code": "IGIC_ISP_V"}]'::jsonb)) x;
  assert (select retention_amount = -10 and contract_id = c from erp.invoices where id = v), 'la rectificativa devuelve su parte de la retención';
  assert erp.invoice_pending(i) = 270 and public.saldo(e, '43000001', '2026-11-30') = 270, 'del cliente quedan 360 − 90 = 270';
  assert not exists (select 1 from erp.integrity_checks(e, 2026) q where q.code = 'invoice_partner' and q.status <> 'ok'), 'y la línea del cliente cuadra';
  perform erp.contract_month_end(e, 2026, 11);
  assert public.saldo(e, '4309', '2026-11-30') = 50 and public.saldo(e, '4999', '2026-11-30') = 0, 'hecho 350 y certificado 300: 50 por certificar';
  -- el gasto pasa de lo previsto: primero, la revisión
  perform erp.case_invoice(e, 'purchase', prov, '2026-12-10', 'M-3', 'Montaje final', '[{"account_no": "60700001", "amount": 820, "tax_code": "IGIC7"}]');
  assert public.falla(format('select erp.contract_month_end(%L, 2026, 12)', e), 'revise its cost first'), 'ha gastado más de lo previsto';
  assert (erp.contract_revise(c, 1100, '2026-12-15')->>'loss')::numeric = 100, 'costará 1.100: se pierden 100';
  perform erp.contract_certify(jsonb_build_object('contract_id', c, 'date', '2026-12-31', 'amount', 700));
  perform erp.contract_month_end(e, 2026, 12);
  assert -public.saldo(e, '705', '2026-12-31') = 1000 and public.saldo(e, '4309', '2026-12-31') = 0 and public.saldo(e, '4994', '2026-12-31') = 0, 'terminado: ingreso 1.000, sin saldo ni provisión (la pérdida ya está en los costes)';
  assert not exists (select 1 from erp.run_audit_checks(e, 2026) q where q.code in ('partners', 'adjustments_ledger', 'provisions_ledger') and q.status <> 'ok'), 'las comprobaciones, en verde';
  -- cerrar y, después, ni revisar ni certificar; la retención sigue viva y se cobra al acabar la garantía
  perform erp.contract_close(c, '2026-12-31');
  assert public.falla(format('select erp.contract_revise(%L, 1200, %L)', c, '2027-01-15'), 'is closed'), 'revisar un contrato cerrado';
  assert public.falla(format('select erp.contract_certify(%L)', jsonb_build_object('contract_id', c, 'date', '2027-01-15', 'amount', 1)), 'is closed'), 'certificar un contrato cerrado';
  assert public.saldo(e, '4305', '2026-12-31') = 100, 'la garantía acaba en junio: 100 retenidos, a corto plazo';
  r := erp.release_retention(jsonb_build_object('company_id', e, 'side', 'sale', 'partner_id', cli, 'contract_id', c, 'date', '2027-06-30', 'amount', 60));
  assert (r->>'left')::numeric = 40 and public.saldo(e, '4305', '2027-06-30') = 40 and public.saldo(e, '572', '2027-06-30') = 60, 'cobra 60 y quedan 40';
  assert (erp.release_retention(jsonb_build_object('company_id', e, 'side', 'sale', 'partner_id', cli, 'date', '2027-06-30', 'amount', 40))->>'left')::numeric = 0, 'y los 40 que faltan';
  assert public.falla(format('select erp.release_retention(%L)', jsonb_build_object('company_id', e, 'side', 'sale', 'partner_id', cli, 'date', '2027-06-30', 'amount', 1)), 'Only 0'), 'no queda nada que liberar';
  -- una retención sin contrato, a un proveedor y a más de un año: el cierre la pasa a corto plazo y al final se paga
  perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'partner_id', prov, 'external_document_no', 'M-4', 'invoice_date', '2026-06-30', 'retention_pct', 5,
    'retention_due_date', '2027-12-31', 'lines', '[{"account_no": "60700001", "amount": 1000, "tax_code": "IGIC7"}]'::jsonb));
  assert -public.saldo(e, '4006', '2026-06-30') = 50 and -public.saldo(e, '4000', '2026-06-30') = 1020, 'retiene 50 de la base; el IGIC se paga entero: 1.070 − 50';
  r := erp.retentions_reclass(e, '2026-12-31');
  assert (r->>'amount')::numeric = 50 and public.saldo(e, '4006', '2026-12-31') = 0 and -public.saldo(e, '4005', '2026-12-31') = 50, 'a 31-12 vence en doce meses: a corto plazo';
  assert (erp.retentions_reclass(e, '2026-12-31')->>'amount')::numeric = 0, 'repetirlo no hace nada';
  perform erp.release_retention(jsonb_build_object('company_id', e, 'side', 'purchase', 'partner_id', prov, 'date', '2027-12-31', 'amount', 50));
  assert public.saldo(e, '4005', '2027-12-31') = 0, 'pagada al proveedor';
  -- la vista previa dice lo mismo que el asiento
  select count(*) into n from erp.preview_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'partner_id', prov, 'external_document_no', 'M-5', 'invoice_date', '2026-06-30', 'retention_pct', 5,
    'retention_due_date', '2026-12-31', 'lines', '[{"account_no": "60700001", "amount": 1000, "tax_code": "IGIC7"}]'::jsonb)) q where q.line_role = 'retention' and q.credit = 50 and q.account_no = '40050001';
  assert n = 1, 'la vista previa enseña la retención';
end $$;

-- ---------- 8. El siguiente tercero, detrás de los terceros (no de la 4309 ni de las retenciones) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'T'); begin
  assert (select account_no from erp.create_partner(e, 'customer', 'Cliente Nuevo Ficticio SL', 'B38241071')) = '43000002', 'el segundo cliente es el 43000002, no el 43090002';
  assert (select account_no from erp.create_partner(e, 'vendor', 'Proveedor Nuevo Ficticio SL', 'B38241014')) = '40000002', 'y el segundo proveedor, el 40000002';
end $$;

-- ---------- 9. «Hasta el cierre»: el avance de diciembre y el IGIC del 4T son de quien estudia ----------
do $$ declare e uuid; begin
  e := (erp.create_case_company('jable_oscuro', 'until_closing')->>'company_id')::uuid;
  insert into public.ctx values ('U', e);
end $$;
select format('select erp.case_continue(%L, 3)', (select v from public.ctx where k = 'U')) from generate_series(1, 4) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'U'); r jsonb; begin
  assert exists (select 1 from erp.case_progress(e) p where p.n = 16 and p.status <> 'done'), 'el paso 16 queda pendiente';
  r := erp.contracts_month(e, 2026, 12);
  assert not (r#>>'{totals,done}')::boolean and (r#>>'{totals,to_post}')::numeric > 0 and (select count(*) from erp.tax_settlements where company_id = e) = 3, 'faltan diciembre y el 4T';
  r := erp.contract_month_end(e, 2026, 12);
  assert (r->>'income')::numeric = 72000 + 37500 and (r->>'provision_move')::numeric = -2500, 'diciembre: 72.000 y 37.500 de ingreso, y 2.500 de provisión que se devuelve';
  assert (erp.departmental_pl(e, 2026)#>>'{totals,result}')::numeric = 3500, 'el mismo año que el caso completo';
end $$;

-- ---------- 10. RLS: otra empresa no ve nada ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); c uuid := (select v from public.ctx where k = 'C'); t text; n int; begin
  foreach t in array array['contracts', 'contract_revisions', 'contract_months', 'retention_accounts', 'retentions', 'retention_moves'] loop
    execute format('select count(*) from erp.%I', t) into n;
    assert n = 0, 'RLS: no ve ' || t;
    assert not has_table_privilege('authenticated', 'erp.' || t, 'insert') and not has_table_privilege('authenticated', 'erp.' || t, 'update'), 'solo se escribe con funciones: ' || t;
    assert not has_table_privilege('anon', 'erp.' || t, 'select'), 'anon no lee ' || t;
  end loop;
  assert erp.contracts_month(e, 2026, 12) is null and erp.retentions_list(e, '2026-12-31') is null and erp.construction_kpis(e, 2026, 12) is null, 'RLS: sin lecturas';
  assert public.falla(format('select erp.save_contract(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no crea contratos';
  assert public.falla(format('select erp.contract_month_end(%L, 2026, 12)', e), 'No permission'), 'RLS: no calcula el mes';
  assert public.falla(format('select erp.contract_revise(%L, 1, %L)', c, '2027-01-01'), 'no permission'), 'RLS: no revisa';
  assert public.falla(format('select erp.contract_certify(%L)', jsonb_build_object('contract_id', c, 'date', '2027-01-01', 'amount', 1)), 'no permission'), 'RLS: no certifica';
  assert public.falla(format('select erp.contract_close(%L, %L)', c, '2027-01-01'), 'no permission'), 'RLS: no cierra';
  assert public.falla(format('select erp.release_retention(%L)', jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no libera retenciones';
  assert public.falla(format('select erp.retentions_reclass(%L, %L)', e, '2026-12-31'), 'No permission'), 'RLS: no reclasifica';
end $$;
reset role;

-- ---------- 11. Las funciones puras ----------
do $$ begin
  assert not exists (select 1 from erp.contract_months cm, unnest(cm.entry_ids) x where erp.entry_is_manual(x)) and not exists (select 1 from erp.retention_moves m where erp.entry_is_manual(m.entry_id)),
    'los asientos del avance y de las retenciones no son manuales';
  assert erp.contract_progress(600000, 1000000) = 60 and erp.contract_progress(260000, 320000) = 81.25 and erp.contract_progress(1, 0) is null, 'avance';
  assert erp.contract_income(300000, 30000, 270000) = 33333.33 and erp.contract_income(300000, 140000, 320000) = 131250, 'ingreso acumulado';
  assert erp.contract_provision(300000, 320000, 140000, 131250) = 11250 and erp.contract_provision(300000, 320000, 260000, 243750) = 3750, 'provisión: lo que falta de los 20.000 de pérdida';
  assert erp.contract_provision(300000, 270000, 100000, 111111.11) = 0 and erp.contract_provision(300000, 320000, 320000, 300000) = 0, 'sin pérdida prevista, o ya terminada, no hay provisión';
end $$;

\echo 'OK fase 118 · constructora: avance por costes, saldo con el cliente, contrato con pérdidas, retenciones de garantía, inversión del sujeto pasivo y el caso Construcciones Jable Oscuro'
