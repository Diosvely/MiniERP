-- =====================================================================
-- erp.decide_scarce_plan · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_scarce_plan(p_products jsonb, p_hours numeric, p_order text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare
  x jsonb; v_left numeric := p_hours; v_boxes numeric; v_hpb numeric; v_alloc jsonb := '{}'; v_order jsonb := '[]';
  v_margin numeric := 0; v_used numeric := 0;
begin
  for x in select e from jsonb_array_elements(p_products) e
           order by case when p_order = 'hour' then (e->>'margin_per_hour_raw')::numeric else (e->>'margin')::numeric end desc, e->>'code' loop
    v_hpb := (x->>'hours_per_box_raw')::numeric;
    if v_hpb > 0 then
      v_boxes := least((x->>'demand')::numeric, floor(v_left / v_hpb));
    else
      v_boxes := (x->>'demand')::numeric;
    end if;
    v_boxes := greatest(v_boxes, 0);
    v_left := v_left - v_boxes * v_hpb;
    v_used := v_used + v_boxes * v_hpb;
    v_margin := v_margin + v_boxes * (x->>'margin')::numeric;
    v_alloc := v_alloc || jsonb_build_object(x->>'code', v_boxes);
    v_order := v_order || to_jsonb(x->>'code');
  end loop;
  return jsonb_build_object('order', v_order, 'boxes', v_alloc, 'hours', round(v_used, 2), 'margin', round(v_margin, 2));
end $function$
;
