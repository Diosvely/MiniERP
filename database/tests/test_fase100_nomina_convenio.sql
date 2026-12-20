-- =====================================================================
-- PRUEBAS FASE 100 · Nómina I: convenio, cotización completa, horas por centro y zoom (migración 0116 · v0.77.0 · ADR 0088)
-- ---------------------------------------------------------------------
-- v0.78.0 (ADR 0089): las cifras de abril, con el AT/EP corregido (AF-84) y el IRPF calculado (§4.4 y §4.5 del diseño v0.78.0).
-- Diseño v0.77.0 (13-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo» (abril de 2026):
--   1. las seis nóminas del §3.3, cifra a cifra (bruto, bases de CC y CP, Seguridad Social de empresa y trabajador,
--      IRPF, neto y coste), y la de Marta línea a línea;
--   2. los totales: bruto 10.565,00 · SS empresa 3.454,41 · SS trabajador 687,39 · IRPF 855,18 · neto 9.022,43;
--   3. el asiento: 640 10.565,00 · 642 3.454,41 · 476 4.141,80 · 4751 855,18 · 465 9.022,43;
--   4. el reparto por centro: 01 3.145,47 · 02 3.418,81 · 03 1.718,83 · 04 572,94 · 05 2.802,28 · 90 2.361,08 = 14.019,41;
--   5. el zoom: cada nivel cuadra con diferencia 0; la partida 6 de abril = 14.019,41; marzo sin nóminas detrás;
--   6. Sara (temporal): desempleo de la empresa 6,70 % y del trabajador 1,60 %;
--   7. límites de las bases: por debajo de la mínima del grupo sube a la mínima y avisa; por encima del tope aplica el
--      máximo y la solidaridad; sin convenio o sin tipos del año no se calcula;
--   8. las horas: se guardan por mes y no se cambian con la nómina contabilizada; copiar el convenio al año siguiente;
--   9. RLS: otra empresa no ve ni el convenio, ni las horas, ni el zoom; el borrado completo deja 0 filas.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'nomina@test.local'),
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
-- La nómina de un empleado del caso, por su nombre
create or replace function public.slip(e uuid, n text) returns erp.payslips language sql as $$
  select s.* from erp.payslips s join erp.employees em on em.id = s.employee_id
  join erp.payroll_runs r on r.id = s.run_id and r.status = 'posted' and r.period = '2026-04-30'   -- v0.87.0: mayo también está contabilizada
  where em.company_id = e and em.name = n;
$$;
-- Una línea de la nómina (sección y concepto)
create or replace function public.line(e uuid, n text, sec text, con text) returns numeric language sql as $$
  select pl.amount from erp.payslip_lines pl join erp.employees em on em.id = pl.employee_id
  join erp.payroll_runs r on r.id = pl.run_id and r.period = '2026-04-30'   -- v0.87.0: la de abril (mayo también está contabilizada)
  where em.company_id = e and em.name = n and pl.section = sec and pl.concept = con;
$$;
grant execute on function public.slip(uuid, text), public.line(uuid, text, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- El caso, completo, con la nómina de abril ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e), ('R', (select id from erp.payroll_runs where company_id = e and period = '2026-04-30' and status = 'posted'));
  assert (select v from public.ctx where k = 'R') is not null, 'la nómina de abril, contabilizada';
  assert (select count(*) from erp.payslips s join erp.payroll_runs pr on pr.id = s.run_id where pr.company_id = e and pr.kind = 'monthly' and pr.period = '2026-04-30') = 6, 'seis nóminas';   -- v0.79.0: la liquidación de Luis va aparte; v0.87.0: mayo también está contabilizada
  assert (select status from erp.case_progress(e) where n = 24) = 'done', 'el paso 24 del caso, hecho';
  -- marzo no se toca: sus nóminas siguen siendo el asiento simplificado (sin nómina detrás)
  assert not exists (select 1 from erp.payroll_runs where company_id = e and period < '2026-04-01'), 'sin nóminas antes de abril';
end $$;

