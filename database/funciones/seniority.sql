-- =====================================================================
-- erp.seniority · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.seniority(p_employee uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare e erp.employees; f date; t date; i interval; v_worked int; v_year int; v_run date;
begin
  select * into e from erp.employees where id = p_employee;
  if e.id is null or not erp.can_read(e.company_id) then raise exception 'Employee not found'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  f := coalesce(e.seniority_date, e.hire_date); t := least(p_date, coalesce(e.end_date, p_date)); v_run := make_date(extract(year from t)::int, 1, 1);
  if t < f then return jsonb_build_object('employee_id', e.id, 'name', e.name, 'contract_type', e.contract_type, 'date', t, 'start', f, 'years', 0, 'months', 0, 'days', 0, 'total_days', 0, 'worked_days', 0, 'worked_months', 0, 'year_days', 0, 'holidays', 0); end if;
  i := age(t + 1, f);   -- el último día también cuenta
  v_worked := case when e.contract_type = 'fixed_discontinuous' then erp.activity_days(e.id, f, t) else t - f + 1 end;
  v_year := erp.activity_days(e.id, greatest(v_run, f), t);
  return jsonb_build_object('employee_id', e.id, 'name', e.name, 'contract_type', e.contract_type, 'date', t, 'start', f,
    'years', extract(year from i)::int, 'months', extract(month from i)::int, 'days', extract(day from i)::int, 'total_days', t - f + 1,
    -- los de la indemnización: solo lo trabajado (en meses, el mes empezado cuenta entero)
    'worked_days', v_worked, 'worked_months', ceil(v_worked * 12 / 365.0)::int,
    'year_days', v_year, 'holidays', round(30.0 * v_year / 365, 2));
end $function$
;
