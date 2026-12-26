-- =====================================================================
-- erp.end_activity · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.end_activity(p_employee uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare e erp.employees; a erp.activity_periods; v_run date;
begin
  select * into e from erp.employees where id = p_employee;
  if e.id is null or not erp.can_write(e.company_id) then raise exception 'No permission to register payroll in this company'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  perform pg_advisory_xact_lock(hashtext('call_up/' || e.company_id));
  select * into a from erp.activity_periods x where x.employee_id = p_employee and x.status <> 'cancelled' and x.start_date <= p_date order by x.start_date desc limit 1;
  if a.id is null or a.status = 'ended' then raise exception 'This person has no activity to end on that day'; end if;
  if exists (select 1 from erp.activity_periods x where x.employee_id = p_employee and x.status <> 'cancelled' and x.id <> a.id and x.start_date > a.start_date and x.start_date <= p_date) then raise exception 'This person is already active on those days'; end if;
  if p_date is distinct from a.end_date then   -- con la misma fecha solo se confirma
    select max(x.period) into v_run from erp.payroll_runs x where x.company_id = e.company_id and x.status = 'posted' and x.kind = 'monthly' and x.period > least(p_date, coalesce(a.end_date, p_date));
    if v_run is not null then raise exception 'The payroll of % is already posted: the activity cannot change up to that month', to_char(v_run, 'MM/YYYY'); end if;
  end if;
  update erp.activity_periods set end_date = p_date, status = 'ended' where id = a.id;
  return jsonb_build_object('id', a.id, 'name', e.name, 'start', a.start_date, 'end', p_date, 'inactive_from', p_date + 1);
end $function$
;
