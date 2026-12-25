-- =====================================================================
-- erp.recipe_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recipe_cost(p_recipe uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select round(sum(erp.recipe_line_cost(l.quantity, l.standard_price, l.yield_pct)), 2)
  from erp.recipe_lines l where l.recipe_id = p_recipe and erp.can_read(l.company_id);
$function$
;
