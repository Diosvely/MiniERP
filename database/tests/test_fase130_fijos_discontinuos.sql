-- =====================================================================
-- PRUEBAS FASE 130 · Nómina de hostelería y contrato fijo discontinuo (migración 0146 · v1.10.0)
-- ---------------------------------------------------------------------
--   1. el convenio con su marca: de laboratorio u oficial con su referencia; la copia vuelve a ser de laboratorio;
--   2. el llamamiento por antigüedad: las 4 primeras y, después, la 5.ª y la 6.ª; fuera de orden queda dicho; anular y acabar;
--   3. la nómina: enero 1.691,67; mayo, sin nómina y con aviso; el mes que empieza el 15 de noviembre, en proporción;
--   4. la antigüedad: 4 años y 2 meses, y aparte los días trabajados; la indemnización solo cuenta lo trabajado;
--   5. la manutención en especie: con las casillas de inicio cotiza y no tributa; con valor 0 no cambia nada;
--   6. el hotel, cargado como la web (8 s por llamada): el paso no mueve ningún saldo y Habitaciones cuesta lo mismo que en la v0.93;
--   7. noviembre visto el 15 de octubre: 1.260 / 960 / 300; extras 5.231,16; llamar a dos 4.466,01; mejor, llamar;
--   8. permisos; 9. borrar la empresa.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'hotel@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 9), ('00000000-0000-0000-0000-0000000000b1', 'member', 9)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin execute sql; return false;
exception when others then
  if sqlerrm not like '%' || texto || '%' then raise exception 'Error distinto del esperado (%): %', texto, sqlerrm; end if;
  return true;
end $$;
grant execute on function public.falla(text, text) to authenticated;
-- los nombres de un llamamiento, en orden
create or replace function public.quien(j jsonb) returns text language sql immutable as $$ select string_agg(x->>'name', ',' order by o) from jsonb_array_elements(j->'people') with ordinality z(x, o) $$;
create or replace function public.linea(c jsonb, s text, k text) returns numeric language sql immutable as $$ select (x->>'amount')::numeric from jsonb_array_elements(c->'lines') x where x->>'section' = s and x->>'concept' = k limit 1 $$;
create or replace function public.aviso(c jsonb, k text) returns jsonb language sql immutable as $$ select x from jsonb_array_elements(c->'warnings') x where x->>'code' = k $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. El convenio ----------
insert into erp.companies (name, industry, tax_territory, legal_form, control_mode, created_by) values ('Pensión de prueba, S. L. (ficticia)', 'services', 'canary_islands', 'sl', 'guided', auth.uid());
insert into public.ctx select 'E', id from erp.companies where name like 'Pensión de prueba%';
do $$ declare e uuid := public.e('E'); p jsonb; a erp.labor_agreements; v uuid; i int; begin
  perform erp.create_fiscal_year(e, 2026); perform erp.create_fiscal_year(e, 2027);
  perform erp.create_posting_account(e, '57200001', 'Banco');
  p := jsonb_build_object('company_id', e, 'year', 2026, 'name', 'Hostelería (importes ficticios)', 'seniority_amount', 0, 'seniority_years', 3, 'extra_payments', 2, 'extra_prorated', true, 'overtime_price', 13.21, 'weekly_hours', 40,
    'groups', '[{"code": "PISOS", "name": "Camarera de pisos", "ss_group": 9, "base_salary": 1450, "area": "Pisos y limpieza", "level": "III"}]'::jsonb, 'bonuses', '[]'::jsonb);
  perform erp.save_agreement(p);
  select * into a from erp.labor_agreements where company_id = e;
  assert a.table_kind = 'lab' and a.official_ref is null and a.weekly_hours = 40, 'sin decir nada, es una tabla de laboratorio';
  assert (select (g.area, g.level) = ('Pisos y limpieza', 'III') from erp.agreement_groups g where g.company_id = e), 'el área y el nivel';
  assert public.falla(format('select erp.save_agreement(%L::jsonb)', p || '{"table_kind": "official"}'), 'needs its reference');
  perform erp.save_agreement(p || '{"table_kind": "official", "official_ref": "BOP n.º 0 de prueba", "valid_from": "2026-01-01", "valid_to": "2028-12-31"}');
  assert (select (x.table_kind, x.official_ref) = ('official', 'BOP n.º 0 de prueba') from erp.labor_agreements x where x.company_id = e), 'la oficial lleva su número';
  perform erp.copy_agreement(e, 2026, 2027);
  assert (select x.table_kind = 'lab' and x.official_ref is null and x.weekly_hours = 40 from erp.labor_agreements x where x.company_id = e and x.year = 2027), 'la copia de otro año no se ha leído: de laboratorio';
  perform erp.save_agreement(p);
  -- seis fijas discontinuas y una indefinida
  for i in 1..6 loop
    v := erp.save_employee(jsonb_build_object('company_id', e, 'name', 'Fija ' || i, 'contract_type', 'fixed_discontinuous', 'hire_date', make_date(2022, 11, 0 + i), 'agreement_group', 'PISOS', 'irpf_auto', true));
    insert into public.ctx values ('F' || i, v);
  end loop;
  v := erp.save_employee(jsonb_build_object('company_id', e, 'name', 'Indefinida', 'contract_type', 'indefinite', 'hire_date', '2022-01-01', 'agreement_group', 'PISOS', 'irpf_auto', true));
  insert into public.ctx values ('N', v);
