-- =====================================================================
-- erp.call_up_queue · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.call_up_queue(p_company uuid, p_date date, p_end date DEFAULT NULL::date, p_group text DEFAULT NULL::text)
 RETURNS TABLE(rank integer, employee_id uuid, code text, name text, seniority_date date, agreement_group text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  return query select (row_number() over (order by coalesce(e.seniority_date, e.hire_date), e.code))::int, e.id, e.code, e.name, coalesce(e.seniority_date, e.hire_date), e.agreement_group
  from erp.employees e where e.company_id = p_company and e.contract_type = 'fixed_discontinuous' and e.hire_date <= p_date and coalesce(e.end_date, 'infinity') >= coalesce(p_end, p_date)
    and (p_group is null or e.agreement_group = p_group)
    and not exists (select 1 from erp.activity_periods a where a.employee_id = e.id and a.status <> 'cancelled' and a.start_date <= coalesce(p_end, 'infinity') and coalesce(a.end_date, 'infinity') >= p_date);
end $function$
;
