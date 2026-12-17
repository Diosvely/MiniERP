-- =====================================================================
-- 0123 · v0.84.0 · COSTES X: decisiones a corto plazo (simuladores) (ADR 0095)
-- ---------------------------------------------------------------------
-- Diseño v0.84.0 (17-12-2026). La gestión que decide, no solo la que mide. Criterio de gestión sin norma contable
-- propia (Control, AF-113); sin asientos.
--   · Antes de decidir se separan tres costes: diferencial (cambia con la decisión), de oportunidad (el margen al que
--     renuncias; 0 si sobra capacidad) y hundido (ya gastado: no cuenta). Tampoco cuentan los fijos que no se evitan.
--   · Cinco funciones de SOLO LECTURA: reciben la empresa (solo para comprobar que se puede leer) y unos parámetros en
--     jsonb. Lo que no venga en los parámetros sale del caso (erp.decide_case): imprenta para el pedido especial y el
--     precio mínimo; salsas para el recurso escaso, cerrar una línea y hacer o comprar.
--       erp.decide_special_order · erp.decide_min_price · erp.decide_scarce_resource · erp.decide_drop_line ·
--       erp.decide_make_or_buy
--   · Todas devuelven lo mismo: las líneas en tres columnas (differential, opportunity, excluded con su motivo), los
--     totales, el resultado de la decisión (lo que se gana o se pierde) y la recomendación (un código; la frase vive en
--     es.js y en.js).
--   · Signo de cada línea: positivo = a favor de la decisión; negativo = en contra. Las líneas «no cuenta» llevan su
--     importe en positivo y no suman.
--   · Aviso de alimentos (AF-113): en la cadena alimentaria cada comprador debe pagar al anterior al menos su coste de
--     producción (art. 12 ter, Ley 12/2013). En las salsas no se simula vender por debajo del coste: el precio mínimo
--     solo está en la imprenta. Las salsas devuelven food_chain = true para que la pantalla lo diga.
--   · No crean asientos ni cambian el caso: son stable y no escriben en ninguna tabla.
-- Pruebas: fase 107. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Los datos del caso (los valores por defecto de cada simulador, §3 del diseño)
-- ---------------------------------------------------------------------
-- Imprenta (mayo, caso de la v0.82): 2.000 calendarios por 1.800 €; 600 € de material, 25 h de mano de obra a 15 €/h
-- (operarios en plantilla), 30 h de máquina con 5 €/h de indirectos variables y 15 €/h de fijos (la tasa de 20 €/h);
-- quedan 40 h de máquina libres (400 − 360). Hundido: 200 € de planchas de un diseño anulado.
-- Salsas (ficha 2026 y margen de la v0.75): margen por caja R 41,955 · V 42,43 · P 48,93; kg de verdura por caja en el
-- centro 01 R 1,25 · V 1,333333 · P 1,00; 0,16 h/kg; demanda máxima de junio R 420 · V 300 · P 150; 160 h del 01 en
-- junio (Luis se fue en la v0.79). Verde: 300 cajas, coste variable 19,57 €/caja, fijos evitables 2.400 €.
create or replace function erp.decide_case(p_kind text)
returns jsonb language sql immutable set search_path = erp, public as $$
  select case p_kind
    when 'special_order' then jsonb_build_object('case', 'imprenta_tabaiba', 'price', 1800, 'units', 2000,
      'material', 600, 'labour_hours', 25, 'labour_rate', 15, 'labour_avoidable', false,
      'machine_hours', 30, 'variable_overhead_rate', 5, 'fixed_overhead_rate', 15,
      'free_machine_hours', 40, 'displaced_margin_per_hour', 0, 'sunk', 0)
    when 'min_price' then jsonb_build_object('case', 'imprenta_tabaiba', 'units', 2000,
      'material', 600, 'labour_hours', 25, 'labour_rate', 15, 'labour_avoidable', false,
      'machine_hours', 30, 'variable_overhead_rate', 5, 'fixed_overhead_rate', 15,
      'free_machine_hours', 40, 'displaced_margin_per_hour', 0, 'sunk', 200)
    when 'scarce_resource' then jsonb_build_object('case', 'salsas_laurisilva', 'hours', 160, 'hours_per_kg', 0.16,
      'products', jsonb_build_array(
        jsonb_build_object('code', 'R', 'margin', 41.955, 'kg', 1.25, 'demand', 420),
        jsonb_build_object('code', 'V', 'margin', 42.43, 'kg', 1.333333, 'demand', 300),
        jsonb_build_object('code', 'P', 'margin', 48.93, 'kg', 1.00, 'demand', 150)))
    when 'drop_line' then jsonb_build_object('case', 'salsas_laurisilva', 'product', 'V', 'boxes', 300,
      'margin', 42.43, 'avoidable_fixed', 2400, 'freed_capacity_margin', 0)
    when 'make_or_buy' then jsonb_build_object('case', 'salsas_laurisilva', 'product', 'V', 'boxes', 300,
      'buy_price', 30, 'variable_cost', 19.57, 'avoidable_fixed', 2400, 'freed_capacity_margin', 0)
  end;
