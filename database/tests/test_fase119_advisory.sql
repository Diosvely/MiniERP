-- =====================================================================
-- PRUEBAS FASE 119 · Caso 5 de 5: una asesoría (migración 0135 · v0.96.0 · ADR 0107)
-- ---------------------------------------------------------------------
-- Diseño v0.96.0 (22-12-2026). Con el caso «Asesores Mareta Alta, S. L. (ficticio)»:
--   1. la carga por meses;
--   2. enero: ingresos, 4309, facturado, suplidos, resultado y horas (§3.1 y §3.2);
--   3. rentabilidad por trabajo y por cliente, capacidad ociosa e indicadores (§3.3 y §3.5);
--   4. febrero: la revisión con descuento, la constitución terminada y el deterioro (§3.4);
--   5. marzo a diciembre, la campaña de la renta y el año;
--   6. las igualas no se facturan dos veces;
--   7. errores: parte en un mes cerrado, más suplido del pendiente y otros;
--   8. las piezas, sueltas, en otra empresa: tarifa que cambia, repetir el mes, retención con suplidos, contrato en horas;
--   9. «hasta el cierre»: las horas de diciembre son de quien estudia;
--   10. RLS; 11. las funciones puras.
-- La prueba de AF-142 (inversión del sujeto pasivo) está en la fase 118.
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
  r := erp.create_case_company('mareta_alta', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  assert (r->>'left')::int = 12, 'nace con la apertura: faltan los 12 meses (v1.0.2)';
  assert (select name from erp.companies where id = e) = 'Asesores Mareta Alta, S. L. (ficticio)', 'el nombre, con «(ficticio)»';
  assert (select count(*) from erp.recurring_invoices where company_id = e) = 80 and (select count(*) from erp.service_jobs where company_id = e) = 6
     and (select count(*) from erp.service_staff where company_id = e) = 6, '80 igualas, 6 trabajos y 6 personas';
end $$;
select format('select erp.case_continue(%L, 2)', (select v from public.ctx where k = 'E')) from generate_series(1, 6) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert (erp.case_continue(e, 1)->>'left')::int = 0, 'cargado: no queda nada';
  assert not exists (select 1 from erp.case_progress(e) p where p.n <> 3 and p.status <> 'done'), 'todos los pasos con asiento, hechos';
end $$;

-- ---------- 2. Enero ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); a date := '2026-01-01'; b date := '2026-01-31'; begin
  assert -public.mov(e, '705', a, b) = 31200, 'ingresos: 31.200';
  assert -public.mov(e, '70500001', a, b) = 18000 and -public.mov(e, '70500002', a, b) = 1800 and -public.mov(e, '70500003', a, b) = 9900 and -public.mov(e, '70500004', a, b) = 1500, 'por trabajo: 18.000, 1.800, 9.900 y 1.500';
  assert public.saldo(e, '43090001', b) = 9900 and public.saldo(e, '43090002', b) = 500, '4309: 9.900 de la revisión y 500 de la constitución';
  assert (select sum(total_base) from erp.invoices where company_id = e and invoice_type = 'sale' and posting_date between a and b) = 20800, 'facturado: 20.800';
  assert -public.mov(e, '477', a, b) = 1456, 'IGIC repercutido: 1.456';
  -- la asesoría es una S. L.: sus facturas no llevan retención (ADR 0107; el diseño decía 3.120 en la 473)
  assert public.saldo(e, '473', '2026-12-31') = 0 and not exists (select 1 from erp.invoices where company_id = e and invoice_type = 'sale' and withholding_amount <> 0), 'una S. L. no lleva retención en sus facturas';
  -- los suplidos: por la 440, cobrados en la factura y fuera de la base
  assert public.mov(e, '440', a, '2026-01-30') = 600 and public.saldo(e, '440', b) = 0, 'suplidos: 600 a la 440, y a cero al facturarlos';
  assert exists (select 1 from erp.v_invoices where company_id = e and contract_code = 'CONST' and posting_date = b and total_base = 1000 and total_tax = 70 and total_amount = 1070 and outlay_amount = 600 and amount_due = 1670),
    'la factura: 1.000 de base, 70 de IGIC y 600 de suplidos; a cobrar, 1.670';
  assert (select sum(amount) from erp.outlay_bills where company_id = e) = 600 and (erp.outlays_list(e)->>'pending')::numeric = 0, 'los dos suplidos, en su factura';
  assert public.mov(e, '6', a, b) = 26000 and -public.mov(e, '7', a, b) - public.mov(e, '6', a, b) = 5200, 'costes 26.000 y resultado 5.200';
  assert public.mov(e, '640', a, b) + public.mov(e, '642', a, b) = 22400, 'nómina de las siete personas: 22.400';
  -- el libro registro no sabe nada de los suplidos
  assert (select sum(tax_base) from erp.v_invoice_register where company_id = e and invoice_type = 'sale' and posting_date between a and b) = 20800, 'el libro registro: 20.800 de base';
