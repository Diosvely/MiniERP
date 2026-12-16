-- =====================================================================
-- erp.cost_subactivity · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0113_standard_costing 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_subactivity(p_month uuid)
 RETURNS TABLE(center_id uuid, capacity numeric, activity numeric, fixed_cost numeric, variable_cost numeric, subactivity numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with act as (select a.center_id, sum(a.eu_conv) as a from erp.cost_activity(p_month) a group by a.center_id),
  fx as (
    select i.center_id, coalesce(sum(i.amount) filter (where i.behavior = 'fixed'), 0) as fixed,
           coalesce(sum(i.amount) filter (where i.behavior is distinct from 'fixed'), 0) as variable
    from erp.cost_month_inputs(p_month) i where i.month_id = p_month and i.concept <> 'material' group by i.center_id)
  select c.id, c.normal_capacity, coalesce(act.a, 0), coalesce(fx.fixed, 0), coalesce(fx.variable, 0),
         case when c.normal_capacity > 0 and coalesce(act.a, 0) < c.normal_capacity
              then round(coalesce(fx.fixed, 0) * (1 - coalesce(act.a, 0) / c.normal_capacity), 2) else 0 end
  from erp.cost_months m join erp.cost_centers c on c.company_id = m.company_id
  left join act on act.center_id = c.id left join fx on fx.center_id = c.id
  where m.id = p_month and c.kind in ('production', 'finished');
$function$
;
