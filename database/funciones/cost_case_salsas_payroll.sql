-- =====================================================================
-- erp.cost_case_salsas_payroll · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0116_payroll_agreement 0117_payroll_irpf 0118_payroll_termination 0119_labour_variance 0120_stock_kardex 0125_management_forecast   →   la vigente es la de 0125_management_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_case_salsas_payroll(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare x record; v_emp uuid; o jsonb;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.payroll_runs where company_id = e and period = '2026-04-30' and status = 'posted') then return; end if;
  update erp.companies set payroll_address = 'Polígono Industrial Ficticio, nave 7 · 38000 Santa Cruz de Tenerife (ficticio)',
    payroll_ccc = '38 1234567 89 (ficticio)' where id = e;
  perform erp.save_agreement(jsonb_build_object('company_id', e, 'year', 2026, 'name', 'Convenio de práctica 2026 (ficticio)',
    'seniority_amount', 30, 'seniority_years', 3, 'extra_payments', 2, 'extra_prorated', true, 'extra_with_seniority', true,
    'overtime_price', 15,
    'groups', '[{"code": "JEFE", "name": "Jefe de planta", "name_en": "Plant manager", "ss_group": 3, "base_salary": 1700},
                {"code": "OFADM", "name": "Oficial administrativo", "name_en": "Administrative officer", "ss_group": 5, "base_salary": 1450},
                {"code": "OF1", "name": "Oficial 1.ª de fábrica", "name_en": "First-class factory worker", "ss_group": 8, "base_salary": 1400},
                {"code": "PEON", "name": "Peón", "name_en": "Labourer", "ss_group": 10, "base_salary": 1300, "salary_unit": "day"}]'::jsonb,
    'bonuses', '[{"code": "TRANSP", "name": "Plus de transporte", "name_en": "Transport allowance", "amount": 60, "contributes": true,
                  "salary_kind": "non_salary", "tax": "taxable", "unit": "month", "variable": false}]'::jsonb));
  for x in select * from (values
      ('Pedro', 'JEFE', 'indefinite', '2019-03-01'::date, 1.95, '[{"c": "05", "h": 160, "x": 0}]', 2, 2, 1, true, false),
      ('Lucía', 'OFADM', 'indefinite', '2022-09-01'::date, 1.50, '[{"c": "90", "h": 160, "x": 0}]', 1, 1, 0, true, false),
      ('Marta', 'OF1', 'indefinite', '2024-02-01'::date, 1.95, '[{"c": "02", "h": 160, "x": 6}]', 3, 0, 0, false, false),
      ('Jorge', 'OF1', 'indefinite', '2022-11-02'::date, 1.95, '[{"c": "03", "h": 120, "x": 0}, {"c": "04", "h": 40, "x": 0}]', 3, 1, 0, false, false),
      ('Luis',  'PEON', 'indefinite', '2024-03-01'::date, 1.95, '[{"c": "01", "h": 160, "x": 0}]', 3, 0, 0, false, false),
      ('Sara',  'PEON', 'temporary', '2026-01-01'::date, 1.95, '[{"c": "01", "h": 80, "x": 0}, {"c": "02", "h": 80, "x": 0}]', 3, 0, 0, false, true))
      v(name, grp, contract, senior, atep, hours, sit, kids, under3, kids_full, short) loop
    v_emp := erp.save_employee(jsonb_build_object('company_id', e, 'name', x.name, 'contract_type', x.contract, 'hire_date', '2026-01-01',
      'seniority_date', x.senior, 'agreement_group', x.grp, 'extra_payments', 2, 'extra_prorated', true, 'irpf_pct', 0, 'at_ep_pct', x.atep,
      'irpf_auto', true, 'family_situation', x.sit, 'descendants', x.kids, 'descendants_under3', x.under3, 'descendants_full', x.kids_full,
      'short_contract', x.short));
    insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours)
    select e, v_emp, '2026-04-30', c.id, (h->>'h')::numeric, (h->>'x')::numeric
    from jsonb_array_elements(x.hours::jsonb) h join erp.cost_centers c on c.company_id = e and c.code = h->>'c';
    -- enero a marzo: tres meses de su nómina normal (sin horas extra), con la retención calculada igual
    o := erp.irpf_opening_calc(v_emp, 2026, 3);
    insert into erp.irpf_openings (employee_id, company_id, year, months, gross, ss, irpf, irpf_pct)
    values (v_emp, e, 2026, 3, (o->>'gross')::numeric, (o->>'ss')::numeric, (o->>'irpf')::numeric, (o->>'irpf_pct')::numeric)
    on conflict (employee_id, year) do nothing;
  end loop;
  perform erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-04-30'));
  perform erp.case_mark(e, 24);
  -- v0.79.0 · 25. Luis: despido objetivo por causas económicas el 31-05-2026, sin vacaciones disfrutadas (§3 del diseño)
  perform erp.post_termination(jsonb_build_object('employee_id', (select id from erp.employees where company_id = e and name = 'Luis'),
    'date', '2026-05-31', 'cause', 'objective', 'vacation_days_taken', 0));
  perform erp.case_mark(e, 25);
  -- v0.80.0 · 26 a 29. Abril en costes, con la mano de obra de la nómina (§3 del diseño v0.80.0), en borrador
  perform erp.cost_case_salsas_april(e);
  -- v0.81.0 · 30 a 33. El aceite de mayo en el almacén (§3 del diseño v0.81.0)
  perform erp.stock_case_salsas_may(e);
  -- v0.86.0 · 34 y 35. Ventas del 1 al 15 de mayo, pedidos confirmados y contratos fijos (§3 del diseño v0.86.0)
  perform erp.forecast_case_salsas(e);
end $function$
;