end $$;

-- ---------- 3. Rentabilidad de enero e indicadores ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); p jsonb; k jsonb; x record; t jsonb; begin
  p := erp.service_profitability(e, 2026, 1); t := p->'totals';
  for x in select * from (values ('SOCIO', 1, 6000, 37.50, 43.50, 60, 37.50), ('SENIOR', 2, 7040, 22, 28, 180, 56.25), ('JUNIOR', 3, 7200, 15, 21, 340, 70.83)) q(c, people, cost, direct, hour, bill, util) loop
    assert public.canal(p->'grades', x.c, 'people') = x.people and public.canal(p->'grades', x.c, 'cost') = x.cost and public.canal(p->'grades', x.c, 'direct_hour') = x.direct
       and public.canal(p->'grades', x.c, 'cost_hour') = x.hour and public.canal(p->'grades', x.c, 'overhead_hour') = 6 and public.canal(p->'grades', x.c, 'billable') = x.bill
       and public.canal(p->'grades', x.c, 'utilization') = x.util, 'puesto ' || x.c;
  end loop;
  for x in select * from (values ('IGPYME', 18000, 8865, 9135, 50.75, 101.69, 360), ('IGAUTO', 1800, 420, 1380, 76.67, 225.00, 20), ('REVIS', 9900, 4805, 5095, 51.46, 100.00, 170), ('CONST', 1500, 700, 800, 53.33, 107.14, 30))
      q(c, income, cost, margin, pct, real, hours) loop
    assert public.canal(p->'jobs', x.c, 'income') = x.income and public.canal(p->'jobs', x.c, 'cost') = x.cost and public.canal(p->'jobs', x.c, 'margin') = x.margin
       and public.canal(p->'jobs', x.c, 'margin_pct') = x.pct and public.canal(p->'jobs', x.c, 'realization') = x.real and public.canal(p->'jobs', x.c, 'hours') = x.hours, 'rentabilidad de ' || x.c;
  end loop;
  assert (t->>'income')::numeric = 31200 and (t->>'cost')::numeric = 14790 and (t->>'margin')::numeric = 16410 and (t->>'overhead')::numeric = 5760, 'suma: 31.200 − 14.790 = 16.410; estructura 5.760';
  assert (t->>'idle')::numeric = 11210 and (t->>'idle_share')::numeric = 68.31 and (t->>'others')::numeric = 0 and (t->>'result')::numeric = 5200, 'capacidad ociosa 11.210 (el 68 % del margen) y resultado 5.200, el de la PyG';
  -- por cliente: suman lo mismo
  assert (select sum((q->>'margin')::numeric) from jsonb_array_elements(p->'clients') q) = 16410 and jsonb_array_length(p->'clients') = 82, 'por cliente: 82 clientes que suman 16.410';
  assert (select (q->>'margin')::numeric = 152.25 and (q->>'hours')::numeric = 6 from jsonb_array_elements(p->'clients') q where q->>'customer' = 'Panadería Ficticia del Norte SL'), 'una pyme: 300 − 6 horas = 152,25';
  -- §3.5
  k := erp.sector_kpis(e, 2026, 1);
  assert k->>'template' = 'advisory' and public.kpi(k, 'utilization') = 60.42 and public.kpi(k, 'realization') = 104.70 and public.kpi(k, 'income_hour') = 53.79
     and public.kpi(k, 'retainer_share') = 63.46 and public.kpi(k, 'idle_cost') = 11210 and public.kpi(k, 'wip') = 10400, 'los indicadores de enero';
end $$;

