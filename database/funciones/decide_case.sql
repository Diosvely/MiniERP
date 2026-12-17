-- =====================================================================
-- erp.decide_case · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_case(p_kind text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case p_kind
    when 'special_order' then jsonb_build_object('case', 'imprenta_tabaiba', 'price', 1800, 'units', 2000,
      'material', 600, 'labour_hours', 25, 'labour_rate', 15, 'labour_avoidable', false,
      'machine_hours', 30, 'variable_overhead_rate', 5, 'fixed_overhead_rate', 15,
      'free_machine_hours', 40, 'displaced_margin_per_hour', 0, 'sunk', 0)
    when 'min_price' then jsonb_build_object('case', 'imprenta_tabaiba', 'units', 2000,
      'material', 600, 'labour_hours', 25, 'labour_rate', 15, 'labour_avoidable', false,
      'machine_hours', 30, 'variable_overhead_rate', 5, 'fixed_overhead_rate', 15,
      'free_machine_hours', 40, 'displaced_margin_per_hour', 0, 'sunk', 200)
    when 'scarce_resource' then jsonb_build_object('case', 'salsas_laurisilva', 'hours', 160, 'hours_per_kg', 0.16,
      'products', jsonb_build_array(
        jsonb_build_object('code', 'R', 'margin', 41.955, 'kg', 1.25, 'demand', 420),
        jsonb_build_object('code', 'V', 'margin', 42.43, 'kg', 1.333333, 'demand', 300),
        jsonb_build_object('code', 'P', 'margin', 48.93, 'kg', 1.00, 'demand', 150)))
    when 'drop_line' then jsonb_build_object('case', 'salsas_laurisilva', 'product', 'V', 'boxes', 300,
      'margin', 42.43, 'avoidable_fixed', 2400, 'freed_capacity_margin', 0)
    when 'make_or_buy' then jsonb_build_object('case', 'salsas_laurisilva', 'product', 'V', 'boxes', 300,
      'buy_price', 30, 'variable_cost', 19.57, 'avoidable_fixed', 2400, 'freed_capacity_margin', 0)
  end;
$function$
;
