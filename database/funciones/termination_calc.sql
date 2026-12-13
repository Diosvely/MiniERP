-- =====================================================================
-- erp.termination_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0118_payroll_termination   →   la vigente es la de 0118_payroll_termination
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.termination_calc(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare e erp.employees;
begin
  select * into e from erp.employees where id = (p->>'employee_id')::uuid;
  if e.id is null or not erp.can_read(e.company_id) then raise exception 'Employee not found'; end if;
  return erp.termination_compute(e, (p->>'date')::date, p->>'cause', coalesce((p->>'vacation_days_taken')::numeric, 0),
                                 coalesce((p->>'recognized')::boolean, false), nullif(p->>'agreed_indemnity', '')::numeric);
end $function$
;
