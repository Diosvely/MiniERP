-- =====================================================================
-- PRUEBAS FASE 101 · Nómina II: IRPF con el procedimiento oficial y el recibo explicado (migración 0117 · v0.78.0 · ADR 0089)
-- ---------------------------------------------------------------------
-- Diseño v0.78.0 (13-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo» (abril de 2026):
--   1. los seis cálculos del §4.2, paso a paso (retribuciones, SS, rendimiento neto, reducción, base, mínimo, cuota, tipo);
--   2. límite del 43 %: Luis y Sara 1.308,94 en lugar de 1.525,75; truncado: Pedro 8,17, Jorge 9,11, Luis y Sara 6,91;
--   3. regularización de Marta: 20.409,96 / 1.949,60 / 477,51 → 9,60 %; los demás mantienen el tipo;
--   4. abril: IRPF 855,18, neto 9.022,43, SS de la empresa 3.454,41 (AT/EP 197,98), coste 14.019,41, el asiento, el
--      modelo 111 del 2T y los centros del §4.5; el salario por días de los peones (30 × 43,333);
--   5. sin parámetros de 2027 no calcula (AF-87);
--   6. casos: por debajo del límite excluyente 0 %; temporal con un tipo menor del 2 % → 2 %; un concepto que cotiza y
--      no tributa (entra en la base de SS y no en la de IRPF); acumulados de partida;
--   7. RLS: otra empresa no ve el modelo 145, los acumulados ni el cálculo;
--   8. v0.79.0 (Control): AF-89, tipo mínimo también al regularizar; AF-90, −600 € con más de dos descendientes.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'irpf@test.local'),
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
create or replace function public.slip(e uuid, n text) returns erp.payslips language sql as $$
  select s.* from erp.payslips s join erp.employees em on em.id = s.employee_id
  join erp.payroll_runs r on r.id = s.run_id and r.status = 'posted' and r.period = '2026-04-30' and r.kind = 'monthly'   -- v0.87.0: la de abril
  where em.company_id = e and em.name = n;
$$;
-- La previsión del año SIN horas extra (12 meses del «mes normal») y su cuota, paso a paso (§4.2)
create or replace function public.plan(e uuid, n text) returns jsonb language sql as $$
  select erp.irpf_quota(p, em, 12 * (f->>'taxable')::numeric, 12 * (f->>'ss_employee')::numeric)
         || jsonb_build_object('pct', erp.irpf_general_pct(p, em, erp.irpf_quota(p, em, 12 * (f->>'taxable')::numeric, 12 * (f->>'ss_employee')::numeric)))
  from erp.employees em, erp.irpf_params p, erp.payslip_core(em.id, '2026-04-30', true) f
  where em.company_id = e and em.name = n and p.year = 2026;
$$;
grant execute on function public.emp(uuid, text), public.slip(uuid, text), public.plan(uuid, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e), ('M', (select id from erp.employees where company_id = e and name = 'Marta')), ('R', (select id from erp.payroll_runs where company_id = e and period = '2026-04-30' and status = 'posted'));
  assert (select count(*) from erp.employees where company_id = e and irpf_auto) = 6, 'los seis, con el IRPF calculado';
  assert (select count(*) from erp.irpf_openings where company_id = e and year = 2026 and months = 3) = 6, 'acumulados de enero a marzo';
  assert (select string_agg(name || ' ' || at_ep_pct, ', ' order by code) from erp.employees where company_id = e)
       = 'Pedro 1.95, Lucía 1.50, Marta 1.95, Jorge 1.95, Luis 1.95, Sara 1.95', 'AT/EP 2026 (AF-84)';
end $$;

