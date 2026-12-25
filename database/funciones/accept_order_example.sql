-- =====================================================================
-- erp.accept_order_example · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.accept_order_example()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('units', c->'units', 'price', (c->>'price')::numeric / (c->>'units')::numeric,
    'variable_costs', jsonb_build_array(jsonb_build_object('key', 'materials', 'amount', (c->>'material')::numeric / (c->>'units')::numeric),
      jsonb_build_object('key', 'energy', 'amount', (c->>'machine_hours')::numeric * (c->>'variable_overhead_rate')::numeric / (c->>'units')::numeric)),
    'capacity_per_unit', (c->>'machine_hours')::numeric / (c->>'units')::numeric, 'free_capacity', c->'free_machine_hours', 'displaced_margin', c->'displaced_margin_per_hour',
    'full_cost', ((c->>'material')::numeric + (c->>'labour_hours')::numeric * (c->>'labour_rate')::numeric + (c->>'machine_hours')::numeric * ((c->>'variable_overhead_rate')::numeric + (c->>'fixed_overhead_rate')::numeric)) / (c->>'units')::numeric)
  from (select erp.decide_case('special_order') as c) q;
$function$
;
