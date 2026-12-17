-- =====================================================================
-- erp.decide_scarce_resource · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0123_short_term_decisions   →   la vigente es la de 0123_short_term_decisions
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_scarce_resource(p_company uuid, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v jsonb; v_hours numeric; v_hkg numeric; x jsonb; n int := 0; v_products jsonb := '[]'; v_codes text[] := '{}';
  v_code text; v_margin numeric; v_kg numeric; v_demand numeric; v_hpb numeric;
  by_hour jsonb; by_box jsonb; v_lines jsonb := '[]'; v_tot jsonb; v_diff numeric; d numeric; v_rec text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Decision not available (or no permission)'; end if;
  v := erp.decide_params('scarce_resource', p);
  v_hours := erp.decide_num(v, 'hours');
  v_hkg := erp.decide_num(v, 'hours_per_kg');
  if coalesce(jsonb_typeof(v->'products'), '') <> 'array' or jsonb_array_length(v->'products') = 0 then raise exception 'Decision parameter products: give at least one product'; end if;
  for x in select * from jsonb_array_elements(v->'products') loop
    n := n + 1;
    v_code := upper(btrim(coalesce(x->>'code', '')));
    if v_code !~ '^[0-9A-Z_-]{1,12}$' then raise exception 'Decision parameter products: product % needs a short code', n; end if;
    if v_code = any (v_codes) then raise exception 'Decision parameter products: the code % is repeated', v_code; end if;
    v_codes := v_codes || v_code;
    v_margin := erp.decide_num(x, 'margin');
    v_kg := erp.decide_num(x, 'kg');
    v_demand := floor(erp.decide_num(x, 'demand'));
    v_hpb := v_kg * v_hkg;
    v_products := v_products || jsonb_build_object('code', v_code, 'margin', v_margin, 'kg', v_kg, 'demand', v_demand,
      'hours_per_box_raw', v_hpb, 'hours_per_box', round(v_hpb, 4),
      'margin_per_hour_raw', case when v_hpb > 0 then v_margin / v_hpb else 1e12 end,
      'margin_per_hour', case when v_hpb > 0 then round(v_margin / v_hpb, 2) end);
  end loop;
  by_hour := erp.decide_scarce_plan(v_products, v_hours, 'hour');
  by_box := erp.decide_scarce_plan(v_products, v_hours, 'box');

  -- Pasar del orden por caja al orden por hora: lo que se gana (diferencial) y el margen al que se renuncia (oportunidad)
  for x in select * from jsonb_array_elements(v_products) loop
    v_code := x->>'code';
    d := (by_hour#>>array['boxes', v_code])::numeric - (by_box#>>array['boxes', v_code])::numeric;
    if d > 0 then
      v_lines := v_lines || erp.decide_line('differential', 'more_boxes', d * (x->>'margin')::numeric, null,
        jsonb_build_object('product', v_code, 'boxes', d, 'margin', (x->>'margin')::numeric));
    elsif d < 0 then
      v_lines := v_lines || erp.decide_line('opportunity', 'fewer_boxes', d * (x->>'margin')::numeric, 'margin_given_up',
        jsonb_build_object('product', v_code, 'boxes', -d, 'margin', (x->>'margin')::numeric));
    end if;
  end loop;
  v_lines := v_lines || erp.decide_line('excluded', 'plant_fixed', 0, 'same_in_both_plans');
  v_tot := erp.decide_totals(v_lines);
  v_diff := round((by_hour->>'margin')::numeric - (by_box->>'margin')::numeric, 2);
  v_rec := case when v_diff > 0 then 'by_hour' else 'same' end;
  return jsonb_build_object('kind', 'scarce_resource', 'case', 'salsas_laurisilva', 'params', v, 'case_params', erp.decide_case('scarce_resource'),
    'products', (select jsonb_agg(e - 'hours_per_box_raw' - 'margin_per_hour_raw' order by (e->>'margin_per_hour_raw')::numeric desc, e->>'code')
                 from jsonb_array_elements(v_products) e),
    'by_hour', by_hour, 'by_box', by_box, 'difference', v_diff,
    'lines', v_lines, 'totals', v_tot, 'result', v_diff,
    'recommendation', v_rec, 'limit_note', 'one_scarce_resource',
    'food_chain', true, 'entries', false);
end $function$
;