-- ---------- 1 y 2. Los seis cálculos del §4.2 ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); q jsonb; x record; begin
  for x in select * from (values
      ('Pedro', 25359.96, 1648.44, 23711.52, 0.00,    21711.52, 13450, 2073.46, 8.17),
      ('Lucía', 21440.04, 1393.56, 20046.48, 0.00,    18046.48, 7950,  1632.30, 7.61),
      ('Marta', 20319.96, 1320.84, 18999.12, 853.16,  16145.96, 5550,  1910.90, 9.40),
      ('Jorge', 20739.96, 1348.08, 19391.88, 405.41,  16986.47, 6750,  1891.12, 9.11),
      ('Luis',  18920.04, 1229.88, 17690.16, 2345.37, 13344.79, 5550,  1308.94, 6.91),
      ('Sara',  18920.04, 1239.36, 17680.68, 2356.18, 13324.50, 5550,  1308.94, 6.91))
      v(n, retrib, ss, net, red, base, mn, quota, pct) loop
    q := public.plan(e, x.n);
    assert (q->>'retrib')::numeric = x.retrib, x.n || ': retribuciones ' || (q->>'retrib');
    assert (q->>'ss')::numeric = x.ss, x.n || ': Seguridad Social ' || (q->>'ss');
    assert (q->>'net_income')::numeric = x.net, x.n || ': rendimiento neto ' || (q->>'net_income');
    assert (q->>'reduction')::numeric = x.red, x.n || ': reducción ' || (q->>'reduction');
    assert (q->>'base')::numeric = x.base, x.n || ': base ' || (q->>'base');
    assert (q->'min'->>'total')::numeric = x.mn, x.n || ': mínimo ' || (q->'min'->>'total');
    assert (q->>'quota')::numeric = x.quota, x.n || ': cuota ' || (q->>'quota');
    assert (q->>'pct')::numeric = x.pct, x.n || ': tipo ' || (q->>'pct');
  end loop;
  -- límite del 43 %: Luis y Sara (por la escala serían 1.525,75)
  q := public.plan(e, 'Luis');
  assert (q->>'quota_scale')::numeric = 1525.75 and (q->>'limit43')::numeric = 1308.94 and (q->>'limit43_applies')::boolean, 'Luis: manda el 43 %';
  assert (q->>'exclusion_limit')::numeric = 15876, 'límite excluyente de la situación 3 sin hijos';
  q := public.plan(e, 'Sara');
  assert (q->>'limit43')::numeric = 1308.94 and (q->>'limit43_applies')::boolean, 'Sara: el mismo límite, aunque pague más SS';
  -- Pedro: la escala, por debajo del límite (situación 2, 2 hijos: 19.262)
  q := public.plan(e, 'Pedro');
  assert (q->>'scale_base')::numeric = 4678.96 and (q->>'scale_min')::numeric = 2605.50 and not (q->>'limit43_applies')::boolean, 'Pedro: escala';
  -- truncado (no redondeo): 8,1761 → 8,17
  assert trunc(2073.46 / 25359.96 * 100, 4) = 8.1761 and (public.plan(e, 'Pedro')->>'pct')::numeric = 8.17, 'Pedro 8,17 (no 8,18)';
  -- Sara: 6,91 ya supera el 2 % de los contratos de menos de un año
  assert (select short_contract from erp.employees where id = public.emp(e, 'Sara')), 'Sara: contrato de menos de un año';
end $$;