$$;
revoke all on function erp.decide_case(text) from public, anon;
grant execute on function erp.decide_case(text) to authenticated;

-- ---------------------------------------------------------------------
-- 2) Ayudas internas
-- ---------------------------------------------------------------------
-- Los parámetros de la decisión sobre los del caso (lo que llega sustituye; lo que no llega sale del caso)
create or replace function erp.decide_params(p_kind text, p jsonb)
returns jsonb language sql immutable set search_path = erp, public as $$
  select erp.decide_case(p_kind) || coalesce(case when jsonb_typeof(p) = 'object' then p end, '{}'::jsonb) - 'case';
$$;

-- Un número de los parámetros: vacío o negativo se rechaza con el nombre del parámetro
create or replace function erp.decide_num(p jsonb, p_key text)
returns numeric language plpgsql immutable set search_path = erp, public as $$
declare v numeric;
begin
  begin
    v := (p->>p_key)::numeric;
  exception when others then
    raise exception 'Decision parameter %: it must be a number', p_key;
  end;
  if v is null then raise exception 'Decision parameter %: it must be a number', p_key; end if;
  if v < 0 then raise exception 'Decision parameter %: it cannot be negative', p_key; end if;
  return v;
end $$;

-- Una línea de la tabla de tres columnas
create or replace function erp.decide_line(p_column text, p_key text, p_amount numeric, p_reason text default null, p_info jsonb default '{}')
returns jsonb language sql immutable set search_path = erp, public as $$
  select jsonb_build_object('column', p_column, 'key', p_key, 'amount', round(p_amount, 2), 'reason', p_reason) || coalesce(p_info, '{}');
$$;

-- Los totales de las tres columnas y el resultado (lo que cuenta: diferencial + oportunidad)
create or replace function erp.decide_totals(p_lines jsonb)
returns jsonb language sql immutable set search_path = erp, public as $$
  select jsonb_build_object(
    'differential', coalesce(sum((l->>'amount')::numeric) filter (where l->>'column' = 'differential'), 0),
    'opportunity',  coalesce(sum((l->>'amount')::numeric) filter (where l->>'column' = 'opportunity'), 0),
    'excluded',     coalesce(sum((l->>'amount')::numeric) filter (where l->>'column' = 'excluded'), 0),
    'result',       coalesce(sum((l->>'amount')::numeric) filter (where l->>'column' in ('differential', 'opportunity')), 0))
  from jsonb_array_elements(p_lines) l;
$$;

-- Los costes de un pedido de la imprenta (pedido especial y precio mínimo): material e indirectos variables son
-- diferenciales; la mano de obra solo si se evita (si no, sueldo fijo que se paga igual); los indirectos fijos no se
-- evitan; la oportunidad = horas de máquina que faltan × margen por hora de lo que se deja; el hundido no cuenta.
-- Devuelve las líneas de coste (en negativo: van contra aceptar) y el coste relevante y el completo.
create or replace function erp.decide_order_costs(p jsonb)
returns jsonb language plpgsql immutable set search_path = erp, public as $$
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
end $$;

revoke all on function erp.decide_params(text, jsonb), erp.decide_num(jsonb, text), erp.decide_line(text, text, numeric, text, jsonb),
  erp.decide_totals(jsonb), erp.decide_order_costs(jsonb) from public, anon;
