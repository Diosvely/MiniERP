-- =====================================================================
-- erp.capacity_loss · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_loss(c jsonb, p_reading text, p_extra jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v_ratio numeric; v_left numeric; v_lost numeric; v_rest numeric; v_amount numeric := 0; v_items jsonb := '[]'; r record; v_take numeric;
begin
  if c->>'engine' = 'factory' then
    -- manda el puesto que menos da: una caja necesita pasar por todos
    select least(min(((x->>'capacity')::numeric + coalesce((p_extra->>(x->>'post'))::numeric, 0)) / nullif((x->>p_reading)::numeric, 0)), 1) into v_ratio from jsonb_array_elements(c->'posts') x;
    select coalesce(sum((x->>'left')::numeric), 0) into v_left from jsonb_array_elements(c->'items') x;
    v_lost := v_left - floor(round(v_left * coalesce(v_ratio, 1), 6)); v_rest := v_lost;
    for r in select x from jsonb_array_elements(c->'items') with ordinality q(x, o) order by o loop
      v_take := least(v_rest, (r.x->>'left')::numeric); continue when v_take <= 0;
      v_rest := v_rest - v_take; v_amount := v_amount + v_take * (r.x->>'margin')::numeric;
      v_items := v_items || jsonb_build_object('label', r.x->>'label', 'label_en', r.x->>'label_en', 'units', v_take, 'margin', (r.x->>'margin')::numeric);
    end loop;
  else
    select coalesce(sum(q.lost), 0), coalesce(sum(q.lost * q.margin), 0), coalesce(jsonb_agg(jsonb_build_object('label', q.label, 'label_en', q.label_en, 'units', q.lost, 'margin', q.margin) order by q.o) filter (where q.lost > 0), '[]')
      into v_lost, v_amount, v_items
    from (select o, x->>'label' as label, x->>'label_en' as label_en, (x->>'margin')::numeric as margin,
                 round((x->>'left')::numeric * (1 - least(((x->>'capacity')::numeric + coalesce((p_extra->>(x->>'post'))::numeric, 0)) / nullif((x->>p_reading)::numeric, 0), 1)), 2) as lost
          from jsonb_array_elements(c->'posts') with ordinality z(x, o)) q;
  end if;
  return jsonb_build_object('units', v_lost, 'amount', round(v_amount, 2), 'items', v_items);
end $function$
;
