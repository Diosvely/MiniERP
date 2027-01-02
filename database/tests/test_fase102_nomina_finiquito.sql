-- =====================================================================
-- PRUEBAS FASE 102 · Nómina III: liquidación, finiquito e indemnización (migración 0118 · v0.79.0 · ADR 0090)
-- ---------------------------------------------------------------------
-- Diseño v0.79.0 (13-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo»:
--   1. Luis, despido objetivo el 31-05-2026 (§3): 12,41 días de vacaciones → 537,77; indemnización 2.243,84 (exenta y
--      sin cotizar); SS de las vacaciones 34,97 / 175,32; IRPF de mayo 0 (lo retenido no se devuelve); líquido
--      4.220,82; asiento 640 2.114,44 · 641 2.243,84 · 642 689,32 · 476 826,78 · 465 4.220,82 (cuadra 5.047,60);
--   2. el zoom: la 641 de mayo baja a la liquidación de Luis y a sus conceptos, y cuadra; el modelo 111 y la 465 / 476;
--   3. el comparador de causas;
--   4. la baja: Luis no entra en las nóminas de mayo ni de junio;
--   5. casos: fin de contrato temporal (12 días, tributa y no cotiza); improcedente reconocido en conciliación por
--      encima de la legal (la legal exenta, el exceso tributa y cotiza); objetivo con más de 12 mensualidades (tope);
--      improcedente anterior al 12-02-2012 (45 días; tope de 720 días, AF-95); objetivo pactado (AF-94); lo pactado con otra
--      causa (AF-96); dimisión (sin indemnización); pagas no prorrateadas (la parte
--      pendiente entra en el finiquito); cese a mitad de mes; deshacer;
--   6. RLS: otra empresa no ve ni hace bajas.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'baja@test.local'),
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
create or replace function public.emp(e uuid, n text) returns uuid language sql as $$
  select id from erp.employees where company_id = e and name = n;
$$;
-- Lo que mueve un asiento en una cuenta (debe − haber)
create or replace function public.mov(j uuid, acc text) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
  where l.entry_id = j and g.account_no like acc || '%';
$$;
create or replace function public.calc(emp uuid, d date, cause text, taken numeric default 0, rec boolean default false, agreed numeric default null)
returns jsonb language sql as $$
  select erp.termination_calc(jsonb_build_object('employee_id', emp, 'date', d, 'cause', cause, 'vacation_days_taken', taken,
                                                 'recognized', rec, 'agreed_indemnity', agreed));
