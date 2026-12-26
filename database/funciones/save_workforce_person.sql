-- =====================================================================
-- erp.save_workforce_person · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_workforce_person(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_emp uuid := nullif(p->>'employee_id', '')::uuid; v_staff uuid := nullif(p->>'staff_id', '')::uuid; v_post text := btrim(coalesce(p->>'post', '')); v_id uuid;
  v_hours numeric := coalesce(nullif(p->>'hours_day', '')::numeric, 8); v_wage numeric := coalesce(nullif(p->>'hour_wage', '')::numeric, 0); v_from date := nullif(p->>'start_date', '')::date; v_to date := nullif(p->>'end_date', '')::date; v_month numeric := nullif(p->>'month_hours', '')::numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if num_nonnulls(v_emp, v_staff) <> 1 or not (exists (select 1 from erp.employees where id = v_emp and company_id = v_company) or exists (select 1 from erp.service_staff where id = v_staff and company_id = v_company)) then raise exception 'Choose the person'; end if;
  if length(v_post) not between 1 and 60 then raise exception 'Write the post'; end if;
  if v_hours <= 0 or v_hours > 12 or v_wage < 0 then raise exception 'Check the hours per day (up to 12) and the hourly wage'; end if;
  if v_month <= 0 or v_month > 250 then raise exception 'Check the hours per month (up to 250)'; end if;   -- v1.10.0
  if v_to < v_from then raise exception 'The end date is before the start date'; end if;
  select id into v_id from erp.workforce_people where company_id = v_company and (employee_id = v_emp or staff_id = v_staff);
  if v_id is null then insert into erp.workforce_people (company_id, employee_id, staff_id, post, hours_day, hour_wage, start_date, end_date, month_hours) values (v_company, v_emp, v_staff, v_post, v_hours, v_wage, v_from, v_to, v_month) returning id into v_id;
  else update erp.workforce_people set post = v_post, hours_day = v_hours, hour_wage = v_wage, start_date = v_from, end_date = v_to, month_hours = v_month where id = v_id; end if;
  return jsonb_build_object('id', v_id);
end $function$
;
