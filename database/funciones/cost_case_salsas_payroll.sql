-- =====================================================================
-- erp.cost_case_salsas_payroll · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0116_payroll_agreement   →   la vigente es la de 0116_payroll_agreement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_case_salsas_payroll(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare x record; v_emp uuid; n int := 0;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.payroll_runs where company_id = e and period = '2026-04-30' and status = 'posted') then return; end if;
  perform erp.save_agreement(jsonb_build_object('company_id', e, 'year', 2026, 'name', 'Convenio de práctica 2026 (ficticio)',
    'seniority_amount', 30, 'seniority_years', 3, 'extra_payments', 2, 'extra_prorated', true, 'extra_with_seniority', true,
    'overtime_price', 15,
    'groups', '[{"code": "JEFE", "name": "Jefe de planta", "name_en": "Plant manager", "ss_group": 3, "base_salary": 1700},
                {"code": "OFADM", "name": "Oficial administrativo", "name_en": "Administrative officer", "ss_group": 5, "base_salary": 1450},
                {"code": "OF1", "name": "Oficial 1.ª de fábrica", "name_en": "First-class factory worker", "ss_group": 8, "base_salary": 1400},
                {"code": "PEON", "name": "Peón", "name_en": "Labourer", "ss_group": 10, "base_salary": 1300}]'::jsonb,
    'bonuses', '[{"code": "TRANSP", "name": "Plus de transporte", "name_en": "Transport allowance", "amount": 60, "contributes": true}]'::jsonb));
  for x in select * from (values
      ('Pedro', 'JEFE', 'indefinite', '2019-03-01'::date, 3.00, '[{"c": "05", "h": 160, "x": 0}]'),
      ('Lucía', 'OFADM', 'indefinite', '2022-09-01'::date, 1.00, '[{"c": "90", "h": 160, "x": 0}]'),
      ('Marta', 'OF1', 'indefinite', '2024-02-01'::date, 3.00, '[{"c": "02", "h": 160, "x": 6}]'),
      ('Jorge', 'OF1', 'indefinite', '2022-11-02'::date, 3.00, '[{"c": "03", "h": 120, "x": 0}, {"c": "04", "h": 40, "x": 0}]'),
      ('Luis',  'PEON', 'indefinite', '2025-01-07'::date, 3.00, '[{"c": "01", "h": 160, "x": 0}]'),
      ('Sara',  'PEON', 'temporary', '2026-01-01'::date, 3.00, '[{"c": "01", "h": 80, "x": 0}, {"c": "02", "h": 80, "x": 0}]'))
      v(name, grp, contract, senior, atep, hours) loop
    v_emp := erp.save_employee(jsonb_build_object('company_id', e, 'name', x.name, 'contract_type', x.contract, 'hire_date', '2026-01-01',
      'seniority_date', x.senior, 'agreement_group', x.grp, 'extra_payments', 2, 'extra_prorated', true, 'irpf_pct', 10, 'at_ep_pct', x.atep));
    insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours)
    select e, v_emp, '2026-04-30', c.id, (h->>'h')::numeric, (h->>'x')::numeric
    from jsonb_array_elements(x.hours::jsonb) h join erp.cost_centers c on c.company_id = e and c.code = h->>'c';
  end loop;
  perform erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-04-30'));
  perform erp.case_mark(e, 24);
end $function$
;
