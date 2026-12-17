-- =====================================================================
-- erp.decide_make_or_buy · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_make_or_buy(p_company uuid, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v jsonb; v_boxes numeric; v_price numeric; v_var numeric; v_fixed numeric; v_freed numeric; v_lines jsonb := '[]'; v_tot jsonb; v_res numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Decision not available (or no permission)'; end if;
  v := erp.decide_params('make_or_buy', p);
  v_boxes := erp.decide_num(v, 'boxes');
  v_price := erp.decide_num(v, 'buy_price');
  v_var := erp.decide_num(v, 'variable_cost');
  v_fixed := erp.decide_num(v, 'avoidable_fixed');
  v_freed := erp.decide_num(v, 'freed_capacity_margin');
  v_lines := v_lines || erp.decide_line('differential', 'purchase', -v_boxes * v_price, null, jsonb_build_object('boxes', v_boxes, 'price', v_price));
  v_lines := v_lines || erp.decide_line('differential', 'avoided_variable', v_boxes * v_var, null, jsonb_build_object('boxes', v_boxes, 'cost', v_var));
  v_lines := v_lines || erp.decide_line('differential', 'avoided_fixed', v_fixed);
  v_lines := v_lines || erp.decide_line('opportunity', 'freed_capacity', v_freed, case when v_freed = 0 then 'no_extra_demand' else 'freed_capacity' end);
  v_lines := v_lines || erp.decide_line('excluded', 'common_fixed', 0, 'common_fixed_stay');
  v_tot := erp.decide_totals(v_lines);
  v_res := (v_tot->>'result')::numeric;
  return jsonb_build_object('kind', 'make_or_buy', 'case', 'salsas_laurisilva', 'params', v, 'case_params', erp.decide_case('make_or_buy'),
    'lines', v_lines, 'totals', v_tot, 'result', v_res,
    'purchase', round(v_boxes * v_price, 2), 'avoided', round(v_boxes * v_var + v_fixed, 2),
    'recommendation', case when v_res > 0 then 'buy' when v_res = 0 then 'indifferent' else 'make' end,
    'food_chain', true, 'entries', false);
end $function$
;