$$;
grant execute on function public.emp(uuid, text), public.mov(uuid, text), public.calc(uuid, date, text, numeric, boolean, numeric) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. Luis (§3) ----------
do $$ declare r jsonb; e uuid; t erp.terminations; d jsonb; s erp.payslips; j uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e), ('L', public.emp(e, 'Luis'));
  select * into t from erp.terminations where company_id = e and status = 'posted';
  assert t.employee_id = public.emp(e, 'Luis') and t.termination_date = '2026-05-31' and t.cause = 'objective', 'la baja de Luis, cargada por el caso';
  insert into public.ctx values ('R', t.run_id);
  d := t.detail;
  -- datos de Luis: alta 01-03-2024 (2 años y 3 meses, sin trienios), peón 1.300, prorrateadas, transporte 60
  assert (d->'service'->>'start')::date = '2024-03-01' and (d->'service'->>'months')::int = 27 and (d->'service'->>'years')::numeric = 2.25, '2 años y 3 meses';
  assert not exists (select 1 from jsonb_array_elements(d->'lines') l where l->>'concept' = 'seniority'), 'sin trienios';
  -- §3.1 · el salario de mayo, igual que abril
  assert (d->'month'->>'salary')::numeric = 1576.67 and (d->'month'->>'days')::int = 30, 'salario de mayo 1.300 + 60 + 216,67';
  -- vacaciones: 30 × 151 / 365 = 12,41 días × 1.300 / 30
  assert (d->'holidays'->>'days_in_year')::int = 151 and (d->'holidays'->>'accrued')::numeric = 12.41, '12,41 días';
  assert (d->'holidays'->>'day_salary')::numeric = 43.3333 and (d->'holidays'->>'amount')::numeric = 537.77, 'vacaciones 537,77';
  assert (d->'extras'->>'pending')::numeric = 0, 'pagas prorrateadas: nada pendiente';
  -- indemnización: 18.200 / 365 = 49,8630 × 20 × 2,25; el tope de 12 mensualidades (18.200) no se aplica
  assert (d->'regulator'->>'annual')::numeric = 18200 and (d->'regulator'->>'daily')::numeric = 49.8630, 'salario regulador 18.200 (sin el transporte)';
  assert (d->'indemnity'->>'legal')::numeric = 2243.84 and (d->'indemnity'->>'paid')::numeric = 2243.84, 'indemnización 2.243,84';
  assert (d->'indemnity'->>'cap')::numeric = 18200 and not (d->'indemnity'->>'capped')::boolean, 'tope 18.200, no se aplica';
  assert (d->'indemnity'->>'exempt')::numeric = 2243.84 and (d->'indemnity'->>'taxable')::numeric = 0, 'exenta (objetivo por causas económicas)';
  assert (d->'indemnity'->>'no_contribution')::numeric = 2243.84 and (d->'indemnity'->>'contributes')::numeric = 0, 'no cotiza (art. 147.2.c LGSS)';
  assert (d->>'gross')::numeric = 4358.28, 'total devengado 4.358,28';
  -- §3.2 · Seguridad Social: mayo como abril + la liquidación complementaria de las vacaciones
  assert (d->'month'->>'ss_employee')::numeric = 102.49 and (d->'month'->>'ss_employer')::numeric = 514.00, 'mayo como abril';
  assert (d->'complementary'->>'base')::numeric = 537.77, 'base de la complementaria: las vacaciones';
  assert (d->'complementary'->>'ss_employee')::numeric = 34.97 and (d->'complementary'->>'ss_employer')::numeric = 175.32, 'vacaciones 34,97 / 175,32';
  assert (select string_agg((x->>'employer')::text, ' ' order by o) from jsonb_array_elements(d->'complementary'->'detail') with ordinality y(x, o))
       = '126.91 29.58 1.08 3.23 4.03 10.49', 'desglose de la empresa: 126,91 + 29,58 + 1,08 + 3,23 + 4,03 + 10,49';
  assert (d->>'ss_employee')::numeric = 137.46 and (d->>'ss_employer')::numeric = 689.32, 'total 137,46 / 689,32';
  -- §3.3 · IRPF al cese: retribuciones reales 8.421,12, por debajo del límite (15.876): cuota 0; lo retenido no se devuelve
  assert (d->'irpf_detail'->>'retrib')::numeric = 8421.12, 'retribuciones del año 8.421,12 (la indemnización exenta no cuenta)';
  assert (d->'irpf_detail'->'forecast'->>'months')::int = 0, 'no quedan meses';
  assert (d->'irpf_detail'->>'exclusion_limit')::numeric = 15876 and (d->'irpf_detail'->>'below_limit')::boolean, 'límite sin retención 15.876';
  assert (d->'irpf_detail'->>'quota')::numeric = 0 and (d->'irpf_detail'->>'retained')::numeric = 435.80, 'cuota 0; retenido 4 × 108,95 = 435,80';
  assert d->'irpf_detail'->>'mode' = 'regularized' and (d->>'irpf_pct')::numeric = 0 and (d->>'irpf')::numeric = 0, 'IRPF de mayo 0';
  -- §3.4 · líquido y asiento
  assert (d->>'net')::numeric = 4220.82, 'líquido 4.220,82';
  s := (select x from erp.payslips x where x.run_id = t.run_id);
  assert s.salary = 2114.44 and s.indemnity = 2243.84 and s.ss_employee = 137.46 and s.ss_employer = 689.32 and s.irpf = 0 and s.net = 4220.82
     and s.employer_cost = 5047.60 and s.irpf_base = 2114.44, 'la nómina del finiquito';
  j := (select entry_id from erp.payroll_runs where id = t.run_id);
  assert (select kind from erp.payroll_runs where id = t.run_id) = 'termination', 'guardada como liquidación';
  assert public.mov(j, '640') = 2114.44 and public.mov(j, '641') = 2243.84 and public.mov(j, '642') = 689.32, 'debe: 640 · 641 · 642';
  assert public.mov(j, '476') = -826.78 and public.mov(j, '4751') = 0 and public.mov(j, '465') = -4220.82, 'haber: 476 · 4751 · 465';
  assert (select sum(debit) from erp.journal_lines where entry_id = j) = 5047.60 and (select sum(credit) from erp.journal_lines where entry_id = j) = 5047.60, 'cuadra: 5.047,60';
  assert (select posting_date from erp.journal_entries where id = j) = '2026-05-31', 'fecha del asiento';
  -- §2.7 · baja
  assert (select end_date from erp.employees where id = t.employee_id) = '2026-05-31', 'Luis, de baja el 31-05-2026';
  -- el paso del caso
  assert exists (select 1 from erp.case_steps where case_key = 'salsas_laurisilva' and n = 25 and screen = 'payroll_termination'), 'paso 25 del caso';
  -- las líneas: vacaciones, indemnización (exenta, no cotiza) y la complementaria
  assert (select qty = 12.41 and price = 43.3333 and amount = 537.77 from erp.payslip_lines where run_id = t.run_id and concept = 'holidays'), 'línea de vacaciones';
  assert (select section = 'indemnity' and tax = 'exempt' and not contributes and amount = 2243.84 and qty = 2.25 and price = 49.8630
          from erp.payslip_lines where run_id = t.run_id and concept = 'indemnity_legal'), 'línea de la indemnización';
  assert (select sum(amount) from erp.payslip_lines where run_id = t.run_id and section = 'employee') = 137.46, 'cuotas del trabajador';
  assert (select sum(amount) from erp.payslip_lines where run_id = t.run_id and section = 'employer') = 689.32, 'cuotas de la empresa';
  -- el plus de transporte es extrasalarial (no entra en el regulador ni en el día de vacaciones); abril no cambia
  assert (select salary_kind = 'non_salary' and contributes and tax = 'taxable' from erp.agreement_bonuses b join erp.labor_agreements a on a.id = b.agreement_id
          where a.company_id = e and b.code = 'TRANSP'), 'transporte: extrasalarial, cotiza y tributa';
  assert (select sum(ps.net) from erp.payslips ps join erp.payroll_runs pr on pr.id = ps.run_id where pr.company_id = e and pr.period = '2026-04-30' and pr.kind = 'monthly') = 9022.43,
    'abril no cambia: neto 9.022,43';