-- ---------- 4. Febrero ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); a date := '2026-02-01'; b date := '2026-02-28'; p jsonb; j erp.job_bills; begin
  select x.* into j from erp.job_bills x join erp.service_jobs s on s.id = x.job_id where s.company_id = e and s.code = 'REVIS';
  assert j.amount = 9000 and j.standard_amount = 9900 and j.wip_amount = 9900 and j.hours = 170 and j.bill_date = b, 'la revisión se factura por 9.000: 170 horas que valían 9.900';
  assert public.mov(e, '70500003', a, b) = 900, 'los 900 de menos bajan la 705';
  assert erp.realization(j.amount, j.standard_amount) = 90.91, 'realización: 90,91 %';
  assert (select total_base = 9000 and total_tax = 630 and total_amount = 9630 from erp.invoices where id = j.invoice_id), 'en la factura, la base es 9.000 (el descuento ya está restado)';
  assert not exists (select 1 from erp.timesheets t join erp.service_jobs s on s.id = t.job_id where s.company_id = e and s.code = 'REVIS' and t.bill_id is null), 'todas sus horas quedan facturadas';
  assert public.saldo(e, '4309', b) = 0, 'la 4309 queda a cero';
  assert -public.mov(e, '70500004', a, b) = 1500 and (select status = 'closed' and closed_on = b from erp.contracts where company_id = e and code = 'CONST'), 'la constitución: otros 1.500, y terminada';
  -- el cliente en concurso: noviembre, diciembre y enero (sin retención, 300 + 21 cada una; con ella serían 828)
  assert (select count(*) from erp.receivable_impairments where company_id = e) = 3 and public.mov(e, '694', a, b) = 963 and -public.saldo(e, '490', b) = 963, 'deterioro: 3 × 321 = 963';
  p := erp.service_profitability(e, 2026, 2)->'totals';
  assert (p->>'income')::numeric = 20400 and (p->>'others')::numeric = -963 and (p->>'result')::numeric = -6563, 'febrero: 20.400 − 26.000 − 963 = −6.563';
  assert (select (q->'billed'->>'realization')::numeric = 90.91 from jsonb_array_elements(erp.service_profitability(e, 2026, 2)->'jobs') q where q->>'code' = 'REVIS'), 'la rentabilidad enseña la realización de lo facturado';
end $$;

-- ---------- 5. Marzo a diciembre, y el año ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m int; t jsonb; a date; b date; begin
  for m in 3..12 loop
    a := make_date(2026, m, 1); b := (a + interval '1 month')::date - 1;
    t := erp.service_profitability(e, 2026, m)->'totals';
    assert (t->>'result')::numeric = case when m in (5, 6) then 3650 else 450 end, 'resultado del mes ' || m;
    assert (t->>'billable')::numeric = case when m in (5, 6) then 560 else 500 end, 'horas del mes ' || m;
    assert (t->>'income')::numeric - (t->>'cost')::numeric - (t->>'idle')::numeric + (t->>'others')::numeric = (t->>'result')::numeric, 'la suma cuadra con la PyG en el mes ' || m;
    assert -public.mov(e, '70500005', a, b) = 6650 and public.saldo(e, '4309', b) = 0, 'las horas del mes, al 95 % y sin nada pendiente: ' || m;
  end loop;
  -- la renta: 40 declaraciones a particulares en mayo y 40 en junio, con IGIC y sin retención
  for m in 5..6 loop
    assert (select count(*) = 40 and sum(i.total_base) = 3200 and sum(i.total_tax) = 224 and sum(i.withholding_amount) = 0 from erp.invoices i join erp.business_partners b2 on b2.id = i.partner_id
      where i.company_id = e and b2.name like 'Particular %' and extract(month from i.invoice_date) = m), 'renta del mes ' || m || ': 40 a 80 €, con IGIC y sin retención';
  end loop;
  assert (select count(distinct partner_id) from erp.invoices i join erp.business_partners b2 on b2.id = i.partner_id where i.company_id = e and b2.name like 'Particular %') = 80, 'ochenta particulares distintos';
  assert -public.mov(e, '705', '2026-01-01', '2026-12-31') = 322500 and -public.mov(e, '7', '2026-01-01', '2026-12-31') - public.mov(e, '6', '2026-01-01', '2026-12-31') = 9537, 'el año: 322.500 de ingresos y 9.537 de resultado';
  assert (select status from erp.fiscal_years where company_id = e and year = 2025) = 'closed' and (select count(*) from erp.invoices i where i.company_id = e and i.invoice_date < '2026-01-01') = 2, 'de 2025, solo las dos cuotas sin cobrar';
  assert not exists (select 1 from (select sum(l.debit - l.credit) over (order by j.posting_date) as b2 from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where j.company_id = e and j.status = 'posted' and g.account_no = '57200001' and j.posting_date >= '2026-01-01') q where q.b2 < 0), 'el banco nunca queda en negativo';
  -- lo contabilizado cuadra con su módulo
  assert not exists (select 1 from erp.run_audit_checks(e, 2026) q where q.code in ('vat_output', 'vat_input', 'partners', 'tax_quota', 'adjustments_ledger', 'provisions_ledger') and q.status <> 'ok'),
    'libro registro, terceros y 4309: todo cuadra';
  assert not exists (select 1 from erp.integrity_checks(e, 2026) q where q.status not in ('ok', 'n/a')), 'las comprobaciones de integridad, en verde';
  assert (select count(*) from erp.tax_settlements where company_id = e and status = 'posted') = 5 and (select sum(abs(register_difference)) from erp.tax_settlements where company_id = e) = 0, 'el IGIC de 2025 y los cuatro trimestres';
