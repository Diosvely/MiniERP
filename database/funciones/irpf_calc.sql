-- =====================================================================
-- erp.irpf_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf   →   la vigente es la de 0117_payroll_irpf
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.irpf_calc(p_employee uuid, p_period date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare e erp.employees; v_period date := (date_trunc('month', p_period) + interval '1 month - 1 day')::date;
begin
  select * into e from erp.employees where id = p_employee;
  if e.id is null or not erp.can_read(e.company_id) then raise exception 'Employee not found'; end if;
  return erp.irpf_compute(e, v_period, erp.payslip_core(e.id, v_period, false))
      || jsonb_build_object('employee_id', e.id, 'code', e.code, 'name', e.name, 'irpf_auto', e.irpf_auto);
end $function$
;