end $$;

-- ---------- 2. El llamamiento ----------
do $$ declare e uuid := public.e('E'); j jsonb; x jsonb; i int; v uuid; begin
  assert (select count(*) from erp.call_up_queue(e, '2026-01-01', '2026-04-30')) = 6, 'las seis, libres';
  j := erp.call_up(e, null, '2026-01-01', 4, '2026-04-30', '2025-12-15');
  assert public.quien(j) = 'Fija 1,Fija 2,Fija 3,Fija 4' and j->>'notice' = '2025-12-15', 'las cuatro de más antigüedad: ' || public.quien(j);
  assert public.falla(format('select erp.call_up(%L, null, %L, 3, %L, %L)', e, '2026-01-01', '2026-04-30', '2025-12-20'), 'Only 2 people are free');
  assert public.falla(format('select erp.call_up(%L, %L, %L)', e, public.e('F1'), '2026-04-30'), 'already active');
  assert public.falla(format('select erp.call_up(%L, %L, %L)', e, public.e('N'), '2026-05-01'), 'not a fixed discontinuous');
  assert public.falla(format('select erp.call_up(%L, null, %L, 1, null, %L)', e, '2026-05-01', '2026-05-02'), 'goes before the start');
  -- dos más: la quinta y la sexta
  assert public.quien(erp.call_up(e, null, '2026-01-01', 2, '2026-04-30', '2025-12-20')) = 'Fija 5,Fija 6', 'después, la 5.ª y la 6.ª';
  for i in 5..6 loop perform erp.cancel_call_up((select a.id from erp.activity_periods a where a.employee_id = public.e('F' || i) and a.status = 'called')); end loop;
  assert (select count(*) from erp.activity_periods a where a.company_id = e and a.status = 'cancelled') = 2 and erp.activity_days(public.e('F5'), '2026-01-01', '2026-12-31') = 0, 'anulados, pero ahí siguen';
  for i in 1..4 loop perform erp.end_activity(public.e('F' || i), '2026-04-30'); end loop;
  assert public.falla(format('select erp.end_activity(%L, %L)', public.e('F1'), '2026-04-30'), 'no activity to end');
  -- a la segunda antes que a la primera: se puede, y queda dicho
  j := erp.call_up(e, public.e('F2'), '2026-11-01', 1, '2026-12-31', '2026-10-15');
  assert (j#>>'{people,0,out_of_order}')::boolean and not exists (select 1 from erp.activity_periods a where a.employee_id = public.e('F1') and a.out_of_order), 'fuera de orden';
  assert public.falla(format('select erp.end_activity(%L, %L)', public.e('F1'), '2026-11-10'), 'no activity to end');
  perform erp.cancel_call_up((j#>>'{people,0,id}')::uuid);
  assert public.quien(erp.call_up(e, null, '2026-11-01', 3, '2026-12-31', '2026-10-15')) = 'Fija 1,Fija 2,Fija 3', 'en noviembre, otra vez por antigüedad';
  perform erp.call_up(e, public.e('F4'), '2026-11-15', 1, '2026-12-31', '2026-10-30');
  x := erp.seasonal_screen(e, '2026-07-01');
  assert jsonb_array_length(x->'people') = 7 and (x#>>'{people,0,name}') = 'Indefinida' and (x#>>'{people,0,active}')::boolean and not (x#>>'{people,1,active}')::boolean and x#>>'{people,1,next,start_date}' = '2026-11-01'
     and x#>'{people,1,current}' = 'null'::jsonb and (x#>>'{people,1,month_pay}')::numeric = 1691.67, 'la pantalla en julio: ' || (x#>'{people,1}')::text;
end $$;

-- ---------- 3. La nómina ----------
do $$ declare e uuid := public.e('E'); f1 uuid := public.e('F1'); c jsonb; n jsonb; r record; m date; p jsonb; begin
  c := erp.payslip_calc(f1, '2026-01-31'); n := erp.payslip_calc(public.e('N'), '2026-01-31');
  assert (c->>'gross')::numeric = 1691.67 and public.linea(c, 'earning', 'base_salary') = 1450 and public.linea(c, 'earning', 'extra_prorata') = 241.67, 'enero: ' || (c->>'gross');
  assert (c->>'ss_employee')::numeric = 109.96 and (c->>'ss_employer')::numeric = 543.87 and c->'ss_detail' = n->'ss_detail', 'cotiza por desempleo como una indefinida (7,05 %)';
  assert (c->>'irpf_pct')::numeric = 0 and (n->>'irpf_pct')::numeric = 9.37, 'el IRPF mira lo que cobrará en el año: seis meses frente a doce. ' || (c->>'irpf_pct') || ' / ' || (n->>'irpf_pct');
  assert not c ? 'in_kind' and public.linea(c, 'in_kind', 'meals') is null, 'sin ajustes de manutención, el recibo es el de siempre';
  assert (erp.payslip_calc(public.e('F6'), '2026-01-31')->>'inactive')::boolean, 'a la sexta no se la llamó';
  -- enero: cuatro fijas y la indefinida
  select * into r from erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-01-31'));
  assert r.employees = 5 and r.gross = 5 * 1691.67, 'enero, cinco personas';
  assert public.falla(format('select erp.cancel_call_up(%L)', (select a.id from erp.activity_periods a where a.employee_id = f1 and a.start_date = '2026-01-01')), 'already posted');
  assert public.falla(format('select erp.call_up(%L, null, %L)', e, '2026-01-15'), 'already posted');
  -- mayo: inactividad
  c := erp.payslip_calc(f1, '2026-05-31'); p := erp.payroll_preview(e, '2026-05-31');
  assert (c->>'gross')::numeric = 0 and (c->>'net')::numeric = 0 and (c->>'ss_employer')::numeric = 0 and public.aviso(c, 'inactive') is not null and public.aviso(c, 'raised_to_min_base') is null, 'mayo, sin nada: ' || (c->'warnings')::text;
  assert jsonb_array_length(p->'employees') = 1 and jsonb_array_length(p->'inactive') = 6 and p#>>'{inactive,0,since}' = '2026-05-01' and p#>>'{inactive,0,next}' = '2026-11-01', 'la vista previa dice quién está en inactividad: ' || (p->'inactive')::text;
  foreach m in array array['2026-02-28', '2026-03-31', '2026-04-30', '2026-05-31']::date[] loop select * into r from erp.run_payroll(jsonb_build_object('company_id', e, 'period', m)); end loop;
  assert r.employees = 1, 'mayo, una nómina';
  -- noviembre empezando el 15: 16 días de 30
  c := erp.payslip_calc(public.e('F4'), '2026-11-30');
  assert (c->>'activity_days')::int = 16 and public.linea(c, 'earning', 'base_salary') = 773.33 and public.linea(c, 'earning', 'extra_prorata') = 128.89 and (c->>'gross')::numeric = 902.22, 'medio noviembre: ' || (c->>'gross');
  assert (c->>'cc_base')::numeric = 902.22 and (c->>'min_base')::numeric = round(1424.40 * 16 / 30, 2) and public.aviso(c, 'partial_activity')->>'days' = '16' and public.aviso(c, 'raised_to_min_base') is null, 'la base mínima, también en proporción: ' || (c->>'min_base');
  assert (erp.payslip_calc(f1, '2026-11-30')->>'gross')::numeric = 1691.67, 'nuevo llamamiento, nómina entera';
  assert erp.month_share(1450, 30, 30) = 1450 and erp.month_share(1450, 16, 30) = 773.33 and erp.month_share(1450, 0, 31) = 0, 'la prorrata';
end $$;

-- ---------- 4. La antigüedad ----------
do $$ declare s jsonb; f1 uuid := public.e('F1'); t jsonb; begin
  s := erp.seniority(f1, '2026-12-31');
  assert (s->>'years', s->>'months', s->>'days') = ('4', '2', '0') and (s->>'worked_days')::int = 120 + 61 and (s->>'worked_months')::int = 6 and (s->>'total_days')::int = 1522, 'toda la relación y, aparte, lo trabajado: ' || s::text;
  assert (s->>'year_days')::int = 181 and (s->>'holidays')::numeric = 14.88, 'las vacaciones, de lo trabajado en el año';
  s := erp.seniority(public.e('N'), '2026-12-31');
  assert (s->>'years', s->>'months') = ('5', '0') and s->'worked_days' = s->'total_days', 'la indefinida, todo';
  -- la indemnización: 20 días por año de seis meses trabajados, no de cincuenta
  t := erp.termination_compute((select x from erp.employees x where x.id = f1), '2026-12-31', 'objective', 0);
  assert (t#>>'{service,months}')::int = 6 and (t#>>'{regulator,annual}')::numeric = 20300 and (t#>>'{indemnity,legal}')::numeric = 556.16 and (t#>>'{holidays,days}')::numeric = 14.88 and (t#>>'{month,salary}')::numeric = 1691.67, '20.300 / 365 × 20 × 6 / 12: ' || (t->'indemnity')::text;
end $$;

-- ---------- 5. La manutención en especie ----------
begin;
do $$ declare e uuid := public.e('E'); f1 uuid := public.e('F1'); a jsonb := erp.payslip_calc(public.e('F1'), '2026-11-30'); c jsonb; begin
  perform erp.save_in_kind_meals(jsonb_build_object('company_id', e, 'meals_month', 0));
  c := erp.payslip_calc(f1, '2026-11-30');
  assert public.linea(c, 'in_kind', 'meals') = 0 and (c - 'lines' - 'in_kind') = (a - 'lines'), 'con 0, sale la línea y no cambia nada más';
  perform erp.save_in_kind_meals(jsonb_build_object('company_id', e, 'meals_month', 60));
  c := erp.payslip_calc(f1, '2026-11-30');
  assert (c->>'cc_base')::numeric = 1751.67 and (c->>'irpf_base')::numeric = 1691.67 and (c->>'gross')::numeric = 1691.67, 'cotiza y no tributa: ' || (c->>'cc_base') || ' / ' || (c->>'irpf_base');
  assert (c->>'net')::numeric = 1691.67 - (c->>'ss_employee')::numeric and (c->>'ss_employee')::numeric > 109.96, 'no se paga en dinero: solo sube la cotización';
  perform erp.save_in_kind_meals(jsonb_build_object('company_id', e, 'meals_month', 60, 'meals_taxable', true, 'meals_contributes', false));
  c := erp.payslip_calc(f1, '2026-11-30');
  assert (c->>'cc_base')::numeric = 1691.67 and (c->>'irpf_base')::numeric = 1751.67, 'al revés';
  assert (erp.payslip_calc(public.e('F4'), '2026-11-30')->>'in_kind')::numeric = 32, 'medio mes, su parte';
  assert public.falla(format('select erp.save_in_kind_meals(%L::jsonb)', jsonb_build_object('company_id', e, 'meals_month', -1)), 'cannot be negative');
end $$;
rollback;

-- ---------- 6. El hotel, cargado como la web ----------
set statement_timeout = '8s';
insert into public.ctx select 'H', (erp.create_case_company('cardon_azul', 'full')->>'company_id')::uuid;
do $$ begin assert erp.hotel_payroll_state(public.e('H')) is null and erp.hotel_payroll_state(public.e('E')) is null, 'a medio cargar, o en otra empresa, no se ofrece'; end $$;
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.case_continue(public.e('H'), 3) \g /dev/null
select erp.flash_case_setup(public.e('H')) \g /dev/null
select erp.flash_case_setup(public.e('H')) \g /dev/null
-- el saldo de cada cuenta, cada día
create temp view saldos as select g.account_no, j.posting_date, sum(l.debit - l.credit) as s from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = public.e('H') and j.status = 'posted' group by 1, 2 having sum(l.debit - l.credit) <> 0;
create temp table antes as select * from saldos;
create temp table checks_antes as select c.code, c.actual from erp.integrity_checks(public.e('H'), 2026) c where c.status not in ('ok', 'n/a');
create temp table kpi_antes as select erp.hotel_kpis(public.e('H'), 2026, 12) as k;
do $$ begin assert erp.hotel_payroll_state(public.e('H')) = 'pending' and erp.capacity_balance(public.e('H'), '2026-11-01')->>'missing' = 'people', 'antes del paso, sin personas'; end $$;
select erp.hotel_payroll_case(public.e('H'), 3) \g /dev/null
do $$ begin assert erp.hotel_payroll_state(public.e('H')) = 'running'; end $$;
select erp.hotel_payroll_case(public.e('H'), 3) \g /dev/null
select erp.hotel_payroll_case(public.e('H'), 3) \g /dev/null
select erp.hotel_payroll_case(public.e('H'), 3)->>'left' as queda \gset
set statement_timeout = 0;
do $$ declare h uuid := public.e('H'); y uuid; s jsonb; r record; begin
  assert erp.hotel_payroll_state(h) = 'done' and public.falla(format('select erp.hotel_payroll_case(%L)', h), 'already in this company');
  assert not exists (table antes except table saldos) and not exists (table saldos except table antes), 'ninguna cuenta cambia de saldo, ningún día';
  assert erp.hotel_kpis(h, 2026, 12) = (select k from kpi_antes), 'la ficha del hotel, igual';
  assert not exists (select 1 from erp.integrity_checks(h, 2026) c where c.status not in ('ok', 'n/a') and not exists (select 1 from checks_antes a where a.code = c.code and a.actual = c.actual)), 'ningún invariante nuevo';
  -- el personal de Habitaciones de la v0.93: 55.000 al mes (41.800 de sueldos y 13.200 de Seguridad Social)
  assert (select bool_and(q.t = 55000) and count(*) = 12 from (select date_trunc('month', posting_date), sum(x.s) as t from saldos x where account_no in ('64000001', '64200001') group by 1) q), 'Habitaciones, 55.000 al mes';
  -- de ese total, las nóminas con nombre: seis personas de noviembre a abril y dos de mayo a octubre
  for r in select x.period, count(*) as n, sum(p.salary) as g, sum(p.ss_employer) as e from erp.payslips p join erp.payroll_runs x on x.id = p.run_id where p.company_id = h group by 1 loop
    assert r.n = case when extract(month from r.period) between 5 and 10 then 2 else 6 end and r.g = r.n * 1691.67 and r.e = r.n * 543.87, r.period::text;
  end loop;
  assert (select count(*) from erp.payroll_runs x where x.company_id = h and x.net_payment_entry_id is not null) = 12 and (select count(*) from erp.payroll_runs x where x.company_id = h and x.ss_payment_entry_id is not null) = 11, 'todo pagado; la Seguridad Social de diciembre, en enero';
  select x.id into y from erp.employees x where x.company_id = h and x.code = 'PIS-03';
  s := erp.seniority(y, '2026-12-31');
  assert (s->>'years', s->>'months', s->>'worked_days', s->>'worked_months') = ('4', '2', '786', '26'), 'la primera de la bolsa: ' || s::text;
  assert (select string_agg(x.code, ',' order by x.code) from erp.employees x where x.company_id = h and erp.activity_days(x.id, '2026-01-01', '2026-12-31') = 181) = 'PIS-03,PIS-04,PIS-05,PIS-06', 'en 2026 se llama a las cuatro primeras';
  assert (select l.amount = 0 from erp.payslip_lines l join erp.payroll_runs x on x.id = l.run_id where l.employee_id = y and x.period = '2026-01-31' and l.section = 'in_kind'), 'la manutención, a 0, sale en el recibo';
  assert not exists (select 1 from erp.employees x where x.company_id = h and x.name not like '%(ficticia)'), 'todas ficticias';
  assert (select bool_and(a.start_date - a.notice_date between 0 and 60) and count(*) = 50 from erp.activity_periods a where a.company_id = h), 'cada aviso, poco antes de empezar';
  assert (select a.table_kind from erp.labor_agreements a where a.company_id = h) = 'lab', 'la tabla, de laboratorio';
end $$;

-- ---------- 7. Noviembre, visto el 15 de octubre ----------
do $$ declare h uuid := public.e('H'); b jsonb; o jsonb; begin
  assert (select (f.cut_date, f.nights) = ('2026-10-15'::date, 2520) from erp.operation_forecasts f where f.company_id = h and f.month = '2026-11-01'), 'la previsión: 2.520 habitaciones, el 84 %';
  b := erp.capacity_balance(h, '2026-11-01');
  assert (b#>>'{total,norm,hours}')::numeric = 1260 and (b#>>'{total,capacity}')::numeric = 960 and (b#>>'{total,norm,missing}')::numeric = 300 and (b->>'pool')::int = 2, 'el balance: ' || (b->'total')::text;
  o := erp.capacity_options(h, '2026-11-01')#>'{readings,norm}';
  assert (o#>>'{options,A,cost}')::numeric = 5231.16 and (o#>>'{options,A,hours}')::numeric = 300 and (o#>>'{options,A,fits}')::boolean, 'A · horas extra: ' || (o#>>'{options,A,cost}');
  assert (select bool_and((x->>'hours')::numeric = 50 and (x->>'room')::numeric = 80) and count(*) = 6 from jsonb_array_elements(o#>'{options,A,people}') x), 'cincuenta horas cada una, con un límite de ochenta';
  assert (o#>>'{options,B,cost}')::numeric = 4466.01 and o#>>'{options,B,kind}' = 'call_up' and (o#>>'{options,B,number}')::int = 2 and (o#>>'{options,B,less_than_overtime}')::numeric = 765.15, 'B · llamar a dos: ' || (o#>>'{options,B,cost}');
  assert o#>>'{options,B,people,0,name}' like 'Gara%' and o#>>'{options,B,people,1,name}' like 'Acerina%', 'la quinta y la sexta';
  assert o->>'best' = 'B', 'la que más deja';
  -- quien no está llamada no cuenta: el 1 de octubre nadie de la bolsa. Y en julio la ficha sigue como estaba
  assert erp.capacity_balance(h, '2026-07-01')->>'missing' = 'people', 'la plantilla empieza en noviembre';
end $$;
-- sin nadie en la bolsa, solo quedan las extras (se prueba con las dos últimas de baja)
begin;
do $$ declare h uuid := public.e('H'); o jsonb; x record; begin
  for x in select * from erp.employees z where z.company_id = h and z.code in ('PIS-07', 'PIS-08') loop
    perform erp.save_employee(jsonb_build_object('company_id', h, 'id', x.id, 'name', x.name, 'agreement_group', 'PISOS', 'end_date', '2026-10-31'));
  end loop;
  o := erp.capacity_options(h, '2026-11-01')#>'{readings,norm}';
  assert o#>>'{options,B,why}' = 'empty_pool' and o->>'best' = 'A', 'bolsa vacía: ' || (o#>'{options,B}')::text;
end $$;
rollback;

-- ---------- 8. Permisos ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false) \gset
do $$ declare e uuid := public.e('E'); f uuid := public.e('F1'); q text; begin
  assert (select count(*) from erp.activity_periods) = 0 and (select count(*) from erp.in_kind_settings) = 0, 'otra persona no ve nada';
  foreach q in array array[format('select erp.call_up(%L, null, %L)', e, '2027-01-01'), format('select erp.end_activity(%L, %L)', f, '2026-12-01'), format('select erp.save_in_kind_meals(%L::jsonb)', jsonb_build_object('company_id', e)),
    format('select erp.hotel_payroll_case(%L)', public.e('H'))] loop assert public.falla(q, 'No permission'), q; end loop;
  foreach q in array array[format('select erp.seasonal_screen(%L, %L)', e, '2026-07-01'), format('select erp.call_up_queue(%L, %L)', e, '2026-07-01'), format('select erp.seniority(%L, %L)', f, '2026-07-01'),
    format('select erp.cancel_call_up(%L)', gen_random_uuid())] loop assert public.falla(q, 'not found'), q; end loop;
  assert erp.hotel_payroll_state(public.e('H')) is null and erp.activity_days(f, '2026-01-01', '2026-12-31') is null;
  assert public.falla('insert into erp.activity_periods (company_id, employee_id, notice_date, start_date) values (gen_random_uuid(), gen_random_uuid(), now(), now())', 'permission denied') and public.falla('update erp.in_kind_settings set meals_month = 1 where true', 'permission denied')
     and public.falla('select erp.hotel_payroll_people(null)', 'permission denied');
end $$;
reset role;
do $$ declare v text[] := array['activity_days', 'irpf_months', 'month_share', 'call_up_queue', 'call_up', 'end_activity', 'cancel_call_up', 'seniority', 'save_in_kind_meals', 'seasonal_screen', 'hotel_payroll_state', 'hotel_payroll_case', 'hotel_payroll_people', 'agreement_month_pay', 'capacity_people']; begin
  assert (select count(*) from pg_proc p where p.pronamespace = 'erp'::regnamespace and p.proname = any (v)) = cardinality(v);
  assert not exists (select 1 from pg_proc p where p.pronamespace = 'erp'::regnamespace and p.proname = any (v) and has_function_privilege('anon', p.oid, 'execute')), 'anon no ejecuta nada';
  assert not exists (select 1 from pg_proc p where p.pronamespace = 'erp'::regnamespace and p.proname = any (v) and coalesce(array_to_string(p.proconfig, ','), '') not like '%search_path%'), 'search_path fijo en todas';
  assert (select count(*) from pg_class c where c.relnamespace = 'erp'::regnamespace and c.relname in ('activity_periods', 'in_kind_settings') and c.relrowsecurity) = 2, 'RLS';
end $$;

-- ---------- 9. Borrar las empresas ----------
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ declare c uuid; n int; begin
  foreach c in array array[public.e('E'), public.e('H')] loop
    loop n := erp.delete_company_step(c, 5000); exit when n = 0; end loop;
    assert not exists (select 1 from erp.companies where id = c), 'la empresa se borra';
  end loop;
end $$;
\echo 'FASE 130: OK'
