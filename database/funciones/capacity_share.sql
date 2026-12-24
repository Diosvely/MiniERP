-- =====================================================================
-- erp.capacity_share · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_share(p_hours numeric, p_room numeric[])
 RETURNS numeric[]
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v numeric[] := array_fill(0::numeric, array[coalesce(cardinality(p_room), 0)]); v_left numeric := greatest(coalesce(p_hours, 0), 0); v_n int; v_part numeric; i int; v_add numeric;
begin
  loop
    select count(*) into v_n from generate_subscripts(p_room, 1) g where p_room[g] - v[g] > 0;
    exit when v_n = 0 or v_left <= 0;
    v_part := greatest(ceil(100 * v_left / v_n) / 100, 0.01);
    for i in 1..cardinality(p_room) loop
      v_add := least(v_part, p_room[i] - v[i], v_left);
      if v_add > 0 then v[i] := v[i] + v_add; v_left := v_left - v_add; end if;
    end loop;
  end loop;
  return v;
end $function$
;