end $$;

-- ---------- 2. Zoom, modelo 111 y comprobaciones ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); z jsonb; run jsonb; p jsonb; begin
  z := erp.personnel_drilldown(e, '2026-05-01', '2026-05-31');
  -- v0.87.0: el caso ya trae la nómina de mayo contabilizada (11.928,74, los otros cinco); la liquidación sigue igual
  assert (z->'pyg'->>'amount')::numeric = 5047.60 + 11928.74, 'partida 6 de mayo: 5.047,60 de Luis + 11.928,74 de los demás';
  assert (select (a->>'amount')::numeric from jsonb_array_elements(z->'accounts'->'items') a where a->>'account' = '641') = 2243.84, 'la 641 en el zoom';
  assert (z->'accounts'->>'diff')::numeric = 0 and (z->'entries'->>'diff')::numeric = 0, 'cuentas y asientos cuadran';
  assert (select sum((x->'by_account'->>'641')::numeric) from jsonb_array_elements(z->'entries'->'items') x) = 2243.84, 'el asiento lleva la 641';
  run := (select x from jsonb_array_elements(z->'runs') x where x->>'kind' = 'termination');
  assert jsonb_array_length(z->'runs') = 2 and run->>'kind' = 'termination' and run->'termination'->>'cause' = 'objective', 'baja a la liquidación';
  assert (run->>'diff')::numeric = 0 and (run->>'centers_diff')::numeric = 0, 'la liquidación cuadra con el asiento';
  p := run->'payslips'->0;
  assert p->>'name' = 'Luis' and (p->>'gross')::numeric = 4358.28 and (p->>'indemnity')::numeric = 2243.84 and (p->>'cost')::numeric = 5047.60, 'Luis: 5.047,60';
  assert (p->>'earnings_total')::numeric = 4358.28 and (p->>'employer_total')::numeric = 689.32, 'sus conceptos cuadran';
  assert exists (select 1 from jsonb_array_elements(p->'lines') l where l->>'concept' = 'indemnity_legal' and (l->>'amount')::numeric = 2243.84 and l->>'tax' = 'exempt'),
    'y llega al concepto de la indemnización';
  -- abril no cambia en el zoom
  assert (erp.personnel_drilldown(e, '2026-04-01', '2026-04-30')->'pyg'->>'amount')::numeric = 14019.41, 'abril: 14.019,41';
  -- 0164: sin pagar, aún no va al 111. Retenido a 30 de junio: Luis entra con su base de IRPF (la indemnización exenta no) y 0 de retención
  assert (select sum(base) from erp.withholding_waiting(e, '2026-06-30') where source = 'payroll') = 12679.44 + 8988.33, 'percepciones 10.565,00 + 2.114,44 (+ mayo 8.988,33 desde la v0.87.0)';
  assert (select sum(amount) from erp.withholding_waiting(e, '2026-06-30') where source = 'payroll') = 855.18 + 750.15, 'retenciones 855,18 (+ mayo 750,15 desde la v0.87.0)';
  -- la 465 y la 476 siguen saliendo de Nóminas
  assert (select status from erp.run_audit_checks(e, 2026) where code = 'payroll_ledger') = 'ok', 'comprobación de la 465 / 476';
