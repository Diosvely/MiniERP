-- =====================================================================
-- erp.cost_has_payroll · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_has_payroll(p_month uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select exists (select 1 from erp.cost_months m join erp.payroll_runs r on r.company_id = m.company_id and r.status = 'posted'
                 and r.period between make_date(m.year, m.month, 1) and (make_date(m.year, m.month, 1) + interval '1 month - 1 day')::date
                 where m.id = p_month);
$function$
;
