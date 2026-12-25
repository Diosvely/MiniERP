-- =====================================================================
-- erp.recipe_units · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recipe_units(p_recipe uuid, p_month date)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((select m.units from erp.recipe_months m where m.recipe_id = r.id and m.month = p_month),
    (select nullif(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, p_month, (p_month + interval '1 month')::date - 1)), 0) * r.people_per_unit
     from erp.stays s where s.bundle_id = r.bundle_id and s.status not in ('no_show', 'cancelled')))
  from erp.recipes r where r.id = p_recipe;
$function$
;