end $$;

-- ---------- 3. El comparador de causas ----------
do $$ declare l uuid := (select v from public.ctx where k = 'L'); c jsonb; x record; begin
  c := erp.termination_compare(l, '2026-05-31', 0);
  assert (select string_agg(z->>'cause', ',' order by o) from jsonb_array_elements(c->'causes') with ordinality y(z, o)) = 'resignation,temporary_end,objective,unfair', 'cuatro causas';
  for x in select * from (values ('resignation', 0, 0, 0, 2114.44), ('temporary_end', 1346.30, 0, 1346.30, 3460.74),
                                 ('objective', 2243.84, 2243.84, 0, 4358.28), ('unfair', 3702.33, 3702.33, 0, 5816.77)) v(k, ind, exe, tax, settle) loop
    assert (select (z->>'indemnity')::numeric = x.ind and (z->>'exempt')::numeric = x.exe and (z->>'taxable')::numeric = x.tax
                   and (z->>'settlement')::numeric = x.settle and (z->>'finiquito')::numeric = 2114.44
            from jsonb_array_elements(c->'causes') z where z->>'cause' = x.k), 'comparador: ' || x.k;
  end loop;
  assert (select (z->>'hypothetical')::boolean from jsonb_array_elements(c->'causes') z where z->>'cause' = 'temporary_end'), 'Luis es indefinido: fin de temporal, solo como simulación';
  assert (select (z->>'no_contribution')::numeric from jsonb_array_elements(c->'causes') z where z->>'cause' = 'temporary_end') = 1346.30, 'el fin de temporal no cotiza';
  assert (select (z->>'net')::numeric from jsonb_array_elements(c->'causes') z where z->>'cause' = 'objective') = 4220.82, 'objetivo: 4.220,82';
end $$;

-- ---------- 4. La baja: Luis no entra en mayo ni en junio ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); l uuid := (select v from public.ctx where k = 'L'); r record; begin
  -- la liquidación de otro en mayo, ya no (no hay nómina de mayo, pero sí puede hacerse la de mayo de los demás)
  -- v0.87.0: la nómina de mayo ya viene contabilizada en el caso (el cierre real del pronóstico)
  select pr.id as run_id, (select count(*) from erp.payslips ps where ps.run_id = pr.id) as employees into r
  from erp.payroll_runs pr where pr.company_id = e and pr.period = '2026-05-31' and pr.kind = 'monthly' and pr.status = 'posted';
  assert r.employees = 5 and not exists (select 1 from erp.payslips where run_id = r.run_id and employee_id = l), 'mayo: los otros cinco';
  select * into r from erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-06-30'));
  assert r.employees = 5 and not exists (select 1 from erp.payslips where run_id = r.run_id and employee_id = l), 'junio: Luis no entra';
  -- con mayo contabilizado, no se hace otra baja en mayo ni se deshace la de Luis
  assert public.falla(format('select erp.post_termination(%L)', jsonb_build_object('employee_id', public.emp(e, 'Sara'), 'date', '2026-05-20', 'cause', 'resignation')),
    'already posted'), 'la liquidación incluye el mes: con la nómina de mayo hecha, no';
  assert public.falla(format('select erp.cancel_payroll(%L)', (select v from public.ctx where k = 'R')), 'later payrolls'), 'deshacer la de Luis: primero las nóminas siguientes';
  assert public.falla(format('select erp.post_termination(%L)', jsonb_build_object('employee_id', l, 'date', '2026-07-31', 'cause', 'resignation')),
    'already has a posted termination'), 'una baja por persona';
