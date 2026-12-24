-- =====================================================================
-- erp.payroll_rates_year · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.payroll_rates_year(p_company uuid, p_year integer, p_kind text)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when case p_kind when 'irpf' then exists (select 1 from erp.irpf_params where year = p_year) else exists (select 1 from erp.ss_limits where year = p_year) end then p_year
              else coalesce((select a.rates_year from erp.labor_agreements a where a.company_id = p_company and a.year = p_year and erp.can_read(p_company)), p_year) end;
$function$
;