grant execute on function erp.decide_params(text, jsonb), erp.decide_num(jsonb, text), erp.decide_line(text, text, numeric, text, jsonb),
  erp.decide_totals(jsonb), erp.decide_order_costs(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 3) Pedido especial (§3.1): ¿aceptar 2.000 calendarios por 1.800 €?
-- ---------------------------------------------------------------------
create or replace function erp.decide_special_order(p_company uuid, p jsonb default '{}')
returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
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
end $$;

-- ---------------------------------------------------------------------
-- 4) Precio mínimo (§3.2): coste diferencial + coste de oportunidad. Solo a corto plazo y con capacidad libre.
-- ---------------------------------------------------------------------
create or replace function erp.decide_min_price(p_company uuid, p jsonb default '{}')
returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
declare
  v jsonb; c jsonb; v_lines jsonb; v_tot jsonb; v_min numeric; v_units numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Decision not available (or no permission)'; end if;
  v := erp.decide_params('min_price', p);
  v_units := erp.decide_num(v, 'units');
  c := erp.decide_order_costs(v);
  v_lines := c->'lines';
  v_tot := erp.decide_totals(v_lines);
  v_min := (c->>'relevant_cost')::numeric;
  return jsonb_build_object('kind', 'min_price', 'case', 'imprenta_tabaiba', 'params', v, 'case_params', erp.decide_case('min_price'),
    'lines', v_lines, 'totals', v_tot,
    'differential_cost', c->'differential_cost', 'opportunity', c->'opportunity', 'short_hours', c->'short_hours',
    'min_price', v_min, 'min_unit_price', case when v_units > 0 then round(v_min / v_units, 4) end,
    'full_cost', c->'full_cost',
    'result', -v_min,
    'recommendation', case when (c->>'short_hours')::numeric > 0 then 'min_busy' else 'min_free' end,
    'short_term_only', true, 'food_chain', false, 'entries', false);
end $$;

-- ---------------------------------------------------------------------
-- 5) Recurso escaso (§3.3): con pocas horas del centro 01, ¿qué se produce?
-- ---------------------------------------------------------------------
-- Ordena por margen por hora del recurso escaso y asigna cajas enteras hasta agotarlo, sin pasar la demanda máxima.
-- Al lado, la asignación por margen por caja (AF-78), para ver la diferencia. Un solo recurso escaso: con varios a la
-- vez haría falta programación lineal (fuera de esta versión).
create or replace function erp.decide_scarce_plan(p_products jsonb, p_hours numeric, p_order text)
returns jsonb language plpgsql immutable set search_path = erp, public as $$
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
end $$;
revoke all on function erp.decide_scarce_plan(jsonb, numeric, text) from public, anon;
grant execute on function erp.decide_scarce_plan(jsonb, numeric, text) to authenticated;

create or replace function erp.decide_scarce_resource(p_company uuid, p jsonb default '{}')
returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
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
end $$;

-- ---------------------------------------------------------------------
-- 6) Cerrar una línea (§3.4): ¿cerrar el mojo verde?
-- ---------------------------------------------------------------------
create or replace function erp.decide_drop_line(p_company uuid, p jsonb default '{}')
returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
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
end $$;

-- ---------------------------------------------------------------------
-- 7) Hacer o comprar (§3.5): ¿comprar el mojo verde hecho?
-- ---------------------------------------------------------------------
create or replace function erp.decide_make_or_buy(p_company uuid, p jsonb default '{}')
returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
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
end $$;

revoke all on function erp.decide_special_order(uuid, jsonb), erp.decide_min_price(uuid, jsonb), erp.decide_scarce_resource(uuid, jsonb),
  erp.decide_drop_line(uuid, jsonb), erp.decide_make_or_buy(uuid, jsonb) from public, anon;
grant execute on function erp.decide_special_order(uuid, jsonb), erp.decide_min_price(uuid, jsonb), erp.decide_scarce_resource(uuid, jsonb),
  erp.decide_drop_line(uuid, jsonb), erp.decide_make_or_buy(uuid, jsonb) to authenticated;
