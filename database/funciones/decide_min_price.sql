-- =====================================================================
-- erp.decide_min_price · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_min_price(p_company uuid, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v jsonb; c jsonb; v_lines jsonb; v_tot jsonb; v_min numeric; v_units numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Decision not available (or no permission)'; end if;
  v := erp.decide_params('min_price', p);
  v_units := erp.decide_num(v, 'units');
  c := erp.decide_order_costs(v);
  v_lines := c->'lines';
  v_tot := erp.decide_totals(v_lines);
  v_min := (c->>'relevant_cost')::numeric;
  return jsonb_build_object('kind', 'min_price', 'case', 'imprenta_tabaiba', 'params', v, 'case_params', erp.decide_case('min_price'),
    'lines', v_lines, 'totals', v_tot,
    'differential_cost', c->'differential_cost', 'opportunity', c->'opportunity', 'short_hours', c->'short_hours',
    'min_price', v_min, 'min_unit_price', case when v_units > 0 then round(v_min / v_units, 4) end,
    'full_cost', c->'full_cost',
    'result', -v_min,
    'recommendation', case when (c->>'short_hours')::numeric > 0 then 'min_busy' else 'min_free' end,
    'short_term_only', true, 'food_chain', false, 'entries', false);
end $function$
;
