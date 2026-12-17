-- =====================================================================
-- erp.decide_order_costs · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_order_costs(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_material numeric := erp.decide_num(p, 'material');
  v_lh numeric := erp.decide_num(p, 'labour_hours');
  v_lr numeric := erp.decide_num(p, 'labour_rate');
  v_mh numeric := erp.decide_num(p, 'machine_hours');
  v_vr numeric := erp.decide_num(p, 'variable_overhead_rate');
  v_fr numeric := erp.decide_num(p, 'fixed_overhead_rate');
  v_free numeric := erp.decide_num(p, 'free_machine_hours');
  v_disp numeric := erp.decide_num(p, 'displaced_margin_per_hour');
  v_sunk numeric := erp.decide_num(p, 'sunk');
  v_avoid boolean := coalesce((p->>'labour_avoidable')::boolean, false);
  v_labour numeric; v_var numeric; v_fixed numeric; v_short numeric; v_opp numeric; v_lines jsonb := '[]';
begin
  v_labour := round(v_lh * v_lr, 2);
  v_var := round(v_mh * v_vr, 2);
  v_fixed := round(v_mh * v_fr, 2);
  v_short := greatest(v_mh - v_free, 0);
  v_opp := round(v_short * v_disp, 2);
  v_lines := v_lines || erp.decide_line('differential', 'material', -v_material);
  v_lines := v_lines || erp.decide_line('differential', 'variable_overhead', -v_var, null,
    jsonb_build_object('hours', v_mh, 'rate', v_vr));
  if v_avoid then
    v_lines := v_lines || erp.decide_line('differential', 'labour', -v_labour, null, jsonb_build_object('hours', v_lh, 'rate', v_lr));
  else
    v_lines := v_lines || erp.decide_line('excluded', 'labour', v_labour, 'fixed_salary', jsonb_build_object('hours', v_lh, 'rate', v_lr));
  end if;
  v_lines := v_lines || erp.decide_line('excluded', 'fixed_overhead', v_fixed, 'fixed_not_avoided', jsonb_build_object('hours', v_mh, 'rate', v_fr));
  v_lines := v_lines || erp.decide_line('opportunity', 'displaced', -v_opp, case when v_short = 0 then 'free_capacity' else 'displaced_margin' end,
    jsonb_build_object('hours', v_short, 'rate', v_disp));
  if v_sunk > 0 then
    v_lines := v_lines || erp.decide_line('excluded', 'sunk', v_sunk, 'sunk');
  end if;
  return jsonb_build_object('lines', v_lines,
    'relevant_cost', v_material + v_var + case when v_avoid then v_labour else 0 end + v_opp,
    'differential_cost', v_material + v_var + case when v_avoid then v_labour else 0 end,
    'opportunity', v_opp, 'short_hours', v_short,
    'full_cost', v_material + v_labour + v_var + v_fixed);
end $function$
;