end $$;

-- ---------- 5. Casos de prueba ----------
do $$ declare o uuid; tmp uuid; unf uuid; old uuid; res uuid; mid uuid; o98 uuid; c jsonb; r jsonb; j uuid; begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Taller de bajas (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into o;
  insert into public.ctx values ('O', o);
  perform erp.create_fiscal_year(o, 2026);
  perform erp.save_agreement(jsonb_build_object('company_id', o, 'year', 2026, 'seniority_amount', 30, 'seniority_years', 3,
    'extra_payments', 2, 'extra_prorated', true, 'extra_with_seniority', true,
    'groups', '[{"code": "OF", "name": "Oficial", "ss_group": 8, "base_salary": 1500}]'::jsonb,
    'bonuses', '[{"code": "TRANSP", "name": "Plus de transporte", "amount": 50, "contributes": true, "salary_kind": "non_salary", "tax": "taxable", "unit": "month"}]'::jsonb));
  tmp := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Temporal', 'hire_date', '2025-06-01', 'agreement_group', 'OF',
    'contract_type', 'temporary', 'irpf_pct', 10));
  unf := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Improcedente', 'hire_date', '2020-01-15', 'agreement_group', 'OF', 'irpf_pct', 10));
  old := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Veterana', 'hire_date', '1990-01-01', 'agreement_group', 'OF', 'irpf_pct', 15));
  res := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Dimite', 'hire_date', '2026-01-01', 'agreement_group', 'OF', 'irpf_pct', 10));
  mid := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Mitad', 'hire_date', '2026-01-01', 'agreement_group', 'OF', 'irpf_pct', 10));
  -- v0.80.0 · AF-95: antigüedad de 1998 (el tramo anterior al 12-02-2012 no llega a 720 días)
  o98 := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Antigua', 'hire_date', '1998-02-01', 'agreement_group', 'OF', 'irpf_pct', 15));
  insert into public.ctx values ('RES', res);

  -- fin de contrato temporal: 12 días por año, TRIBUTA y no cotiza (21.000 / 365 = 57,5342 × 12 × 1 año)
  c := public.calc(tmp, '2026-05-31', 'temporary_end');
  assert (c->'regulator'->>'annual')::numeric = 21000 and (c->'service'->>'months')::int = 12, 'temporal: 1 año, regulador 21.000 (sin el transporte)';
  assert (c->'indemnity'->>'days_per_year')::int = 12 and (c->'indemnity'->>'legal')::numeric = 690.41, 'temporal: 690,41';
  assert (c->'indemnity'->>'exempt')::numeric = 0 and (c->'indemnity'->>'taxable')::numeric = 690.41, 'temporal: no está exenta';
  assert (c->'indemnity'->>'no_contribution')::numeric = 690.41 and (c->'complementary'->>'base')::numeric = (c->'holidays'->>'amount')::numeric, 'temporal: no cotiza';
  assert (c->>'irpf_base')::numeric = (c->'month'->>'taxable')::numeric + (c->'holidays'->>'amount')::numeric + 690.41, 'temporal: la indemnización entra en el IRPF';
  assert (c->>'irpf')::numeric = round((c->>'irpf_base')::numeric * 0.10, 2), 'temporal: retención del 10 % también sobre la indemnización';
  assert (select tax = 'taxable' from jsonb_to_record((select l from jsonb_array_elements(c->'lines') l where l->>'concept' = 'indemnity_legal')) as x(tax text)), 'línea: tributa';
  assert public.falla(format('select erp.post_termination(%L)', jsonb_build_object('employee_id', unf, 'date', '2026-05-31', 'cause', 'temporary_end')),
    'needs a temporary contract'), 'fin de temporal solo con contrato temporal';

  -- improcedente reconocido en conciliación por encima de la legal: la legal exenta; el exceso tributa (−30 %) y cotiza
  c := public.calc(unf, '2026-05-31', 'unfair', 0, true, 15000);
  assert (c->'service'->>'months')::int = 77 and (c->'regulator'->>'annual')::numeric = 21840, 'improcedente: 77 meses, (1.500 + 2 trienios) × 14';
  assert (c->'indemnity'->>'days_per_year')::int = 33 and (c->'indemnity'->>'legal')::numeric = 12670.19, 'improcedente: 33 días → 12.670,19';
  assert (c->'indemnity'->>'paid')::numeric = 15000 and (c->'indemnity'->>'excess')::numeric = 2329.81, 'pactado 15.000: exceso 2.329,81';
  assert (c->'indemnity'->>'exempt')::numeric = 12670.19 and (c->'indemnity'->>'taxable')::numeric = 2329.81, 'la legal exenta; el exceso tributa';
  assert (c->'indemnity'->>'reduction')::numeric = 698.94, 'reducción del 30 % (más de 2 años)';
  assert (c->'indemnity'->>'contributes')::numeric = 2329.81 and (c->'complementary'->>'base')::numeric = (c->'holidays'->>'amount')::numeric + 2329.81, 'el exceso cotiza';
  assert (c->>'irpf_base')::numeric = (c->'month'->>'taxable')::numeric + (c->'holidays'->>'amount')::numeric + 2329.81, 'IRPF sobre el exceso';
  -- sin conciliación ni sentencia, nada exento
  c := public.calc(unf, '2026-05-31', 'unfair', 0, false, null);
  assert (c->'indemnity'->>'exempt')::numeric = 0 and (c->'indemnity'->>'taxable')::numeric = 12670.19, 'improcedente sin reconocer: tributa';
  assert (c->'indemnity'->>'contributes')::numeric = 0, 'pero la legal no cotiza';
  assert public.falla(format('select public.calc(%L, %L, %L, 0, true, 1000)', unf, '2026-05-31', 'unfair'), 'cannot be lower'), 'lo pactado no baja de la legal';

  -- objetivo con más de 12 mensualidades: el tope (el salario anual)
  c := public.calc(old, '2026-05-31', 'objective');
  assert (c->'indemnity'->>'capped')::boolean and (c->'indemnity'->>'legal')::numeric = (c->'regulator'->>'annual')::numeric
     and (c->'indemnity'->>'raw')::numeric > (c->'indemnity'->>'legal')::numeric, 'objetivo: tope de 12 mensualidades';
  -- improcedente con antigüedad anterior al 12-02-2012: 45 días hasta esa fecha y 33 después; manda el tramo anterior
  c := public.calc(old, '2026-05-31', 'unfair', 0, true);
  assert (c->'service'->>'months_pre_2012')::int = 266, 'meses hasta el 12-02-2012';
  assert (c->'indemnity'->>'legal')::numeric = round((c->'regulator'->>'daily')::numeric * 45 * 266 / 12, 2), 'el tramo de 45 días es el tope (más de 720 días de salario)';
  assert (c->'indemnity'->>'legal')::numeric <= round(42 * (c->'regulator'->>'annual')::numeric / 12, 2), 'nunca más de 42 mensualidades';

  -- v0.80.0 · AF-95: con antigüedad anterior al 12-02-2012 y el tramo anterior por debajo, el tope es de 720 días de
  -- salario (DT 11.ª ET), no de 24 mensualidades (730 días)
  c := public.calc(o98, '2026-05-31', 'unfair', 0, true);
  assert (c->'indemnity'->>'capped')::boolean, 'AF-95: con tope';
  assert (c->'indemnity'->>'legal')::numeric = round((c->'regulator'->>'daily')::numeric * 720, 2), 'AF-95: 720 días de salario: ' || (c->'indemnity'->>'legal');
  assert (c->'indemnity'->>'legal')::numeric < round(24 * (c->'regulator'->>'annual')::numeric / 12, 2), 'AF-95: menos que 24 mensualidades';
  -- desde el 12-02-2012 siguen las 24 mensualidades (la objetiva de la Veterana ya lo comprueba con 12)
  -- v0.80.0 · AF-94: despido objetivo con lo pactado por encima de los 20 días: exento hasta lo del improcedente (33 días)
  c := public.calc(unf, '2026-05-31', 'objective', 0, false, 15000);
  assert (c->'indemnity'->>'legal')::numeric = 7678.90 and (c->'indemnity'->>'unfair_limit')::numeric = 12670.19, 'AF-94: legal 20 días y límite del improcedente: ' || (c->'indemnity')::text;
  assert (c->'indemnity'->>'exempt')::numeric = 12670.19 and (c->'indemnity'->>'taxable')::numeric = 2329.81, 'AF-94: exento hasta 12.670,19; tributa el resto';
  assert (c->'indemnity'->>'contributes')::numeric = 15000 - 7678.90, 'AF-94: la cotización no cambia: solo se excluye la legal de 20 días';
  c := public.calc(unf, '2026-05-31', 'objective', 0, false, 10000);
  assert (c->'indemnity'->>'exempt')::numeric = 10000 and (c->'indemnity'->>'taxable')::numeric = 0, 'AF-94: 10.000 pactados, todo exento';
  assert (select l->>'tax' from jsonb_array_elements(c->'lines') l where l->>'concept' = 'indemnity_excess') = 'exempt', 'AF-94: el exceso, exento';
  assert (c->>'irpf_base')::numeric = (c->'month'->>'taxable')::numeric + (c->'holidays'->>'amount')::numeric, 'AF-94: sin IRPF por la indemnización';
  -- v0.80.0 · AF-96: lo pactado solo cuenta en improcedente u objetivo; con otra causa se ignora
  c := public.calc(unf, '2026-05-31', 'resignation', 0, false, 15000);
  assert (c->'indemnity'->>'paid')::numeric = 0 and (c->>'agreed') is null, 'AF-96: pactar en improcedente y pasar a dimisión: indemnización 0';
  c := public.calc(unf, '2026-05-31', 'disciplinary', 0, false, 15000);
  assert (c->'indemnity'->>'paid')::numeric = 0, 'AF-96: despido disciplinario: 0';
  r := erp.post_termination(jsonb_build_object('employee_id', res, 'date', '2026-05-31', 'cause', 'resignation', 'agreed_indemnity', 5000));
  assert (select agreed_indemnity from erp.terminations where id = (r->>'termination_id')::uuid) is null, 'AF-96: no se guarda lo pactado en una dimisión';
  assert (select indemnity from erp.payslips where run_id = (r->>'run_id')::uuid) = 0, 'AF-96: sin indemnización en el recibo';
  perform erp.cancel_payroll((r->>'run_id')::uuid);

  -- dimisión: sin indemnización; se contabiliza sin 641
  r := erp.post_termination(jsonb_build_object('employee_id', res, 'date', '2026-05-31', 'cause', 'resignation', 'vacation_days_taken', 5));
  c := (select detail from erp.terminations where id = (r->>'termination_id')::uuid);
  assert (c->'indemnity'->>'paid')::numeric = 0 and (c->'holidays'->>'days')::numeric = 7.41, 'dimisión: sin indemnización; 12,41 − 5 días';
  j := (select entry_id from erp.payroll_runs where id = (r->>'run_id')::uuid);
  assert public.mov(j, '641') = 0 and not exists (select 1 from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = j and g.account_no like '641%'),
    'dimisión: sin 641';
  assert (select sum(debit) = sum(credit) from erp.journal_lines where entry_id = j), 'cuadra';

  -- cese a mitad de mes: los días trabajados (mes de 30)
  c := public.calc(mid, '2026-05-15', 'resignation');
  assert (c->'month'->>'days')::int = 15 and (c->'month'->>'salary')::numeric = round((1500 + 50 + 250) * 0.5, 2), 'mitad de mes: 15 días';
  assert (c->'holidays'->>'days_in_year')::int = 135, 'vacaciones hasta el 15-05';

  -- deshacer la dimisión: vuelve a estar de alta
  perform erp.cancel_payroll((r->>'run_id')::uuid);
  assert (select status from erp.terminations where id = (r->>'termination_id')::uuid) = 'cancelled', 'baja anulada';
  assert (select end_date from erp.employees where id = res) is null, 'de alta otra vez';
  assert (select count(*) from erp.payroll_runs where company_id = o and status = 'posted') = 0, 'sin nóminas contabilizadas';
