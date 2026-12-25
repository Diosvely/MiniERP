-- =====================================================================
-- erp.recipe_line_cost · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recipe_line_cost(p_quantity numeric, p_price numeric, p_yield_pct numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select p_quantity * p_price / (p_yield_pct / 100);
$function$
;
