-- =====================================================================
-- erp.capacity_case_salsas · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_case_salsas(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare x record; v uuid; n int; m int; a uuid; b uuid; c jsonb; o jsonb; v_g numeric; v_s numeric; v_i numeric; v_center uuid;
begin
  if exists (select 1 from erp.workforce_people where company_id = e) or not exists (select 1 from erp.operating_plan_lines where company_id = e and year = 2027 and month = 3)
     or (select count(*) from erp.employees where company_id = e and name in ('Marta', 'Jorge') and agreement_group is not null and end_date is null) <> 2 then return; end if;
  -- el convenio de 2027: el de 2026, con sus tipos mientras no salgan los del año
  select id into a from erp.labor_agreements where company_id = e and year = 2026;
  if a is null or exists (select 1 from erp.labor_agreements where company_id = e and year = 2027) then return; end if;
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated, extra_with_seniority, overtime_price, rates_year)
  select company_id, 2027, 'Convenio de práctica 2027 (ficticio)', seniority_amount, seniority_years, extra_payments, extra_prorated, extra_with_seniority, overtime_price, 2026 from erp.labor_agreements where id = a returning id into b;
  insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit) select b, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit from erp.agreement_groups where agreement_id = a;
  insert into erp.agreement_bonuses (agreement_id, company_id, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable)
  select b, company_id, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable from erp.agreement_bonuses where agreement_id = a;
  -- la plantilla (ficticia, sin DNI ni IBAN)
  update erp.employees set end_date = '2026-12-31' where company_id = e and name = 'Sara' and contract_type = 'temporary' and end_date is null;
  select coalesce(max(substring(code from '^EMP-(\d+)$')::int), 0) into n from erp.employees where company_id = e;
  insert into erp.employees (company_id, code, name, contract_type, hire_date, monthly_salary, extra_payments, extra_prorated, irpf_pct, at_ep_pct, agreement_group, seniority_date, irpf_auto, family_situation, descendants, descendants_full)
  select e, 'EMP-' || lpad((n + q.o)::text, 4, '0'), q.name, 'indefinite', '2027-01-01', g.base_salary, 2, true, 0, 1.95, q.grp, '2027-01-01', true, 3, q.kids, false
  from (values (1, 'Carmen', 'OF1', 1), (2, 'Nauzet', 'PEON', 0), (3, 'Yaiza', 'PEON', 0), (4, 'Ayoze', 'PEON', 2)) q(o, name, grp, kids) join erp.agreement_groups g on g.agreement_id = b and g.code = q.grp;
  for x in select q.name, q.center, w.id as emp from (values ('Marta', '02'), ('Jorge', '03'), ('Carmen', '04'), ('Nauzet', '01'), ('Yaiza', '01'), ('Ayoze', '02')) q(name, center) join erp.employees w on w.company_id = e and w.name = q.name and w.end_date is null loop
    insert into erp.workforce_people (company_id, employee_id, post, hours_day, hour_wage, start_date) values (e, x.emp, 'Operario de producción', 8, 12, '2027-01-01') returning id into v;
    select id into v_center from erp.cost_centers where company_id = e and code = x.center;
    for m in 1..2 loop   -- las horas de enero y febrero, con 5 extra cada mes
      insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours) values (e, x.emp, (make_date(2027, m, 1) + interval '1 month')::date - 1, v_center, 160, 5) on conflict do nothing;
    end loop;
    if x.name = 'Nauzet' then
      insert into erp.workforce_availability (person_id, day, company_id, available, reason, known_on) select v, g::date, e, false, 'sick', '2027-03-15' from generate_series(timestamp '2027-03-15', timestamp '2027-03-31', interval '1 day') g;
    end if;
  end loop;
  -- lo cobrado y retenido en enero y febrero (con sus horas extra): el punto de partida del IRPF de marzo
  for x in select w.id from erp.employees w where w.company_id = e and w.hire_date <= '2027-01-01' and w.end_date is null and w.irpf_auto loop
    o := erp.irpf_opening_calc(x.id, 2027, 2); v_g := 0; v_s := 0; v_i := 0;
    for m in 1..2 loop
      c := erp.payslip_core(x.id, (make_date(2027, m, 1) + interval '1 month')::date - 1, false);
      v_g := v_g + (c->>'irpf_base')::numeric; v_s := v_s + (c->>'ss_employee')::numeric; v_i := v_i + round((c->>'irpf_base')::numeric * (o->>'irpf_pct')::numeric / 100, 2);
    end loop;
    insert into erp.irpf_openings (employee_id, company_id, year, months, gross, ss, irpf, irpf_pct) values (x.id, e, 2027, 2, v_g, v_s, v_i, (o->>'irpf_pct')::numeric) on conflict (employee_id, year) do nothing;
  end loop;
  -- la norma: 25 cajas por persona y día de 8 horas, es decir, 0,32 horas por caja
  insert into erp.productivity_norms (company_id, post, product_id, units_per_hour) select e, 'Operario de producción', p.id, 3.125 from erp.cost_products p where p.company_id = e and p.code in ('R', 'V') on conflict do nothing;
  insert into erp.capacity_settings (company_id, overtime_pct, ss_pct, severance_days, training_days, bonus_per_unit) values (e, 125, 32, 12, 1, 0.50) on conflict do nothing;
end $function$
;