-- ---------- 3. Regularización de Marta en abril ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); c jsonb; n text; begin
  c := erp.irpf_calc(public.emp(e, 'Marta'), '2026-04-30');
  assert (c->>'retrib')::numeric = 20409.96, 'nueva previsión 20.409,96: ' || (c->>'retrib');
  assert (c->>'ss')::numeric = 1326.55, 'SS del año 1.326,55: ' || (c->>'ss');
  assert (c->>'quota')::numeric = 1949.60, 'cuota del año 1.949,60: ' || (c->>'quota');
  assert (c->'accumulated'->>'irpf')::numeric = 477.51, 'retenido de enero a marzo 477,51';
  assert (c->>'left')::numeric = 15329.97, 'lo que falta: 1.783,33 + 8 × 1.693,33';
  assert (c->>'reg_raw_pct')::numeric = 9.6027 and (c->>'pct')::numeric = 9.60 and c->>'mode' = 'regularized', 'del 9,40 % al 9,60 %';
  assert (c->'previous'->>'pct')::numeric = 9.40 and (c->'previous'->>'quota')::numeric = 1910.90, 'venía del 9,40 % (cuota 1.910,90)';
  foreach n in array array['Pedro', 'Lucía', 'Jorge', 'Luis', 'Sara'] loop
    c := erp.irpf_calc(public.emp(e, n), '2026-04-30');
    assert c->>'mode' = 'kept' and (c->>'pct')::numeric = (c->'previous'->>'pct')::numeric, n || ': la cuota no cambia, mantiene el tipo';
  end loop;
  -- Jorge: con la fórmula de regularización saldría 9,12; como su cuota no cambia, se queda en 9,11
  assert trunc((1891.12 - 472.35) / (9 * 1728.33) * 100, 2) = 9.12 and (public.slip(e, 'Jorge')).irpf_pct = 9.11, 'Jorge se queda en 9,11';
  -- la nómina guarda la cuota del año y los pasos
  assert (public.slip(e, 'Marta')).irpf_quota = 1949.60 and (public.slip(e, 'Marta')).irpf_detail->>'mode' = 'regularized', 'guardado en la nómina';
end $$;