end $$;

-- pagas no prorrateadas: la parte devengada y no cobrada entra en el finiquito (1.800 × 2 / 12 = 300 al mes)
do $$ declare p uuid; w uuid; m int; r jsonb; c jsonb; j uuid; begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Pagas sin prorratear (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into p;
  perform erp.create_fiscal_year(p, 2026);
  w := erp.save_employee(jsonb_build_object('company_id', p, 'name', 'Sin prorrata', 'hire_date', '2026-01-01', 'monthly_salary', 1800,
    'extra_payments', 2, 'extra_prorated', false, 'irpf_pct', 10));
  for m in 1..4 loop perform erp.run_payroll(jsonb_build_object('company_id', p, 'period', make_date(2026, m, 1))); end loop;
  c := public.calc(w, '2026-05-31', 'resignation');
  assert (c->'extras'->>'previous')::numeric = 1200 and (c->'extras'->>'this_month')::numeric = 300 and (c->'extras'->>'pending')::numeric = 1500,
    'pendiente: enero a abril (1.200) + mayo (300)';
  assert (c->'holidays'->>'amount')::numeric = 744.60, 'vacaciones 12,41 × 60';
  assert (c->>'gross')::numeric = 1800 + 744.60 + 1500, 'el finiquito cobra la paga pendiente';
  assert (c->>'irpf_base')::numeric = 4044.60 and (c->>'irpf')::numeric = 404.46, 'la paga tributa al cobrarse';
  assert (c->'complementary'->>'base')::numeric = 744.60, 'la paga no cotiza otra vez (ya cotizó por la prorrata)';
  r := erp.post_termination(jsonb_build_object('employee_id', w, 'date', '2026-05-31', 'cause', 'resignation'));
  j := (select entry_id from erp.payroll_runs where id = (r->>'run_id')::uuid);
  assert public.mov(j, '640') = 1800 + 744.60 + 300, '640: salario, vacaciones y la paga de mayo';
  assert (select sum(l.debit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = j and g.account_no like '465%') = 1500, '465 debe: la paga pendiente';
  assert (select sum(debit) = sum(credit) from erp.journal_lines where entry_id = j), 'cuadra';
  -- la 465 queda con el líquido del finiquito: lo devengado de enero a abril se ha cancelado
  assert (select sum(l.credit - l.debit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
          join erp.journal_entries je on je.id = l.entry_id where je.company_id = p and g.account_no like '465%')
       = (select sum(net) from erp.payslips s join erp.payroll_runs pr on pr.id = s.run_id where pr.company_id = p and pr.status = 'posted'),
    '465 = líquidos pendientes de pago';
  assert (select status from erp.run_audit_checks(p, 2026) where code = 'payroll_ledger') = 'ok', 'comprobación de la 465 / 476';
end $$;

-- ---------- 6. Permisos ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); l uuid := (select v from public.ctx where k = 'L'); res uuid := (select v from public.ctx where k = 'RES'); begin
  assert not exists (select 1 from erp.terminations where company_id = e), 'RLS: otra empresa no ve las bajas';
  assert public.falla(format('select public.calc(%L, %L, %L)', l, '2026-05-31', 'objective'), 'not found'), 'ni el cálculo';
  assert public.falla(format('select erp.termination_compare(%L, %L, 0)', l, '2026-05-31'), 'not found'), 'ni el comparador';
  assert public.falla(format('select erp.post_termination(%L)', jsonb_build_object('employee_id', res, 'date', '2026-05-31', 'cause', 'resignation')),
    'permission'), 'ni hace bajas';
  assert public.falla(format('select erp.cancel_payroll(%L)', (select v from public.ctx where k = 'R')), 'permission'), 'ni las deshace';
  assert public.falla('insert into erp.terminations (company_id, employee_id, termination_date, cause) values (gen_random_uuid(), gen_random_uuid(), current_date, ''resignation'')',
    'permission denied'), 'sin escritura directa';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  assert not exists (select 1 from erp.terminations where company_id = e), 'borrado: bajas';
  assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
end $$;

\echo 'FASE 102 OK · Nómina III (finiquito e indemnización)'
