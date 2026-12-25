-- =====================================================================
-- erp.accept_order · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.accept_order(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_price numeric; v_units numeric; v_var numeric := 0; v_costs jsonb := '[]'; x jsonb; n numeric; v_nights numeric; v_cap numeric; v_pct numeric; v_free numeric; v_per numeric; v_disp numeric; v_full numeric; v_month jsonb; d date; s jsonb; k jsonb; c record;
  r erp.recipes; v_day numeric; v_parts jsonb;
begin
  if v_company is null or not erp.can_read(v_company) then raise exception 'Decision not available (or no permission)'; end if;
  p := jsonb_strip_nulls(p);
  v_price := erp.decide_num(p, 'price');
  if p ? 'rooms' then v_nights := erp.decide_num(p, 'nights'); v_units := erp.decide_num(p, 'rooms') * v_nights; else v_units := erp.decide_num(p, 'units'); end if;
  if v_units <= 0 then raise exception 'Write how many units they ask for'; end if;
  for x in select y from jsonb_array_elements(case when jsonb_typeof(p->'variable_costs') = 'array' then p->'variable_costs' else '[]' end) y loop
    n := erp.decide_num(x, 'amount'); v_var := v_var + n; v_costs := v_costs || jsonb_build_array(x || jsonb_build_object('amount', n));
  end loop;
  if p ? 'recipe' then
    select * into r from erp.recipes where company_id = v_company and code = p->>'recipe';
    if not found then raise exception 'Choose a recipe of this company'; end if;
    n := round(erp.recipe_cost(r.id) * r.people_per_unit, 2); v_var := v_var + n;
    v_costs := v_costs || jsonb_build_array(jsonb_build_object('key', 'recipe', 'name', r.name, 'name_en', r.name_en, 'amount', n));
  end if;
  v_per := case when p ? 'capacity_per_unit' then erp.decide_num(p, 'capacity_per_unit') else 1 end;
  if p ? 'check_in' then
    d := (p->>'check_in')::date;
    s := erp.stay_nights(v_company, extract(year from d)::int, extract(month from d)::int);
    if s->>'rooms' is not null then
      k := erp.hotel_kpis(v_company, extract(year from d)::int, extract(month from d)::int);
      v_day := (s->>'rooms')::numeric;
      v_month := jsonb_build_object('month', date_trunc('month', d)::date, 'available', s->'available', 'occupied', s->'occupied', 'free', (s->>'available')::numeric - (s->>'occupied')::numeric,
        'pct', round(100 * (s->>'occupied')::numeric / nullif((s->>'available')::numeric, 0), 2));
      select jsonb_build_object('cpor', y->'parts'->'cpor', 'undistributed', y->'parts'->'undistributed_room'), (y->>'value')::numeric into v_parts, v_full from jsonb_array_elements(k->'kpis') y where y->>'code' = 'full_room_cost';
    end if;
  end if;
  if p ? 'capacity_day' then v_day := erp.decide_num(p, 'capacity_day'); end if;
  if p ? 'free_capacity' then v_free := erp.decide_num(p, 'free_capacity');
  else
    v_cap := case when p ? 'capacity' then erp.decide_num(p, 'capacity') else v_day * v_nights end;
    v_pct := case when p ? 'expected_pct' then erp.decide_num(p, 'expected_pct') else (v_month->>'pct')::numeric end;
    if v_pct > 100 then raise exception 'The expected occupancy goes from 0 to 100 %%'; end if;
    v_free := round(v_cap * (1 - v_pct / 100), 3);
  end if;
  v_disp := case when p ? 'displaced_margin' then erp.decide_num(p, 'displaced_margin') when p ? 'displaced_price' then greatest(erp.decide_num(p, 'displaced_price') - v_var, 0) else 0 end;
  if p ? 'full_cost' then v_full := erp.decide_num(p, 'full_cost'); v_parts := null; end if;
  select * into c from erp.accept_order_calc(v_units, v_price, v_var, v_per, v_free, v_disp);
  return jsonb_build_object('units', v_units, 'price', v_price, 'income', round(v_units * v_price, 2), 'variable_cost', v_var, 'variable_costs', v_costs, 'unit_margin', c.unit_margin, 'margin', c.margin,
    'capacity', v_cap, 'expected_pct', v_pct, 'free', v_free, 'needed', c.needed, 'displaces', c.displaced > 0, 'displaced', c.displaced, 'displaced_margin', v_disp, 'displaced_cost', c.displaced_cost, 'holds', c.holds,
    'net', c.net, 'min_price', round(c.min_price, 2), 'full_cost', v_full, 'full_cost_parts', v_parts, 'full_cost_gap', round(v_price - v_full, 2), 'month', v_month, 'recommendation', c.recommendation, 'entries', false);
end $function$
;