-- ---------- 4. Abril ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); r uuid := (select v from public.ctx where k = 'R'); x record; j uuid; begin
  for x in select * from (values
      ('Pedro', 2113.33, 137.37, 8.17, 172.66, 1803.30, 688.95, 2802.28),
      ('Lucía', 1786.67, 116.13, 7.61, 135.97, 1534.57, 574.41, 2361.08),
      ('Marta', 1783.33, 115.78, 9.60, 171.20, 1496.35, 580.69, 2364.02),
      ('Jorge', 1728.33, 112.34, 9.11, 157.45, 1458.54, 563.44, 2291.77),
      ('Luis',  1576.67, 102.49, 6.91, 108.95, 1365.23, 514.00, 2090.67),
      ('Sara',  1576.67, 103.28, 6.91, 108.95, 1364.44, 532.92, 2109.59))
      v(n, gross, ee, pct, irpf, net, er, cost) loop
    assert (public.slip(e, x.n)).salary + (public.slip(e, x.n)).extra_accrual = x.gross, x.n || ': bruto';
    assert (public.slip(e, x.n)).ss_employee = x.ee, x.n || ': SS trabajador';
    assert (public.slip(e, x.n)).irpf_pct = x.pct, x.n || ': tipo ' || (public.slip(e, x.n)).irpf_pct;
    assert (public.slip(e, x.n)).irpf = x.irpf, x.n || ': IRPF ' || (public.slip(e, x.n)).irpf;
    assert (public.slip(e, x.n)).net = x.net, x.n || ': neto ' || (public.slip(e, x.n)).net;
    assert (public.slip(e, x.n)).ss_employer = x.er, x.n || ': SS empresa ' || (public.slip(e, x.n)).ss_employer;
    assert (public.slip(e, x.n)).employer_cost = x.cost, x.n || ': coste ' || (public.slip(e, x.n)).employer_cost;
    assert (public.slip(e, x.n)).irpf_base = x.gross, x.n || ': base del IRPF = bruto (todo tributa)';
  end loop;
  assert (select sum(irpf) from erp.payslips where run_id = r) = 855.18, 'IRPF 855,18';
  assert (select sum(net) from erp.payslips where run_id = r) = 9022.43, 'neto 9.022,43';
  assert (select sum(ss_employer) from erp.payslips where run_id = r) = 3454.41, 'SS empresa 3.454,41';
  assert (select sum((d->>'employer')::numeric) from erp.payslips s, jsonb_array_elements(s.ss_detail) d where s.run_id = r and d->>'concept' = 'at_ep') = 197.98, 'AT/EP 197,98';
  assert (select sum(employer_cost) from erp.payslips where run_id = r) = 14019.41, 'coste 14.019,41';
  j := (select entry_id from erp.payroll_runs where id = r);
  for x in select * from (values ('640', 10565.00, 0), ('642', 3454.41, 0), ('476', 0, 4141.80), ('4751', 0, 855.18), ('465', 0, 9022.43)) v(acc, d, h) loop
    assert (select sum(l.debit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = j and g.account_no like x.acc || '%') = x.d
       and (select sum(l.credit) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = j and g.account_no like x.acc || '%') = x.h,
      'asiento: ' || x.acc;
  end loop;
  assert (select sum(debit) from erp.journal_lines where entry_id = j) = 14019.41 and (select sum(credit) from erp.journal_lines where entry_id = j) = 14019.41, 'cuadra: 14.019,41';
  -- el modelo 111 del 2T: las seis nóminas de abril
  -- 0164: abril y mayo están sin pagar, así que aún no se declaran (RIRPF, art. 78.1)
  assert not exists (select 1 from erp.withholding_summary(e, 2026, 2) where withholding_code = 'payroll'), 'sin pagar, fuera del 111';
  assert (select sum(amount) from erp.withholding_waiting(e, '2026-06-30') where source = 'payroll') = 855.18 + 750.15, 'retenido y sin pagar: abril 855,18 + mayo 750,15 (v0.87.0: mayo contabilizada)';
  -- v0.79.0: el 2T incluye también la liquidación de Luis de mayo (base 2.114,44, retención 0; fase 102)
  assert (select sum(base) from erp.withholding_waiting(e, '2026-06-30') where source = 'payroll') = 10565.00 + 2114.44 + 8988.33, 'percepciones 10.565,00 de abril (+ el finiquito y, desde la v0.87.0, mayo 8.988,33)';
  -- los centros del §4.5
  for x in select * from (values ('01', 3145.47), ('02', 3418.81), ('03', 1718.83), ('04', 572.94), ('05', 2802.28), ('90', 2361.08)) v(c, amt) loop
    assert (select sum(amount) from erp.payroll_center_split(r) where center_code = x.c) = x.amt, 'centro ' || x.c;
  end loop;
  assert (select amount from erp.payroll_center_split(r) sp where sp.employee_id = public.emp(e, 'Sara') and sp.center_code = '01') = 1054.80
     and (select amount from erp.payroll_center_split(r) sp where sp.employee_id = public.emp(e, 'Sara') and sp.center_code = '02') = 1054.79, 'Sara 1.054,80 + 1.054,79';
  -- salario por días: «30 × 43,333»; el importe del mes es el mismo
  assert (select qty = 30 and price = 43.333 and amount = 1300 and unit = 'day' from erp.payslip_lines
          where run_id = r and employee_id = public.emp(e, 'Luis') and concept = 'base_salary'), 'Luis: 30 × 43,333 = 1.300';
  assert (select unit = 'month' and qty is null from erp.payslip_lines where run_id = r and employee_id = public.emp(e, 'Pedro') and concept = 'base_salary'), 'Pedro: por mes';
  -- cada línea lleva sus atributos
  assert (select salary_kind = 'salary' and contributes and tax = 'taxable' and variable from erp.payslip_lines
          where run_id = r and employee_id = public.emp(e, 'Marta') and section = 'earning' and concept = 'overtime'), 'horas extra: salarial, cotiza, tributa, variable';
  assert (select not variable from erp.payslip_lines where run_id = r and employee_id = public.emp(e, 'Marta') and concept = 'TRANSP'), 'plus de transporte: fijo';
  -- con la nómina contabilizada, los acumulados del año no se cambian
  assert public.falla(format('select erp.save_irpf_opening(%L::jsonb)', jsonb_build_object('employee_id', public.emp(e, 'Marta'), 'year', 2026, 'months', 2)),
    'undo them'), 'acumulados bloqueados';
  -- la sugerencia «como nóminas normales» = lo cargado en el caso
  assert erp.irpf_opening_suggest(public.emp(e, 'Marta'), 2026, 3) = '{"months": 3, "gross": 5079.99, "ss": 330.21, "irpf": 477.51, "irpf_pct": 9.40}'::jsonb,
    erp.irpf_opening_suggest(public.emp(e, 'Marta'), 2026, 3)::text;
end $$;

-- ---------- 5 y 6. Casos de prueba y años sin parámetros ----------
do $$ declare o uuid; baja uuid; temp uuid; cot uuid; man uuid; c jsonb; q jsonb; begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Taller del IRPF (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into o;
  insert into public.ctx values ('O', o);
  perform erp.create_fiscal_year(o, 2026);
  perform erp.save_agreement(jsonb_build_object('company_id', o, 'year', 2026, 'seniority_amount', 0, 'extra_payments', 2, 'extra_prorated', true,
    'groups', '[{"code": "APR", "name": "Aprendiz", "ss_group": 10, "base_salary": 900},
                {"code": "MED", "name": "Ayudante", "ss_group": 8, "base_salary": 1180},
                {"code": "OF", "name": "Oficial", "ss_group": 8, "base_salary": 1500}]'::jsonb,
    'bonuses', '[{"code": "SEGURO", "name": "Prima de seguro de accidentes (convenio)", "amount": 20, "contributes": true,
                  "salary_kind": "non_salary", "tax": "exempt", "unit": "month"}]'::jsonb));
  baja := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Prueba baja', 'hire_date', '2026-01-01', 'agreement_group', 'APR', 'irpf_auto', true));
  temp := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Prueba temporal', 'hire_date', '2026-01-01', 'agreement_group', 'MED',
    'contract_type', 'temporary', 'irpf_auto', true, 'short_contract', true));
  cot := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Prueba cotiza', 'hire_date', '2026-01-01', 'agreement_group', 'OF', 'irpf_auto', true));
  man := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Prueba a mano', 'hire_date', '2026-01-01', 'agreement_group', 'OF', 'irpf_pct', 12));
  assert (select at_ep_pct from erp.employees where id = baja) = 1.50, 'AT/EP por defecto 1,50 % (AF-84)';
  -- por debajo del límite excluyente: 12 × 1.050 = 12.600 ≤ 15.876 → 0 %
  c := erp.irpf_calc(baja, '2026-01-31');
  assert (c->>'retrib')::numeric = 12600 and (c->>'below_limit')::boolean and (c->>'pct')::numeric = 0 and (c->>'quota')::numeric = 0, 'por debajo del límite: 0 %';
  assert ((erp.payslip_calc(baja, '2026-01-31'))->>'irpf')::numeric = 0, 'sin retención';
  -- temporal: el tipo calculado sale por debajo del 2 % → 2 %
  c := erp.irpf_calc(temp, '2026-01-31');
  assert (c->>'raw_pct')::numeric < 2 and (c->>'raw_pct')::numeric > 0 and (c->>'general_pct')::numeric = 2 and (c->>'pct')::numeric = 2,
    'contrato de menos de un año: mínimo 2 % (' || (c->>'raw_pct') || ')';
  -- un concepto que cotiza y no tributa: entra en la base de SS y no en la de IRPF
  c := erp.payslip_calc(cot, '2026-01-31');
  assert (c->>'cc_base')::numeric = 1770 and (c->>'irpf_base')::numeric = 1750 and (c->>'salary')::numeric = 1770,
    'cotiza (1.770) y no tributa (1.750): ' || (c->>'cc_base') || ' / ' || (c->>'irpf_base');
  assert (select l->>'tax' = 'exempt' and l->>'salary_kind' = 'non_salary' from jsonb_array_elements(c->'lines') l where l->>'code' = 'SEGURO'), 'atributos de la línea';
  -- a mano: el % de la ficha, como en la 0049
  c := erp.payslip_calc(man, '2026-01-31');
  assert (c->>'irpf_pct')::numeric = 12 and (c->>'irpf')::numeric = 210 and not (c->>'irpf_auto')::boolean and c->'irpf_detail' = 'null'::jsonb, 'IRPF a mano: 12 % de 1.750';
  -- situación 1 sin hijos: no existe
  assert public.falla(format('select erp.save_employee(%L)', jsonb_build_object('company_id', o, 'name', 'X', 'hire_date', '2026-01-01',
           'monthly_salary', 1000, 'family_situation', 1)), 'at least one descendant'), 'situación 1 necesita hijos';
  -- acumulados de partida: una nómina que empieza en abril con lo cobrado antes (3 × 1.750, tipo 8 %)
  perform erp.save_irpf_opening(jsonb_build_object('employee_id', cot, 'year', 2026, 'months', 3, 'gross', 5250, 'ss', 341.25, 'irpf', 420, 'irpf_pct', 8));
  c := erp.irpf_calc(cot, '2026-04-30');
  assert (c->'accumulated'->>'gross')::numeric = 5250 and (c->'accumulated'->>'irpf')::numeric = 420 and (c->>'retrib')::numeric = 21000,
    'los acumulados entran en el año: ' || (c->>'retrib');
  assert c->'previous'->>'source' = 'opening' and c->>'mode' in ('kept', 'regularized'), 'el tipo de partida, con la regla del §2.8';
  assert (c->>'mode' = 'kept') = ((c->'previous'->>'quota')::numeric = (c->>'quota')::numeric), 'kept solo si la cuota no cambia';
  insert into public.ctx values ('T', temp);
