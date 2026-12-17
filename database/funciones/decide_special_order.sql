-- =====================================================================
-- erp.decide_special_order · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_special_order(p_company uuid, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v jsonb; c jsonb; v_price numeric; v_lines jsonb; v_tot jsonb; v_full_gain numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Decision not available (or no permission)'; end if;
  v := erp.decide_params('special_order', p);
  v_price := erp.decide_num(v, 'price');
  c := erp.decide_order_costs(v);
  v_lines := jsonb_build_array(erp.decide_line('differential', 'revenue', v_price)) || (c->'lines');
  v_tot := erp.decide_totals(v_lines);
  v_full_gain := v_price - (c->>'full_cost')::numeric;
  return jsonb_build_object('kind', 'special_order', 'case', 'imprenta_tabaiba', 'params', v, 'case_params', erp.decide_case('special_order'),
    'lines', v_lines, 'totals', v_tot,
    'relevant_cost', c->'relevant_cost', 'opportunity', c->'opportunity', 'short_hours', c->'short_hours',
    'full_cost', c->'full_cost', 'full_cost_gain', v_full_gain,
    'result', v_tot->'result',
    'recommendation', case when (v_tot->>'result')::numeric > 0 then 'accept' when (v_tot->>'result')::numeric = 0 then 'indifferent' else 'reject' end,
    'food_chain', false, 'entries', false);
end $function$
;
