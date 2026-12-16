-- =====================================================================
-- erp.cost_payroll_summary · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_payroll_summary(p_month uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('source', case when erp.cost_has_payroll(p_month) then 'payroll' else 'parte' end,
    'centers', coalesce((select jsonb_agg(jsonb_build_object('center', c.code, 'hours', pl.hours, 'amount', pl.amount) order by c.sort, c.code)
                         from erp.cost_payroll_labour(p_month) pl join erp.cost_centers c on c.id = pl.center_id), '[]'),
    'unassigned', coalesce((select sum(pl.amount) from erp.cost_payroll_labour(p_month) pl where pl.center_id is null), 0),
    'indemnity', coalesce((select sum(pl.indemnity) from erp.cost_payroll_labour(p_month) pl), 0),
    'holidays', coalesce((select sum(pl.holidays) from erp.cost_payroll_labour(p_month) pl), 0),
    'ignored', coalesce((select sum(i.amount) from erp.cost_inputs i where i.month_id = p_month and i.concept = 'labour'
                         and erp.cost_has_payroll(p_month)), 0));
$function$
;