end $$;
-- sin parámetros de 2027 (aunque haya tipos de cotización y convenio de 2027): no se calcula (AF-87)
reset role;
insert into erp.ss_limits (year, max_base, min_base, solidarity_1, solidarity_2, legal_reference)
select 2027, max_base, min_base, solidarity_1, solidarity_2, 'prueba' from erp.ss_limits where year = 2026;
insert into erp.ss_rates (year, concept, sort, name, name_en, employer_pct, employee_pct)
select 2027, concept, sort, name, name_en, employer_pct, employee_pct from erp.ss_rates where year = 2026;
set role authenticated;
do $$ declare o uuid := (select v from public.ctx where k = 'O'); t uuid := (select v from public.ctx where k = 'T'); begin
  perform erp.copy_agreement(o, 2026, 2027);
  assert ((erp.payslip_core(t, '2027-01-31'))->>'salary')::numeric > 0, 'la cotización de 2027 sí se calcula (prueba)';
  assert public.falla(format('select erp.irpf_calc(%L, %L)', t, '2027-01-31'), 'no IRPF parameters'), 'sin parámetros del IRPF de 2027: no se calcula';
  assert public.falla(format('select erp.payslip_calc(%L, %L)', t, '2027-01-31'), 'no IRPF parameters'), 'ni la nómina con IRPF calculado';
  assert public.falla(format('select erp.irpf_opening_suggest(%L, 2027, 3)', t), 'no IRPF parameters'), 'ni los acumulados sugeridos';
