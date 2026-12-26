-- =====================================================================
-- erp.call_up · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.call_up(p_company uuid, p_employee uuid, p_date date, p_number integer DEFAULT 1, p_end date DEFAULT NULL::date, p_notice date DEFAULT NULL::date, p_group text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_notice date := coalesce(p_notice, least(current_date, p_date)); v_n int := coalesce(p_number, 1); v_free int; r record; v_out jsonb := '[]'; v_id uuid; v_run date;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register payroll in this company'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  if v_notice > p_date then raise exception 'The call-up notice goes before the start of the activity'; end if;
  if p_end < p_date then raise exception 'The end date is before the start date'; end if;
  if v_n < 1 then raise exception 'Choose how many people to call'; end if;
  perform pg_advisory_xact_lock(hashtext('call_up/' || p_company));
  select max(x.period) into v_run from erp.payroll_runs x where x.company_id = p_company and x.status = 'posted' and x.kind = 'monthly' and x.period >= p_date;
  if v_run is not null then raise exception 'The payroll of % is already posted: the activity cannot change up to that month', to_char(v_run, 'MM/YYYY'); end if;
  if p_employee is not null then
    if not exists (select 1 from erp.employees where id = p_employee and company_id = p_company and contract_type = 'fixed_discontinuous') then raise exception 'This person is not a fixed discontinuous worker'; end if;
    p_group := (select agreement_group from erp.employees where id = p_employee);   -- el orden se mira entre los de su puesto
    if not exists (select 1 from erp.call_up_queue(p_company, p_date, p_end, p_group) q where q.employee_id = p_employee) then raise exception 'This person is already active on those days'; end if;
    v_n := 1;
  else
    select count(*) into v_free from erp.call_up_queue(p_company, p_date, p_end, p_group);
    if v_free < v_n then raise exception 'Only % people are free in the pool for those days', v_free; end if;
  end if;
  for r in select q.* from erp.call_up_queue(p_company, p_date, p_end, p_group) q where p_employee is null and q.rank <= v_n or q.employee_id = p_employee order by q.rank loop
    insert into erp.activity_periods (company_id, employee_id, notice_date, start_date, end_date, out_of_order) values (p_company, r.employee_id, v_notice, p_date, p_end, r.rank > v_n) returning id into v_id;
    v_out := v_out || jsonb_build_object('id', v_id, 'employee_id', r.employee_id, 'code', r.code, 'name', r.name, 'seniority_date', r.seniority_date, 'out_of_order', r.rank > v_n);
  end loop;
  return jsonb_build_object('notice', v_notice, 'start', p_date, 'end', p_end, 'people', v_out);
end $function$
;
