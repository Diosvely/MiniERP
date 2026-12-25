-- =====================================================================
-- erp.accept_order_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.accept_order_calc(p_units numeric, p_price numeric, p_variable numeric, p_capacity_per_unit numeric, p_free numeric, p_displaced_margin numeric)
 RETURNS TABLE(unit_margin numeric, margin numeric, needed numeric, displaced numeric, displaced_cost numeric, net numeric, min_price numeric, holds numeric, recommendation text)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select q.um, q.m, q.need, q.d, q.dc, q.m - q.dc, round(p_variable + q.dc / nullif(p_units, 0), 4),
         case when p_displaced_margin > 0 and q.m > 0 then floor(q.m / p_displaced_margin) end,
         case when q.m - q.dc > 0 then 'accept' when q.m - q.dc = 0 then 'indifferent' else 'reject' end
  from (select b.*, round(b.d * p_displaced_margin, 2) as dc
        from (select p_price - p_variable as um, round(p_units * (p_price - p_variable), 2) as m, p_units * p_capacity_per_unit as need,
                     coalesce(greatest(p_units * p_capacity_per_unit - greatest(p_free, 0), 0), 0) as d) b) q;
$function$
;
