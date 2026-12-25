-- =====================================================================
-- erp.recipe_line_variance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recipe_line_variance(p_units numeric, p_quantity numeric, p_price numeric, p_yield_pct numeric, p_real_qty numeric, p_real_price numeric)
 RETURNS TABLE(standard_qty numeric, standard numeric, real_cost numeric, quantity_variance numeric, price_variance numeric, total numeric)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select q.sq, q.s, q.r, q.v, q.r - q.s - q.v, q.r - q.s
  from (select p_units * p_quantity / (p_yield_pct / 100) as sq, round(p_units * erp.recipe_line_cost(p_quantity, p_price, p_yield_pct), 2) as s,
               round(p_real_qty * p_real_price, 2) as r, round((p_real_qty - p_units * p_quantity / (p_yield_pct / 100)) * p_price, 2) as v) q;
$function$
;
