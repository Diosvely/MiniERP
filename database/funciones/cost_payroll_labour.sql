-- =====================================================================
-- erp.cost_payroll_labour · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_payroll_labour(p_month uuid)
 RETURNS TABLE(center_id uuid, hours numeric, amount numeric, indemnity numeric, holidays numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select x.center_id, sum(x.hours), sum(x.amount), sum(x.indemnity), sum(x.holidays)
  from erp.cost_months m
  join erp.payroll_runs r on r.company_id = m.company_id and r.status = 'posted'
   and r.period between make_date(m.year, m.month, 1) and (make_date(m.year, m.month, 1) + interval '1 month - 1 day')::date
  cross join lateral erp.payroll_center_cost(r.id) x
  where m.id = p_month
  group by x.center_id;
$function$
;
