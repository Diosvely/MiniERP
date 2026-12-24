-- =====================================================================
-- erp.flash_case_plan · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_case_plan(p_case text)
 RETURNS TABLE(engine text, assumptions jsonb, daily jsonb)
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare h jsonb := erp.budget_case_assumptions(p_case); k jsonb; n jsonb; m int; i int; a jsonb := '[]'; f jsonb := '[]'; o jsonb := '[]'; v_rooms numeric; v_fb numeric; v_total numeric; v_orders numeric; v_back numeric; v_ret numeric; wp int; mp int;
begin
  if h is null then return; end if;
  -- los costes fijos de 2026, sin la subida de 2027
  h := h || jsonb_build_object('fixed', (select jsonb_agg(x.v || '{"growth": 0}' order by x.n) from jsonb_array_elements(h->'fixed') with ordinality x(v, n)));
  if p_case = 'tajinaste_rojo' then
    k := erp.retail_case_data(); engine := 'retail';
    for i in 0..4 loop
      select jsonb_agg(round((k->'sales'->>i)::numeric * x.v::numeric, 2) order by x.n) into a from jsonb_array_elements_text(k->'index') with ordinality x(v, n);
      f := f || jsonb_build_object('code', k->'code'->>i, 'sales', a, 'shrinkage', round(100 * ((k->'known'->>i)::numeric + (k->'unknown'->>i)::numeric) / (k->'sales'->>i)::numeric, 6));
    end loop;
    -- 400 tiques al día, con el mismo índice que la venta, y dos días cerrado al año
    select jsonb_agg(round(400 * x.v::numeric) * (extract(day from make_date(2026, x.n::int, 1) + interval '1 month - 1 day') - case when x.n in (1, 12) then 1 else 0 end) order by x.n) into o from jsonb_array_elements_text(k->'index') with ordinality x(v, n);
    assumptions := h || jsonb_build_object('growth', 0, 'families', f); daily := jsonb_build_object('tickets', o);
  elsif p_case = 'malpais_cosmetica' then
    k := erp.online_case_data(); engine := 'online'; v_back := ((k->'returns'->>'WEB')::numeric + (k->'returns'->>'MKT')::numeric) / (k->>'price')::numeric;
    for m in 1..12 loop
      wp := case when m = (k->>'peak_month')::int then (k->>'web_peak')::int else 1 end; mp := case when m = (k->>'peak_month')::int then (k->>'mkt_peak')::int else 1 end;
      v_orders := (k->>'web')::numeric * wp + (k->>'mkt')::numeric * mp; v_total := (k->>'web_canary')::numeric * wp + (k->>'mkt_canary')::numeric * mp;
      -- el envío por pedido: los de Canarias, los de fuera con su aduana y la vuelta de lo devuelto el mes anterior
      a := a || to_jsonb(round((v_total * (k->>'ship_canary')::numeric + (v_orders - v_total) * ((k->>'ship_out')::numeric + (k->>'customs')::numeric) + v_back * (k->>'ship_out')::numeric) / v_orders, 6));
      f := f || to_jsonb((k->>'web')::numeric * wp); o := o || to_jsonb((k->>'mkt')::numeric * mp);
      v_back := (k->>'web')::numeric * wp * (k->>'web_rate')::numeric / 100 + (k->>'mkt')::numeric * mp * (k->>'mkt_rate')::numeric / 100;
    end loop;
    assumptions := h || jsonb_build_object('ship_cost', a, 'channels', jsonb_build_array((h->'channels'->0) || jsonb_build_object('growth', 0, 'orders', f), (h->'channels'->1) || jsonb_build_object('growth', 0, 'orders', o)));
    daily := '{}';
  elsif p_case = 'cardon_azul' then
    k := erp.hotel_case_data(); engine := 'hotel';
    for m in 1..12 loop
      n := erp.hotel_case_nights(2026, m); v_total := (n->>'total')::numeric;
      -- el precio de cada paquete, repartido por el precio suelto de sus partes (130 + 100 y 130 + 30), como en el caso
      v_rooms := (n->>'tour_operator')::numeric * (k->>'price_to')::numeric * 130 / 230 + (n->>'direct')::numeric * (k->>'price_direct')::numeric * 130 / 160 + (n->>'online_agency')::numeric * (k->>'price_ota')::numeric;
      v_fb := (n->>'tour_operator')::numeric * (k->>'price_to')::numeric * 100 / 230 + (n->>'direct')::numeric * (k->>'price_direct')::numeric * 30 / 160 + (k->>'bar')::numeric * v_total / (k->>'base_nights')::numeric;
      a := a || to_jsonb(round(v_rooms / v_total, 6)); f := f || to_jsonb(round(v_fb / v_total, 6));
      o := o || to_jsonb(round(100 * (n->>'online_agency')::numeric * (k->>'price_ota')::numeric * (k->>'ota_fee_pct')::numeric / 100 / v_rooms, 6));
    end loop;
    assumptions := h || jsonb_build_object('occupancy', k->'occupancy', 'adr', a, 'fb', f, 'fb_cost', 30, 'commission', o); daily := '{}';
  elsif p_case = 'mareta_alta' then
    k := erp.advisory_case_data(); engine := 'services';
    -- enero: la revisión, a tarifa completa (9.900); desde marzo, 120 horas al mes al 95 %; en mayo y junio, la renta
    assumptions := h || jsonb_build_object('hours', '[170, 0, 120, 120, 120, 120, 120, 120, 120, 120, 120, 120]'::jsonb, 'realization', '[100, 100, 95, 95, 95, 95, 95, 95, 95, 95, 95, 95]'::jsonb,
      'rate', '[58.235294, 0, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333, 58.333333]'::jsonb,
      'fees', jsonb_build_array('{"code": "IGPYME", "growth": 0}'::jsonb, '{"code": "IGAUTO", "growth": 0}'::jsonb,
        jsonb_build_object('code', 'CONST', 'name', 'Constitución de la sociedad', 'name_en', 'Company set-up', 'fee', (k->>'setup_price')::numeric / 2, 'count', '[1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]'::jsonb),
        jsonb_build_object('code', 'RENTA', 'name', 'Declaraciones de la renta', 'name_en', 'Income tax returns', 'fee', k->'return_fee', 'count', jsonb_build_array(0, 0, 0, 0, k->'returns', k->'returns', 0, 0, 0, 0, 0, 0))));
    daily := '{"grades": {"SOCIO": [60, 30, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50], "SENIOR": [180, 100, 150, 150, 150, 150, 150, 150, 150, 150, 150, 150], "JUNIOR": [340, 280, 300, 300, 360, 360, 300, 300, 300, 300, 300, 300]}}';
  elsif p_case = 'jable_oscuro' then
    k := erp.construction_case_data(); engine := 'construction'; assumptions := h - 'new_contracts';
    daily := jsonb_build_object('contracts', jsonb_build_array(jsonb_build_object('code', 'OBRAA', 'cost', 1000000, 'months', k->'cost_a'), jsonb_build_object('code', 'OBRAB', 'cost', 270000, 'months', k->'cost_b')));
  else return; end if;
  return next;
end $function$
;
