-- =====================================================================
-- erp.irpf_opening_suggest · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf   →   la vigente es la de 0117_payroll_irpf
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.irpf_opening_suggest(p_employee uuid, p_year integer, p_months integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid;
begin
  select company_id into v_company from erp.employees where id = p_employee;
  if v_company is null or not erp.can_read(v_company) then raise exception 'Employee not found'; end if;
  return erp.irpf_opening_calc(p_employee, p_year, p_months);
end $function$
;