end $$;

-- ---------- 6. Las igualas no se facturan dos veces ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r jsonb; n int; begin
  select count(*) into n from erp.invoices where company_id = e;
  r := erp.run_recurring(e, 2026, 1);
  assert (r->>'invoices')::int = 0 and (r->>'already')::int = 80, 'enero ya está: 0 facturas nuevas, 80 ya hechas';
  assert (select count(*) from erp.invoices where company_id = e) = n, 'y no hay ninguna factura más';
  assert (select count(*) from erp.recurring_runs where company_id = e) = 960, '80 igualas × 12 meses';
  r := erp.recurring_month(e, 2026, 5)->'totals';
  assert (r->>'count')::int = 80 and (r->>'done')::int = 80 and (r->>'amount')::numeric = 19800 and (r->>'pending')::numeric = 0, 'la pantalla dice lo mismo';
end $$;

-- ---------- 7. Errores (con enero cerrado) ----------
reset role;
update erp.accounting_periods x set status = 'closed' from erp.fiscal_years y where y.id = x.fiscal_year_id and y.company_id = (select v from public.ctx where k = 'E') and x.starting_date = '2026-01-01';
set role authenticated;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); p jsonb; j uuid; s uuid; cli uuid; f uuid; begin
  select id, partner_id into j, cli from erp.service_jobs where company_id = e and code = 'HORAS';
  select id into s from erp.service_staff where company_id = e and code = 'J1';
  p := jsonb_build_object('company_id', e, 'staff_id', s, 'job_id', j, 'date', '2026-12-31', 'hours', 1);
  assert public.falla(format('select erp.save_timesheet(%L)', p || '{"hours": 0}'), 'more than 0'), 'cero horas';
  assert public.falla(format('select erp.save_timesheet(%L)', p || '{"hours": 24}'), 'a day has 24'), 'más de 24 horas en un día';
  assert public.falla(format('select erp.save_timesheet(%L)', p || '{"date": "2024-12-31"}'), 'who works that day'), 'antes de entrar en la empresa';
  assert public.falla(format('select erp.save_timesheet(%L)', p || jsonb_build_object('job_id', (select id from erp.service_jobs where company_id = e and code = 'CONST'))), 'is closed'), 'un trabajo terminado';
  -- un mes cerrado no admite horas, ni quitarlas
  assert (select x.status from erp.accounting_periods x join erp.fiscal_years y on y.id = x.fiscal_year_id where y.company_id = e and x.starting_date = '2026-01-01') = 'closed', 'enero, cerrado';
  assert public.falla(format('select erp.save_timesheet(%L)', p || '{"date": "2026-01-12"}'), 'is closed'), 'un parte en un mes cerrado';
  assert public.falla(format('select erp.delete_timesheet(%L)', jsonb_build_object('company_id', e, 'id', (select t.id from erp.timesheets t where t.company_id = e and t.bill_id is null and t.work_date between '2026-01-01' and '2026-01-31' limit 1))), 'is closed'), 'ni quitar uno';
  assert public.falla(format('select erp.run_recurring(%L, 2026, 1)', e), 'is closed'), 'ni facturar las igualas';
  assert public.falla(format('select erp.wip_month_end(%L, 2026, 1)', e), 'is closed'), 'ni calcular el trabajo en curso';
  assert public.falla(format('select erp.delete_timesheet(%L)', jsonb_build_object('company_id', e, 'id', (select t.id from erp.timesheets t where t.company_id = e and t.bill_id is not null and t.work_date >= '2026-12-01' limit 1))), 'already invoiced'), 'unas horas facturadas no se quitan';
  -- facturar un trabajo por horas
  assert public.falla(format('select erp.bill_hours(%L)', jsonb_build_object('job_id', j, 'date', '2026-12-31', 'amount', 100)), 'no hours to invoice'), 'sin horas pendientes no hay factura';
  assert public.falla(format('select erp.bill_hours(%L)', jsonb_build_object('job_id', (select id from erp.service_jobs where company_id = e and code = 'IGPYME'), 'date', '2026-12-31', 'amount', 100)), 'not invoiced by hours'), 'una iguala no va por horas';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli, 'invoice_date', '2026-12-31',
    'lines', '[{"account_no": "43090001", "amount": 10, "tax_code": "IGIC7"}]'::jsonb)), ''), 'la 4309 no se factura a mano';
  -- suplidos
  p := jsonb_build_object('company_id', e, 'partner_id', cli, 'date', '2026-12-10', 'amount', 100, 'description', 'Tasa del ayuntamiento', 'client_named', true);
  assert public.falla(format('select erp.post_outlay(%L)', p || '{"client_named": false}'), 'not an outlay'), 'si la factura está a nombre de la asesoría, no es un suplido';
  perform erp.post_outlay(p);
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli, 'invoice_date', '2026-12-31',
    'lines', '[{"account_no": "70500005", "amount": 10, "tax_code": "IGIC7"}, {"outlay": true, "amount": 100.01}]'::jsonb)), 'Only 100.00 of outlays'), 'facturar más suplido del que hay pendiente';
  assert public.falla(format('select erp.post_invoice(%L)', jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli, 'invoice_date', '2026-12-31',
    'lines', '[{"outlay": true, "amount": 100}]'::jsonb)), 'line'), 'una factura solo de suplidos';
  assert public.falla(format('select erp.save_service_job(%L)', jsonb_build_object('company_id', e, 'code', 'NUEVO', 'name', 'Sin cliente', 'kind', 'hourly')), 'customer of the job'), 'un trabajo por horas necesita cliente';
  assert public.falla(format('select erp.save_service_job(%L)', jsonb_build_object('company_id', e, 'code', 'HORAS', 'name', 'Repetido', 'kind', 'other')), 'already used'), 'código repetido';
