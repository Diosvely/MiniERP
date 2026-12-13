-- =====================================================================
-- erp.save_payroll_hours · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0116_payroll_agreement 0118_payroll_termination   →   la vigente es la de 0118_payroll_termination
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_payroll_hours(p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_period date; x jsonb; v_center uuid; n int := 0;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if (p->>'period') is null then raise exception 'The month is required'; end if;
  v_period := (date_trunc('month', (p->>'period')::date) + interval '1 month - 1 day')::date;
  if exists (select 1 from erp.payroll_runs r where r.company_id = v_company and r.period = v_period and r.status = 'posted' and r.kind = 'monthly') then
    raise exception 'The payroll of % is already posted: undo it to change the hours', to_char(v_period, 'MM/YYYY');
  end if;
  delete from erp.payroll_hours where company_id = v_company and period = v_period;
  for x in select * from jsonb_array_elements(coalesce(p->'rows', '[]')) loop
    if coalesce((x->>'normal_hours')::numeric, 0) = 0 and coalesce((x->>'extra_hours')::numeric, 0) = 0 then continue; end if;
    if coalesce((x->>'normal_hours')::numeric, 0) < 0 or coalesce((x->>'extra_hours')::numeric, 0) < 0 then
      raise exception 'The hours cannot be negative';
    end if;
    if not exists (select 1 from erp.employees where id = (x->>'employee_id')::uuid and company_id = v_company) then
      raise exception 'Employee not found';
    end if;
    select id into v_center from erp.cost_centers where company_id = v_company and code = x->>'center_code';
    if v_center is null then raise exception 'Cost centre % not found', x->>'center_code'; end if;
    insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours, overtime_kind)
    values (v_company, (x->>'employee_id')::uuid, v_period, v_center, coalesce((x->>'normal_hours')::numeric, 0),
            coalesce((x->>'extra_hours')::numeric, 0), coalesce(x->>'overtime_kind', 'ordinary'));
    n := n + 1;
  end loop;
  return n;
end $function$
;
