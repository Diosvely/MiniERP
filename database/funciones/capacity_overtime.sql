-- =====================================================================
-- erp.capacity_overtime · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_overtime(c jsonb, k jsonb, p_reading text, p_less jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare p record; v_need numeric; v_all numeric := 0; v_done numeric := 0; v_cost numeric := 0; v_room numeric[]; v_share numeric[]; v_who jsonb[]; i int; v_people jsonb := '[]'; v_extra jsonb := '{}'; v_total numeric; v_pct numeric; v_pay numeric := 0;
begin
  for p in select x->>'post' as post, greatest((x->>p_reading)::numeric - (x->>'capacity')::numeric - coalesce((p_less->>(x->>'post'))::numeric, 0), 0) as missing from jsonb_array_elements(c->'posts') x loop
    v_need := ceil(round(p.missing, 2)); v_all := v_all + v_need; continue when v_need = 0;
    select array_agg(x order by x->>'name'), array_agg(greatest(least((k->>'overtime_cap')::numeric - (x->>'overtime')::numeric, (24 - (k->>'rest_hours')::numeric - (x->>'hours_day')::numeric) * (x->>'days')::int), 0) order by x->>'name')
      into v_who, v_room from jsonb_array_elements(c->'people') x where x->>'post' = p.post and (x->>'days')::int > 0;
    continue when v_who is null;
    v_share := erp.capacity_share(v_need, v_room); v_total := 0;
    for i in 1..cardinality(v_who) loop
      v_total := v_total + v_share[i]; v_pct := erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'overtime', extract(year from (c->>'month')::date)::int, (v_who[i]->>'at_ep')::numeric);
      v_pay := v_pay + v_share[i] * round((v_who[i]->>'hour_wage')::numeric * (k->>'overtime_pct')::numeric / 100, 2);
      v_cost := v_cost + v_share[i] * round((v_who[i]->>'hour_wage')::numeric * (k->>'overtime_pct')::numeric / 100, 2) * (1 + v_pct / 100);
      v_people := v_people || jsonb_build_object('name', v_who[i]->>'name', 'before', (v_who[i]->>'overtime')::numeric, 'hours', v_share[i], 'after', (v_who[i]->>'overtime')::numeric + v_share[i], 'room', v_room[i],
        'warning', case when (v_who[i]->>'overtime')::numeric + v_share[i] >= (k->>'overtime_cap')::numeric then 'cap' when (v_who[i]->>'overtime')::numeric + v_share[i] >= (k->>'overtime_warn')::numeric then 'near'
                        when v_share[i] >= v_room[i] and v_share[i] < v_need then 'rest' end);
    end loop;
    v_done := v_done + v_total; v_extra := v_extra || jsonb_build_object(p.post, v_total);
  end loop;
  return jsonb_build_object('hours', v_all, 'covered', v_done, 'fits', v_done >= v_all, 'pay', round(v_pay, 2), 'cost', round(v_cost, 2), 'people', v_people, 'extra', v_extra);
end $function$
;