end $$;
reset role;
delete from erp.ss_rates where year = 2027;
delete from erp.ss_limits where year = 2027;
set role authenticated;

-- ---------- 8. Control sobre la v0.78.0 (v0.79.0) ----------
do $$ declare o uuid := (select v from public.ctx where k = 'O'); t uuid := (select v from public.ctx where k = 'T'); k3 uuid; k2 uuid; q3 jsonb; q2 jsonb; c jsonb; f jsonb; begin
  -- AF-90 · más de dos descendientes: la base para calcular el tipo baja 600 € (art. 83.3 RIRPF)
  k3 := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Tres hijos', 'hire_date', '2026-01-01', 'agreement_group', 'OF',
    'irpf_auto', true, 'family_situation', 2, 'descendants', 3));
  k2 := erp.save_employee(jsonb_build_object('company_id', o, 'name', 'Dos hijos', 'hire_date', '2026-01-01', 'agreement_group', 'OF',
    'irpf_auto', true, 'family_situation', 2, 'descendants', 2));
  q3 := erp.irpf_calc(k3, '2026-01-31'); q2 := erp.irpf_calc(k2, '2026-01-31');
  assert (q3->>'large_family')::numeric = 600 and (q2->>'large_family')::numeric = 0, 'AF-90: 600 € solo con más de dos';
  assert (q3->>'base')::numeric = (q3->>'net_income')::numeric - 2000 - (q3->>'reduction')::numeric - 600, 'AF-90: base − 600 (un peldaño más)';
  assert (q2->>'base')::numeric = (q2->>'net_income')::numeric - 2000 - (q2->>'reduction')::numeric, 'con dos, sin los 600';
  -- AF-89 · contrato de menos de un año con un tipo regularizado menor del 2 % → 2,00 (art. 86.2 RIRPF)
  f := erp.payslip_core(t, '2026-04-30', true);
  perform erp.save_irpf_opening(jsonb_build_object('employee_id', t, 'year', 2026, 'months', 3, 'gross', 3 * (f->>'taxable')::numeric + 300,
    'ss', 3 * (f->>'ss_employee')::numeric, 'irpf', 300, 'irpf_pct', 6));
  c := erp.irpf_calc(t, '2026-04-30');
  assert c->>'mode' = 'regularized' and not (c->>'below_limit')::boolean, 'AF-89: regulariza y pasa del límite';
  assert (c->>'reg_raw_pct')::numeric < 2 and (c->>'pct')::numeric = 2.00, 'AF-89: ' || (c->>'reg_raw_pct') || ' → 2,00';
  perform erp.save_irpf_opening(jsonb_build_object('employee_id', t, 'year', 2026, 'months', 0));
