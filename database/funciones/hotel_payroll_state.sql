-- =====================================================================
-- erp.hotel_payroll_state · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_payroll_state(p_company uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.employees x where x.company_id = c.id and x.code = 'PIS-01') then
                case when exists (select 1 from erp.payroll_runs r where r.company_id = c.id and r.kind = 'monthly' and r.period = date '2026-12-31') then 'done'
                     when exists (select 1 from erp.fiscal_years f where f.company_id = c.id and f.year = 2026 and f.status = 'closed') then 'closed' else 'running' end
              when exists (select 1 from erp.fiscal_years f where f.company_id = c.id and f.year = 2026 and f.status = 'closed') then 'closed'
              when exists (select 1 from erp.employees x where x.company_id = c.id) or exists (select 1 from erp.labor_agreements a where a.company_id = c.id) then 'staff'
              else 'pending' end
  from erp.companies c where c.id = p_company and erp.can_read(c.id);
$function$
;