-- ---------- 1. Las seis nóminas (§3.3) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); s erp.payslips; x record; begin
  for x in select * from (values
      ('Pedro', 2113.33, 2113.33, 2113.33, 688.95, 137.37, 172.66, 1803.30, 2802.28),
      ('Lucía', 1786.67, 1786.67, 1786.67, 574.41, 116.13, 135.97, 1534.57, 2361.08),
      ('Marta', 1783.33, 1693.33, 1783.33, 580.69, 115.78, 171.20, 1496.35, 2364.02),
      ('Jorge', 1728.33, 1728.33, 1728.33, 563.44, 112.34, 157.45, 1458.54, 2291.77),
      ('Luis',  1576.67, 1576.67, 1576.67, 514.00, 102.49, 108.95, 1365.23, 2090.67),
      ('Sara',  1576.67, 1576.67, 1576.67, 532.92, 103.28, 108.95, 1364.44, 2109.59))
      v(n, gross, cc, cp, er, ee, irpf, net, cost) loop
    s := public.slip(e, x.n);
    assert s.salary + s.extra_accrual = x.gross, x.n || ': bruto ' || (s.salary + s.extra_accrual);
    assert s.cc_base = x.cc, x.n || ': base CC ' || s.cc_base;
    assert s.cp_base = x.cp, x.n || ': base CP ' || s.cp_base;
    assert s.ss_employer = x.er, x.n || ': SS empresa ' || s.ss_employer;
    assert s.ss_employee = x.ee, x.n || ': SS trabajador ' || s.ss_employee;
    assert s.irpf = x.irpf, x.n || ': IRPF ' || s.irpf;
    assert s.net = x.net, x.n || ': neto ' || s.net;
    assert s.employer_cost = x.cost, x.n || ': coste ' || s.employer_cost;
    assert s.warnings = '[]'::jsonb, x.n || ': sin avisos (lejos de los límites)';
  end loop;
  -- Marta, paso a paso: devengos
  assert public.line(e, 'Marta', 'earning', 'base_salary') = 1400, 'Marta: salario base 1.400';
  assert public.line(e, 'Marta', 'earning', 'TRANSP') = 60, 'plus de transporte 60';
  assert public.line(e, 'Marta', 'earning', 'extra_prorata') = 233.33, 'prorrata de pagas 233,33';
  assert public.line(e, 'Marta', 'earning', 'overtime') = 90, '6 horas extra × 15 = 90';
  assert public.line(e, 'Marta', 'earning', 'seniority') is null, 'sin trienios: sin línea de antigüedad';
  assert public.line(e, 'Marta', 'base', 'cc_base') = 1693.33 and public.line(e, 'Marta', 'base', 'cp_base') = 1783.33, 'bases CC y CP';
  -- Seguridad Social de la empresa
  assert public.line(e, 'Marta', 'employer', 'common') = 399.63, 'CC 1.693,33 × 23,60 %';
  assert public.line(e, 'Marta', 'employer', 'unemployment_indefinite') = 98.08, 'desempleo 1.783,33 × 5,50 %';
  assert public.line(e, 'Marta', 'employer', 'fogasa') = 3.57, 'FOGASA × 0,20 %';
  assert public.line(e, 'Marta', 'employer', 'training') = 10.70, 'FP × 0,60 %';
  assert public.line(e, 'Marta', 'employer', 'mei') = 12.70, 'MEI 1.693,33 × 0,75 % (sobre la base de CC)';
  assert public.line(e, 'Marta', 'employer', 'at_ep') = 34.77, 'AT/EP 1.783,33 × 1,95 % (v0.78.0, AF-84)';
  assert public.line(e, 'Marta', 'employer', 'overtime') = 21.24, 'horas extra 90 × 23,60 %';
  -- Seguridad Social del trabajador
  assert public.line(e, 'Marta', 'employee', 'common') = 79.59, 'CC 1.693,33 × 4,70 %';
  assert public.line(e, 'Marta', 'employee', 'unemployment_indefinite') = 27.64, 'desempleo × 1,55 %';
  assert public.line(e, 'Marta', 'employee', 'training') = 1.78, 'FP × 0,10 %';
  assert public.line(e, 'Marta', 'employee', 'mei') = 2.54, 'MEI 1.693,33 × 0,15 %';
  assert public.line(e, 'Marta', 'employee', 'overtime') = 4.23, 'horas extra 90 × 4,70 %';
  assert public.line(e, 'Marta', 'irpf', 'irpf') = 171.20, 'IRPF 9,60 % de 1.783,33 (v0.78.0: calculado y regularizado)';
  -- antigüedad de Pedro: 2 trienios × 30
  assert public.line(e, 'Pedro', 'earning', 'seniority') = 60, 'Pedro: 2 trienios × 30 = 60';
  assert public.line(e, 'Pedro', 'earning', 'extra_prorata') = 293.33, 'Pedro: prorrata (1.700 + 60) × 2 / 12';
end $$;

