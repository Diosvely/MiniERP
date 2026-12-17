-- =====================================================================
-- erp.decide_drop_line · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_drop_line(p_company uuid, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v jsonb; v_boxes numeric; v_margin numeric; v_fixed numeric; v_freed numeric; v_lines jsonb := '[]'; v_tot jsonb; v_res numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Decision not available (or no permission)'; end if;
  v := erp.decide_params('drop_line', p);
  v_boxes := erp.decide_num(v, 'boxes');
  v_margin := erp.decide_num(v, 'margin');
  v_fixed := erp.decide_num(v, 'avoidable_fixed');
  v_freed := erp.decide_num(v, 'freed_capacity_margin');
  v_lines := v_lines || erp.decide_line('differential', 'lost_margin', -v_boxes * v_margin, null,
    jsonb_build_object('product', v->>'product', 'boxes', v_boxes, 'margin', v_margin));
  v_lines := v_lines || erp.decide_line('differential', 'avoided_fixed', v_fixed);
  v_lines := v_lines || erp.decide_line('opportunity', 'freed_capacity', v_freed, case when v_freed = 0 then 'no_extra_demand' else 'freed_capacity' end);
  v_lines := v_lines || erp.decide_line('excluded', 'common_fixed', 0, 'common_fixed_stay');
  v_tot := erp.decide_totals(v_lines);
  v_res := (v_tot->>'result')::numeric;
  return jsonb_build_object('kind', 'drop_line', 'case', 'salsas_laurisilva', 'params', v, 'case_params', erp.decide_case('drop_line'),
    'lines', v_lines, 'totals', v_tot, 'result', v_res,
    'contribution', round(v_boxes * v_margin, 2),
    'recommendation', case when v_res > 0 then 'drop' when v_res = 0 then 'indifferent' else 'keep' end,
    'food_chain', true, 'entries', false);
end $function$
;