end $$;

reset role;
update erp.accounting_periods x set status = 'open' from erp.fiscal_years y where y.id = x.fiscal_year_id and y.company_id = (select v from public.ctx where k = 'E') and x.starting_date = '2026-01-01';
set role authenticated;

-- ---------- 8. Las piezas en otra empresa ----------
do $$ declare e uuid; cli uuid; otro uuid; s uuid; s2 uuid; j uuid; r jsonb; t uuid; c uuid; cj uuid; rec uuid; n int; begin
  insert into erp.companies (name, industry, tax_territory, created_by) values ('Servicios (ficticio)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('T', e);
  perform erp.create_fiscal_year(e, 2026);
  perform erp.setup_taxes(e); perform erp.setup_withholdings(e);
  perform erp.create_posting_account(e, '57200001', 'Banco');
  select partner_id into cli from erp.create_partner(e, 'customer', 'Cliente Ficticio SL', 'B38241055');
  select partner_id into otro from erp.create_partner(e, 'customer', 'Otro Cliente Ficticio SL', 'B38241063');
  perform erp.save_rate_card(jsonb_build_object('company_id', e, 'code', 'tec', 'name', 'Técnico', 'valid_from', '2026-01-01', 'monthly_cost', 1600, 'monthly_hours', 160, 'standard_rate', 50));
  perform erp.save_rate_card(jsonb_build_object('company_id', e, 'code', 'TEC', 'name', 'Técnico', 'valid_from', '2026-02-01', 'monthly_cost', 1600, 'monthly_hours', 160, 'standard_rate', 60));
  s := (erp.save_service_staff(jsonb_build_object('company_id', e, 'code', 'P1', 'name', 'Persona ficticia', 'grade', 'TEC', 'start_date', '2026-01-01'))->>'id')::uuid;
  j := (erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'PROY', 'name', 'Proyecto', 'kind', 'hourly', 'partner_id', cli, 'tax_code', 'IGIC7'))->>'id')::uuid;
  insert into public.ctx values ('J', j);
  -- enero, 10 horas a 50; repetir el mes solo apunta la diferencia
  r := erp.save_timesheet(jsonb_build_object('company_id', e, 'staff_id', s, 'job_id', j, 'date', '2026-01-12', 'hours', 6)); t := (r->>'id')::uuid;
  assert (r->>'standard')::numeric = 300, '6 horas a 50 = 300';
  perform erp.save_timesheet(jsonb_build_object('company_id', e, 'staff_id', s, 'job_id', j, 'date', '2026-01-13', 'hours', 4));
  perform erp.save_timesheet(jsonb_build_object('company_id', e, 'staff_id', s, 'job_id', j, 'date', '2026-01-13', 'hours', 2, 'billable', false));
  assert not (erp.save_timesheet(jsonb_build_object('company_id', e, 'staff_id', s, 'date', '2026-01-14', 'hours', 1, 'billable', true))->>'billable')::boolean, 'sin trabajo es tiempo interno: no facturable';
  r := erp.wip_month_end(e, 2026, 1);
  assert (r->>'moved')::numeric = 500 and public.saldo(e, '4309', '2026-01-31') = 500 and -public.saldo(e, '705', '2026-01-31') = 500, 'enero: 500 a la 4309 (las no facturables, no)';
  assert jsonb_array_length(erp.wip_month_end(e, 2026, 1)->'entries') = 0, 'repetirlo no apunta nada';
  perform erp.delete_timesheet(jsonb_build_object('company_id', e, 'id', t));
  r := erp.wip_month_end(e, 2026, 1);
  assert (r->>'moved')::numeric = -300 and public.saldo(e, '4309', '2026-01-31') = 200, 'se quita un parte: el mes baja 300';
  -- febrero, 5 horas a la tarifa nueva; la factura cubre las de los dos meses
  perform erp.save_timesheet(jsonb_build_object('company_id', e, 'staff_id', s, 'job_id', j, 'date', '2026-02-10', 'hours', 5));
  assert public.falla(format('select erp.bill_hours(%L)', jsonb_build_object('job_id', j, 'date', '2026-01-20', 'amount', 100)), 'date the invoice later'), 'enero ya está calculado';
  r := erp.bill_hours(jsonb_build_object('job_id', j, 'date', '2026-02-20', 'amount', 550));
  assert (r->>'standard')::numeric = 500 and (r->>'wip')::numeric = 200 and (r->>'income')::numeric = 350 and (r->>'realization')::numeric = 110, '4 h a 50 y 5 h a 60 = 500; se cobran 550';
  assert public.saldo(e, '4309', '2026-02-28') = 0 and -public.saldo(e, '705', '2026-02-28') = 550, 'la 4309 a cero y 550 de ingreso en total';
  perform erp.save_timesheet(jsonb_build_object('company_id', e, 'staff_id', s, 'job_id', j, 'date', '2026-02-25', 'hours', 1));
  assert (erp.wip_month_end(e, 2026, 2)->>'wip')::numeric = 60, 'lo que se hace después de la factura vuelve a quedar en curso';
  assert public.falla(format('select erp.wip_month_end(%L, 2026, 1)', e), 'later month'), 'enero ya no se toca';
  -- una factura con retención y suplidos: la retención, solo sobre la base; los suplidos, ni base ni IGIC
  perform erp.post_outlay(jsonb_build_object('company_id', e, 'partner_id', cli, 'date', '2026-02-26', 'amount', 40, 'description', 'Tasa', 'client_named', true));
  perform erp.post_outlay(jsonb_build_object('company_id', e, 'partner_id', cli, 'date', '2026-02-27', 'amount', 60, 'description', 'Notaría', 'client_named', true));
  r := erp.bill_hours(jsonb_build_object('job_id', j, 'date', '2026-03-01', 'amount', 100, 'withholding_code', 'IRPF15', 'outlay', 70));
  assert (r->>'to_collect')::numeric = 100 + 7 - 15 + 70 and public.saldo(e, '473', '2026-03-31') = 15, '100 + 7 − 15 + 70 = 162; en la 473, 15';
  assert public.saldo(e, '440', '2026-03-31') = 30 and erp.outlay_pending(e, cli, '2026-03-31') = 30 and (select string_agg(amount::text, ' ' order by amount) from erp.outlay_bills where company_id = e) = '30.00 40.00', 'del más antiguo al más nuevo: quedan 30';
  assert erp.outlay_pending(e, cli, '2026-02-26') = 0 and erp.outlay_pending(e, otro, '2026-12-31') = 0, 'los suplidos son de cada cliente y de su fecha';
  -- el cobro cierra la factura entera, con los suplidos
  assert erp.invoice_pending((r->>'invoice_id')::uuid) = 162, 'pendiente de cobro: 162';
  perform erp.case_payment(e, 'collection', cli, '2026-03-15', (r->>'invoice_id')::uuid);
  assert erp.invoice_pending((r->>'invoice_id')::uuid) = 0 and public.saldo(e, '572', '2026-03-15') = 162 - 100, 'se cobra entera (y del banco salieron los 100 de los suplidos)';
  -- la vista previa dice lo mismo que el asiento
  select count(*) into n from erp.preview_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'partner_id', cli, 'invoice_date', '2026-03-20',
    'lines', '[{"account_no": "70500001", "amount": 10, "tax_code": "IGIC7"}, {"outlay": true, "amount": 30}]'::jsonb)) q where q.line_role = 'outlay' and q.credit = 30 and q.account_no like '440%';
  assert n = 1, 'la vista previa enseña el suplido';
  -- facturas periódicas: el día 31 es el último del mes; cambia el importe y se acaba
  rec := (erp.save_recurring(jsonb_build_object('company_id', e, 'partner_id', otro, 'description', 'Mantenimiento', 'account_no', '70500001', 'amount', 100, 'tax_code', 'IGIC7', 'day', 31, 'start_date', '2026-02-01'))->>'id')::uuid;
  assert (erp.run_recurring(e, 2026, 1)->>'invoices')::int = 0, 'antes de empezar no toca';
  r := erp.run_recurring(e, 2026, 2);
  assert (r->>'base')::numeric = 100 and exists (select 1 from erp.invoices where company_id = e and partner_id = otro and invoice_date = '2026-02-28'), 'en febrero, el 28';
  perform erp.save_recurring(jsonb_build_object('company_id', e, 'id', rec, 'description', 'Mantenimiento', 'amount', 120, 'tax_code', 'IGIC7', 'day', 31, 'start_date', '2026-02-01', 'end_date', '2026-04-30'));
  assert (erp.run_recurring(e, 2026, 4)->>'base')::numeric = 120 and (erp.run_recurring(e, 2026, 5)->>'invoices')::int = 0, 'en abril, 120; en mayo ya no toca';
  assert public.falla(format('select erp.save_recurring(%L)', jsonb_build_object('company_id', e, 'partner_id', otro, 'job_id', j, 'description', 'x', 'amount', 1, 'tax_code', 'IGIC7', 'start_date', '2026-02-01')), 'its own screen'), 'un trabajo por horas no va como periódica';
  -- un contrato medido en horas: pasa de lo previsto, se revisa y termina
  c := (erp.save_contract(jsonb_build_object('company_id', e, 'code', 'CERR', 'name', 'Precio cerrado', 'partner_id', otro, 'measure', 'hours', 'price', 1000, 'estimated_hours', 10,
    'start_date', '2026-06-01', 'end_date', '2026-07-31', 'tax_code', 'IGIC7'))->>'id')::uuid;
  select id into cj from erp.service_jobs where contract_id = c;
  perform erp.save_timesheet(jsonb_build_object('company_id', e, 'staff_id', s, 'job_id', cj, 'date', '2026-06-10', 'hours', 4));
  perform erp.contract_month_end(e, 2026, 6);
  assert public.saldo(e, '43090002', '2026-06-30') = 400 and public.mov(e, '4994', '2026-01-01', '2026-12-31') = 0, '4 de 10 horas: el 40 % de 1.000, sin provisión';
  perform erp.save_timesheet(jsonb_build_object('company_id', e, 'staff_id', s, 'job_id', cj, 'date', '2026-07-10', 'hours', 8));
  assert public.falla(format('select erp.contract_month_end(%L, 2026, 7)', e), 'revise its hours first'), '12 horas de 10 previstas';
  perform erp.contract_revise(c, 12, '2026-07-15');
  perform erp.contract_certify(jsonb_build_object('contract_id', c, 'date', '2026-07-31', 'amount', 1000));
  perform erp.contract_month_end(e, 2026, 7);
  assert public.saldo(e, '43090002', '2026-07-31') = 0 and -public.saldo(e, '70500002', '2026-07-31') = 1000, 'terminado: 1.000 de ingreso';
  assert (select x->>'margin' is null and x->>'expected_margin' is null and x->>'measure' = 'hours' from jsonb_array_elements(erp.contracts_month(e, 2026, 7)->'contracts') x), 'en horas no se enseña un margen en euros';
  -- sin la nómina apuntada, la rentabilidad avisa de que falta el coste
  assert (erp.service_profitability(e, 2026, 7)#>>'{totals,missing_cost}')::boolean, 'avisa: falta el coste de las personas';
  assert not exists (select 1 from erp.run_audit_checks(e, 2026) q where q.code in ('partners', 'adjustments_ledger', 'vat_output') and q.status <> 'ok'), 'las comprobaciones, en verde';
  assert not exists (select 1 from erp.integrity_checks(e, 2026) q where q.status not in ('ok', 'n/a')), 'y las de integridad';
end $$;

-- ---------- 9. «Hasta el cierre»: las horas de diciembre y el IGIC del 4T son de quien estudia ----------
do $$ declare e uuid; begin
  e := (erp.create_case_company('mareta_alta', 'until_closing')->>'company_id')::uuid;
  insert into public.ctx values ('U', e);
end $$;
select format('select erp.case_continue(%L, 3)', (select v from public.ctx where k = 'U')) from generate_series(1, 4) \gexec
do $$ declare e uuid := (select v from public.ctx where k = 'U'); r jsonb; j uuid; begin
  assert exists (select 1 from erp.case_progress(e) p where p.n = 16 and p.status <> 'done'), 'el paso 16 queda pendiente';
  select id into j from erp.service_jobs where company_id = e and code = 'HORAS';
  assert (erp.timesheets_month(e, 2026, 12)->>'to_post')::numeric = 7000 and (select count(*) from erp.tax_settlements where company_id = e and year = 2026) = 3, 'faltan las 120 horas de diciembre y el 4T';
  r := erp.bill_hours(jsonb_build_object('job_id', j, 'date', '2026-12-31', 'amount', 6650));
  assert (r->>'hours')::numeric = 120 and (r->>'realization')::numeric = 95 and (r->>'income')::numeric = 6650, '120 horas, 6.650, al 95 %';
  assert -public.mov(e, '7', '2026-01-01', '2026-12-31') - public.mov(e, '6', '2026-01-01', '2026-12-31') = 9537, 'el mismo año que el caso completo';
end $$;

-- ---------- 10. RLS: otra empresa no ve nada ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); j uuid := (select v from public.ctx where k = 'J'); t text; n int; p text; begin
  foreach t in array array['rate_cards', 'service_staff', 'service_jobs', 'job_bills', 'timesheets', 'job_months', 'recurring_invoices', 'recurring_runs', 'outlays', 'outlay_bills'] loop
    execute format('select count(*) from erp.%I', t) into n;
    assert n = 0, 'RLS: no ve ' || t;
    assert not has_table_privilege('authenticated', 'erp.' || t, 'insert') and not has_table_privilege('authenticated', 'erp.' || t, 'update'), 'solo se escribe con funciones: ' || t;
    assert not has_table_privilege('anon', 'erp.' || t, 'select'), 'anon no lee ' || t;
  end loop;
  assert erp.timesheets_month(e, 2026, 1) is null and erp.recurring_month(e, 2026, 1) is null and erp.outlays_list(e) is null and erp.service_profitability(e, 2026, 1) is null
     and erp.advisory_kpis(e, 2026, 1) is null, 'RLS: sin lecturas';
  foreach p in array array['save_rate_card', 'save_service_staff', 'save_service_job', 'save_timesheet', 'save_recurring', 'post_outlay'] loop
    assert public.falla(format('select erp.%I(%L)', p, jsonb_build_object('company_id', e)), 'No permission'), 'RLS: no escribe con ' || p;
  end loop;
  assert public.falla(format('select erp.wip_month_end(%L, 2026, 12)', e), 'No permission') and public.falla(format('select erp.run_recurring(%L, 2026, 12)', e), 'No permission'), 'RLS: ni calcula ni factura';
  assert public.falla(format('select erp.bill_hours(%L)', jsonb_build_object('job_id', j, 'date', '2026-12-31', 'amount', 1)), 'no permission'), 'RLS: no factura horas';
  assert public.falla(format('select erp.delete_timesheet(%L)', jsonb_build_object('company_id', e, 'id', j)), 'no permission'), 'RLS: no quita partes';
end $$;
reset role;

-- ---------- 11. Las funciones puras ----------
do $$ begin
  assert not exists (select 1 from erp.job_months m, unnest(m.entry_ids) x where erp.entry_is_manual(x)) and not exists (select 1 from erp.outlays o where erp.entry_is_manual(o.entry_id)),
    'los asientos del trabajo en curso y de los suplidos no son manuales';
  assert erp.hour_cost(6000, 160, 5760, 960) = 43.5 and erp.hour_cost(3520, 160, 5760, 960) = 28 and erp.hour_cost(2400, 160, 5760, 960) = 21 and erp.hour_cost(1, 0, 1, 1) is null, 'coste por hora';
  assert erp.realization(9000, 9900) = 90.91 and erp.realization(31200, 29800) = 104.70 and erp.realization(1, 0) is null, 'realización';
  assert (erp.hours_bill_split(9000, 9900)->>'income')::numeric = -900 and (erp.hours_bill_split(6650, 0)->>'income')::numeric = 6650, 'la factura por horas: lo que va a la 705';
end $$;

\echo 'OK fase 119 · asesoría: partes de horas, trabajo en curso, facturas periódicas, suplidos, rentabilidad por cliente y el caso Asesores Mareta Alta'