end $$;

-- ---------- 7. Permisos ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m uuid; begin
  assert not exists (select 1 from erp.employees where company_id = e), 'RLS: otra empresa no ve los empleados ni su modelo 145';
  assert not exists (select 1 from erp.irpf_openings where company_id = e), 'ni los acumulados';
  m := (select v from public.ctx where k = 'M');
  assert public.falla(format('select erp.irpf_calc(%L, %L)', m, '2026-04-30'), 'not found'), 'ni el cálculo';
  assert public.falla(format('select erp.irpf_opening_suggest(%L, 2026, 3)', m), 'not found'), 'ni la sugerencia';
  assert public.falla(format('select erp.save_irpf_opening(%L::jsonb)', jsonb_build_object('employee_id', m, 'year', 2026, 'months', 1)), 'permission'), 'ni guarda acumulados';
  assert public.falla(format('select erp.save_payroll_header(%L, %L, %L)', e, 'x', 'y'), 'permission'), 'ni los datos del recibo';
  assert public.falla('insert into erp.irpf_openings (employee_id, company_id, year, months, gross, ss, irpf, irpf_pct) values (gen_random_uuid(), gen_random_uuid(), 2026, 1, 0, 0, 0, 0)',
    'permission denied'), 'sin escritura directa';
  assert exists (select 1 from erp.irpf_params where year = 2026), 'los parámetros del año son públicos (norma)';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); n int; begin
  while erp.purge_company_step(e, 5000) > 0 loop end loop;
  perform erp.purge_company_step(e, 5000);
  select count(*) into n from erp.irpf_openings where company_id = e;
  assert n = 0, 'borrado: acumulados';
  assert not exists (select 1 from erp.companies where id = e), 'la empresa, borrada';
end $$;

\echo 'FASE 101 OK · Nómina II (IRPF)'
