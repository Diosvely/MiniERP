-- =====================================================================
-- erp.hotel_payroll_people · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_payroll_people(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_id uuid; r record; y int; v_period uuid;
begin
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated, extra_with_seniority, overtime_price, table_kind, valid_from, valid_to, weekly_hours)
  values (e, 2026, 'Convenio de hostelería (importes ficticios)', 0, 3, 2, true, true, 13.21, 'lab', date '2026-01-01', date '2026-12-31', 40) returning id into v_id;
  insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, area, level) values
    (v_id, e, 'PISOS', 'Camarera de pisos', 'Housekeeper', 9, 1450, 10, 'Pisos y limpieza', 'Nivel de laboratorio');
  insert into erp.in_kind_settings (company_id) values (e) on conflict (company_id) do nothing;
  insert into erp.employees (company_id, code, name, contract_type, hire_date, seniority_date, monthly_salary, extra_payments, extra_prorated, at_ep_pct, agreement_group, irpf_auto)
  select e, x.code, x.name || ' (ficticia)', x.kind, x.since, x.since, 1450, 2, true, 1.50, 'PISOS', true from (values
    ('PIS-01', 'Carmen Dorta', 'indefinite', date '2019-03-01'), ('PIS-02', 'Dolores Afonso', 'indefinite', date '2020-06-01'),
    ('PIS-03', 'Nayra Bencomo', 'fixed_discontinuous', date '2022-11-01'), ('PIS-04', 'Yaiza Marrero', 'fixed_discontinuous', date '2022-11-07'),
    ('PIS-05', 'Candelaria Ruano', 'fixed_discontinuous', date '2022-11-14'), ('PIS-06', 'Idaira Fumero', 'fixed_discontinuous', date '2022-11-21'),
    ('PIS-07', 'Gara Trujillo', 'fixed_discontinuous', date '2022-12-01'), ('PIS-08', 'Acerina Melián', 'fixed_discontinuous', date '2022-12-05')) x(code, name, kind, since);
  -- las temporadas anteriores, de noviembre a abril: se llamó a las seis
  for y in 2022..2025 loop
    insert into erp.activity_periods (company_id, employee_id, notice_date, start_date, end_date, status)
    select e, p.id, make_date(y, 10, 15), greatest(make_date(y, 11, 1), p.hire_date), make_date(y, 12, 31), 'ended' from erp.employees p where p.company_id = e and p.contract_type = 'fixed_discontinuous';
    if y < 2025 then
      insert into erp.activity_periods (company_id, employee_id, notice_date, start_date, end_date, status)
      select e, p.id, make_date(y, 12, 15), make_date(y + 1, 1, 1), make_date(y + 1, 4, 30), 'ended' from erp.employees p where p.company_id = e and p.contract_type = 'fixed_discontinuous';
    end if;
  end loop;
  -- 2026: a las cuatro de más antigüedad, dos veces
  perform erp.call_up(e, null, date '2026-01-01', 4, date '2026-04-30', date '2025-12-15', 'PISOS');
  for r in select x.employee_id from erp.activity_periods x where x.company_id = e and x.start_date = date '2026-01-01' loop perform erp.end_activity(r.employee_id, date '2026-04-30'); end loop;
  perform erp.call_up(e, null, date '2026-11-01', 4, date '2026-12-31', date '2026-10-15', 'PISOS');
  -- la plantilla de pisos para la ficha de capacidad: 160 horas al mes cada una
  insert into erp.workforce_people (company_id, employee_id, post, hours_day, hour_wage, start_date, month_hours) select e, p.id, 'Pisos', 8, 10.57, date '2026-11-01', 160 from erp.employees p where p.company_id = e;
  insert into erp.capacity_settings (company_id, ss_pct) values (e, 32) on conflict (company_id) do nothing;
  if not exists (select 1 from erp.operation_forecasts o where o.company_id = e and o.month = date '2026-11-01') then
    perform erp.save_operation_forecast(jsonb_build_object('company_id', e, 'cut', '2026-10-15', 'month', '2026-11-01'));
  end if;
end $function$
;