-- ---------- 2. Totales y 3. Asiento ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r uuid := (select v from public.ctx where k = 'R'); j uuid; begin
  assert (select sum(salary + extra_accrual) from erp.payslips where run_id = r) = 10565.00, 'bruto 10.565,00';
  assert (select sum(ss_employer) from erp.payslips where run_id = r) = 3454.41, 'SS empresa 3.454,41';
  assert (select sum(ss_employee) from erp.payslips where run_id = r) = 687.39, 'SS trabajador 687,39';
  assert (select sum(irpf) from erp.payslips where run_id = r) = 855.18, 'IRPF 855,18';
  assert (select sum(net) from erp.payslips where run_id = r) = 9022.43, 'neto 9.022,43';
  j := (select entry_id from erp.payroll_runs where id = r);
  assert (select posting_date from erp.journal_entries where id = j) = '2026-04-30', 'asiento del 30-04-2026';
  assert (select sum(l.debit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = j and g.account_no like '640%') = 10565.00, '640 D 10.565,00';
  assert (select sum(l.debit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = j and g.account_no like '642%') = 3454.41, '642 D 3.454,41';
  assert (select sum(l.credit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = j and g.account_no like '476%') = 4141.80, '476 H 4.141,80';
  assert (select sum(l.credit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = j and g.account_no like '4751%') = 855.18, '4751 H 855,18';
  assert (select sum(l.credit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = j and g.account_no like '465%') = 9022.43, '465 H 9.022,43';
  assert (select sum(debit) from erp.journal_lines where entry_id = j) = 14019.41 and (select sum(credit) from erp.journal_lines where entry_id = j) = 14019.41, 'cuadra: 14.019,41';
  -- 6. Sara, temporal
  assert (select (d->>'employer_pct')::numeric from erp.payslips s, jsonb_array_elements(s.ss_detail) d
          where s.run_id = r and s.employee_id = (select id from erp.employees where company_id = e and name = 'Sara') and d->>'concept' = 'unemployment_temporary') = 6.70, 'Sara: desempleo de la empresa 6,70 %';
  assert public.line(e, 'Sara', 'employer', 'unemployment_temporary') = 105.64 and public.line(e, 'Sara', 'employee', 'unemployment_temporary') = 25.23,
    'Sara: desempleo 1.576,67 × 6,70 % y × 1,60 %';
  assert (public.slip(e, 'Sara')).employer_cost - (public.slip(e, 'Luis')).employer_cost = 18.92, 'Sara cuesta 18,92 € más que Luis';
end $$;

-- ---------- 4. Reparto por centro ----------
do $$ declare r uuid := (select v from public.ctx where k = 'R'); x record; begin
  for x in select * from (values ('01', 3145.47), ('02', 3418.81), ('03', 1718.83), ('04', 572.94), ('05', 2802.28), ('90', 2361.08)) v(c, amt) loop
    assert (select sum(amount) from erp.payroll_center_split(r) where center_code = x.c) = x.amt,
      'centro ' || x.c || ': ' || (select sum(amount) from erp.payroll_center_split(r) where center_code = x.c);
  end loop;
  assert (select sum(amount) from erp.payroll_center_split(r)) = 14019.41, 'la suma por centro = 640 + 642';
  assert not exists (select 1 from erp.payroll_center_split(r) where center_id is null), 'todos con horas';
end $$;

-- ---------- 5. El zoom ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); z jsonb; run jsonb; s jsonb; m jsonb; begin
  z := erp.personnel_drilldown(e, '2026-04-01', '2026-04-30');
  assert (z->'pyg'->>'amount')::numeric = 14019.41, 'partida 6 de abril = 14.019,41';
  assert (z->'accounts'->>'diff')::numeric = 0 and (z->'entries'->>'diff')::numeric = 0, 'cuentas y asientos cuadran';
  assert (select (x->>'amount')::numeric from jsonb_array_elements(z->'accounts'->'items') x where x->>'account' = '640') = 10565.00, 'cuenta 640';
  assert (select (x->>'amount')::numeric from jsonb_array_elements(z->'accounts'->'items') x where x->>'account' = '642') = 3454.41, 'cuenta 642';
  assert jsonb_array_length(z->'entries'->'items') = 1, 'un asiento: el de la nómina';
  assert jsonb_array_length(z->'runs') = 1, 'una nómina';
  run := z->'runs'->0;
  assert (run->>'diff')::numeric = 0 and (run->>'centers_diff')::numeric = 0, 'nóminas y centros cuadran';
  assert jsonb_array_length(run->'payslips') = 6, 'seis empleados';
  for s in select * from jsonb_array_elements(run->'payslips') loop
    assert (s->>'earnings_total')::numeric = (s->>'gross')::numeric and (s->>'employer_total')::numeric = (s->>'ss_employer')::numeric,
      'conceptos de ' || (s->>'name') || ' cuadran';
  end loop;
  select x into m from jsonb_array_elements(run->'payslips') x where x->>'name' = 'Marta';
  assert (m->'hours'->0->>'extra_hours')::numeric = 6 and (m->'hours'->0->>'amount')::numeric = 2364.02, 'Marta: 160 + 6 h en el 02, 2.364,02';
  -- el primer trimestre: la partida 6 cuadra con sus cuentas y asientos, pero sin nóminas detrás (asientos simplificados)
  z := erp.personnel_drilldown(e, '2026-03-01', '2026-03-31');
  assert (z->'pyg'->>'amount')::numeric = 12675 and (z->'accounts'->>'diff')::numeric = 0 and (z->'entries'->>'diff')::numeric = 0, 'marzo: 12.675 y cuadra';
  assert jsonb_array_length(z->'runs') = 0 and (z->'entries'->'items'->0->>'run_id') is null, 'marzo: sin nómina detrás';
  z := erp.personnel_drilldown(e, '2026-01-01', '2026-04-30');
  assert (z->'pyg'->>'amount')::numeric = 13100 + 12675 + 12675 + 14019.41 and (z->'entries'->>'diff')::numeric = 0, 'enero a abril';
  assert public.falla(format('select erp.personnel_drilldown(%L, %L, %L)', e, '2025-12-01', '2026-01-31'), 'one fiscal year'), 'un solo ejercicio';
end $$;

-- ---------- 7. Límites de las bases y años sin convenio o sin tipos ----------
do $$ declare o uuid; lo uuid; hi uuid; c jsonb; begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Taller de Límites (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into o;
  insert into public.ctx values ('O', o);
  perform erp.create_fiscal_year(o, 2026);
  perform erp.save_agreement(jsonb_build_object('company_id', o, 'year', 2026, 'seniority_amount', 0, 'extra_payments', 2, 'extra_prorated', true,
    'groups', '[{"code": "BAJO", "name": "Aprendiz", "ss_group": 10, "base_salary": 900},
                {"code": "ALTO", "name": "Dirección", "ss_group": 1, "base_salary": 6000}]'::jsonb));
  lo := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Prueba baja', 'hire_date', '2026-01-01', 'agreement_group', 'BAJO', 'irpf_pct', 2));
  hi := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Prueba alta', 'hire_date', '2026-01-01', 'agreement_group', 'ALTO', 'irpf_pct', 30));
  -- por debajo: 900 + 150 = 1.050 < 1.424,40 (grupo 10) → sube a la mínima y avisa
  c := erp.payslip_calc(lo, '2026-05-31');
  assert (c->>'cc_base')::numeric = 1424.40 and (c->>'cp_base')::numeric = 1424.40, 'sube a la base mínima del grupo';
  assert c->'warnings' @> '[{"code": "raised_to_min_base"}]', 'y avisa';
  assert (c->>'salary')::numeric = 1050, 'el bruto no cambia';
  -- por encima: 6.000 + 1.000 = 7.000 > 5.101,20 → tope y solidaridad (tramo 1: 510,12 × 0,96 % = 4,90; tramo 2: 1.388,68 × 1,04 % = 14,44)
  c := erp.payslip_calc(hi, '2026-05-31');
  assert (c->>'cc_base')::numeric = 5101.20 and (c->>'cp_base')::numeric = 5101.20, 'aplica el tope';
  assert c->'warnings' @> '[{"code": "capped"}]', 'y lo dice';
  assert (select (d->>'employer')::numeric from jsonb_array_elements(c->'ss_detail') d where d->>'concept' = 'solidarity_1') = 4.90, 'solidaridad tramo 1';
  assert (select (d->>'employer')::numeric from jsonb_array_elements(c->'ss_detail') d where d->>'concept' = 'solidarity_2') = 14.44, 'solidaridad tramo 2';
  -- sin convenio del año (2027 tampoco tiene tipos): no se calcula
  assert public.falla(format('select erp.payslip_calc(%L, %L)', lo, '2027-01-31'), 'no contribution rates'), 'sin tipos de 2027, no se calcula';
  insert into public.ctx values ('LO', lo);
end $$;
reset role;
-- con los tipos de 2027 (solo en la prueba) pero sin convenio de 2027: tampoco
insert into erp.ss_limits (year, max_base, min_base, solidarity_1, solidarity_2, legal_reference)
select 2027, max_base, min_base, solidarity_1, solidarity_2, 'prueba' from erp.ss_limits where year = 2026;
set role authenticated;
do $$ declare o uuid := (select v from public.ctx where k = 'O'); lo uuid := (select v from public.ctx where k = 'LO'); begin
  assert public.falla(format('select erp.payslip_calc(%L, %L)', lo, '2027-01-31'), 'no labour agreement'), 'sin convenio de 2027, no se calcula';
  -- copiar el convenio a 2027 (pronóstico)
  perform erp.copy_agreement(o, 2026, 2027);
  assert (select count(*) from erp.agreement_groups g join erp.labor_agreements a on a.id = g.agreement_id where a.company_id = o and a.year = 2027) = 2, 'copiado';
  assert public.falla(format('select erp.copy_agreement(%L, 2026, 2027)', o), 'already exists'), 'una vez';
end $$;
reset role;
delete from erp.ss_limits where year = 2027;
set role authenticated;

-- ---------- 8. Las horas ----------
-- v0.87.0: el caso ya trae mayo contabilizado (el cierre real del pronóstico); el mes abierto de la prueba pasa a junio
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m uuid; n int; begin
  m := (select id from erp.employees where company_id = e and name = 'Marta');
  assert public.falla(format('select erp.save_payroll_hours(%L::jsonb)', jsonb_build_object('company_id', e, 'period', '2026-04-30',
    'rows', jsonb_build_array(jsonb_build_object('employee_id', m, 'center_code', '02', 'normal_hours', 160)))), 'already posted'),
    'con la nómina contabilizada no se cambian las horas';
  n := erp.save_payroll_hours(jsonb_build_object('company_id', e, 'period', '2026-06-15',
    'rows', jsonb_build_array(jsonb_build_object('employee_id', m, 'center_code', '02', 'normal_hours', 150, 'extra_hours', 4),
                              jsonb_build_object('employee_id', m, 'center_code', '03', 'normal_hours', 10),
                              jsonb_build_object('employee_id', m, 'center_code', '04', 'normal_hours', 0))));
  assert n = 2, 'dos filas (la vacía no cuenta)';
  assert (select count(*) from erp.payroll_hours where employee_id = m and period = '2026-06-30') = 2, 'guardadas en el último día del mes';
  assert ((erp.payslip_calc(m, '2026-06-30'))->>'overtime')::numeric = 60, 'junio: 4 horas extra × 15';
  assert public.falla(format('select erp.save_payroll_hours(%L::jsonb)', jsonb_build_object('company_id', e, 'period', '2026-06-30',
    'rows', jsonb_build_array(jsonb_build_object('employee_id', m, 'center_code', 'ZZ', 'normal_hours', 1)))), 'not found'), 'centro que no existe';
  assert public.falla(format('select erp.save_agreement(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026,
    'groups', '[{"code": "X", "name": "X", "ss_group": 1, "base_salary": 1}]'::jsonb)), 'payrolls posted'), 'convenio con nóminas: no se cambia';
end $$;

-- ---------- 9. Permisos y borrado ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r uuid := (select v from public.ctx where k = 'R'); begin
  assert not exists (select 1 from erp.labor_agreements where company_id = e), 'RLS: otra empresa no ve el convenio';
  assert not exists (select 1 from erp.agreement_groups where company_id = e) and not exists (select 1 from erp.agreement_bonuses where company_id = e), 'ni sus tablas';
  assert not exists (select 1 from erp.payroll_hours where company_id = e), 'ni las horas';
  assert not exists (select 1 from erp.payslip_lines where company_id = e), 'ni los conceptos';
  assert not exists (select 1 from erp.payroll_center_split(r)), 'ni el reparto';
  assert public.falla(format('select erp.personnel_drilldown(%L, %L, %L)', e, '2026-04-01', '2026-04-30'), 'not found'), 'ni el zoom';
  assert public.falla(format('select erp.save_agreement(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2030,
    'groups', '[{"code": "X", "name": "X", "ss_group": 1, "base_salary": 1}]'::jsonb)), 'permission'), 'ni guarda convenio';
  assert public.falla(format('select erp.save_payroll_hours(%L::jsonb)', jsonb_build_object('company_id', e, 'period', '2026-06-30')), 'permission'), 'ni horas';
  assert public.falla('insert into erp.payroll_hours (company_id, employee_id, period, center_id) values (gen_random_uuid(), gen_random_uuid(), current_date, gen_random_uuid())',
    'permission denied'), 'sin escritura directa';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; t text; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  foreach t in array array['labor_agreements', 'agreement_groups', 'agreement_bonuses', 'payroll_hours', 'payslip_lines', 'payslips', 'employees'] loop
    execute format('select count(*) from erp.%I where company_id = %L', t, e) into n;
    assert n = 0, 'borrado: ' || t;
  end loop;
  assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
end $$;

\echo 'FASE 100 OK · Nómina I'
