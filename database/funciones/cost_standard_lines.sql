-- =====================================================================
-- erp.cost_standard_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0113_standard_costing   →   la vigente es la de 0113_standard_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_standard_lines(p_company uuid, p_year integer)
 RETURNS TABLE(product_id uuid, center_id uuid, kind text, concept text, unit text, norm numeric, price numeric, amount numeric, sort integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select s.product_id, s.center_id, s.kind, s.concept, coalesce(s.unit, c.out_unit), s.norm,
         case when s.kind = 'material' then s.std_price
              else round(r.fixed_cost / nullif(c.normal_capacity, 0) + r.variable_rate, 6) end,
         round(s.norm * case when s.kind = 'material' then s.std_price
                             else round(r.fixed_cost / nullif(c.normal_capacity, 0) + r.variable_rate, 6) end, 6),
         s.sort
  from erp.cost_standards s join erp.cost_centers c on c.id = s.center_id
  left join erp.cost_standard_rates r on r.company_id = s.company_id and r.year = s.year and r.center_id = s.center_id
  where s.company_id = p_company and s.year = p_year;
$function$
;
