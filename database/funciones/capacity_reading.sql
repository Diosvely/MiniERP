-- =====================================================================
-- erp.capacity_reading · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_reading(c jsonb, k jsonb, p_reading text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare z jsonb; a jsonb; b jsonb; v_a jsonb; v_b jsonb; p record; t record; v_days int := (c->>'days_left')::int; v_wage numeric; v_hours numeric; v_calendar int := (c->>'month_end')::date - (c->>'date')::date + 1; v_loss jsonb; v_put jsonb; v_at_ep numeric; v_ss numeric; v_x jsonb; q jsonb; v_n int := 0; v_h numeric := 0; v_pay numeric := 0; v_cost numeric := 0; v_who jsonb := '[]';
begin
  if exists (select 1 from jsonb_array_elements(c->'posts') x where x->>p_reading is null) then return null; end if;
  z := erp.capacity_loss(c, p_reading);
  -- A · horas extra
  a := erp.capacity_overtime(c, k, p_reading); v_loss := erp.capacity_loss(c, p_reading, a->'extra');
  v_a := (a - 'extra') || jsonb_build_object('lost', v_loss, 'saved', (z->>'amount')::numeric - (v_loss->>'amount')::numeric, 'result', (z->>'amount')::numeric - (v_loss->>'amount')::numeric - (a->>'cost')::numeric);
  -- B · un temporal en el puesto al que más horas le faltan, desde hoy hasta fin de mes, y las extras que aún falten
  select x->>'post' as post, x->>'label' as label, x->>'label_en' as label_en, (x->>p_reading)::numeric - (x->>'capacity')::numeric as missing into p from jsonb_array_elements(c->'posts') x order by 4 desc limit 1;
  select max((x->>'hours_day')::numeric), avg((x->>'hour_wage')::numeric), avg((x->>'at_ep')::numeric) into v_hours, v_wage, v_at_ep from jsonb_array_elements(c->'people') x where x->>'post' = p.post;
  -- v1.10.0 · el trabajo que se repite cada temporada no se cubre con temporales: se llama a los fijos discontinuos (art. 16.1 ET)
  if c->'seasonal' ? p.post then null;   -- más abajo
  elsif p.missing > 0 and v_days > (k->>'training_days')::int and v_hours is not null then
    v_wage := coalesce((k->>'temp_wage')::numeric, v_wage); v_ss := erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'temporary', extract(year from (c->>'month')::date)::int, v_at_ep);
    select * into t from erp.capacity_temp_cost(v_days, v_hours, v_wage, v_ss, v_calendar, (k->>'severance_days')::numeric);
    v_put := jsonb_build_object(p.post, (v_days - (k->>'training_days')::int) * v_hours);
    b := erp.capacity_overtime(c, k, p_reading, v_put);
    v_x := (b->'extra') || jsonb_build_object(p.post, (v_put->>p.post)::numeric + coalesce((b->'extra'->>p.post)::numeric, 0));
    v_loss := erp.capacity_loss(c, p_reading, v_x);
    v_b := jsonb_build_object('possible', true, 'post', p.label, 'post_en', p.label_en, 'days', v_days, 'calendar_days', v_calendar, 'productive_hours', (v_put->>p.post)::numeric, 'gross', round(v_days * v_hours * v_wage, 2),
      'pay', t.pay, 'severance', t.severance, 'overtime', b - 'extra', 'fits', b->'fits', 'cost', t.total + (b->>'cost')::numeric, 'lost', v_loss, 'saved', (z->>'amount')::numeric - (v_loss->>'amount')::numeric,
      'result', (z->>'amount')::numeric - (v_loss->>'amount')::numeric - t.total - (b->>'cost')::numeric);
  else v_b := jsonb_build_object('possible', false, 'why', case when p.missing > 0 then 'no_days' else 'not_needed' end); end if;
  -- B, en un puesto con fijos discontinuos · llamar a la bolsa: las personas que hagan falta, por antigüedad, y las extras que aún falten
  if c->'seasonal' ? p.post then
    if p.missing > 0 then
      for q in select x from jsonb_array_elements(c->'pool') with ordinality z(x, o) where x->>'post' = p.post and (x->>'hours')::numeric > 0 order by o loop
        exit when v_h >= p.missing;
        v_n := v_n + 1; v_h := v_h + (q->>'hours')::numeric; v_pay := v_pay + (q->>'pay')::numeric; v_who := v_who || (q - 'at_ep' - 'post');
        v_cost := v_cost + (q->>'pay')::numeric * (1 + erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'indefinite', extract(year from (c->>'month')::date)::int, (q->>'at_ep')::numeric) / 100);
      end loop;
    end if;
    if v_n > 0 then
      v_cost := round(v_cost, 2); b := erp.capacity_overtime(c, k, p_reading, jsonb_build_object(p.post, v_h));
      v_x := (b->'extra') || jsonb_build_object(p.post, v_h + coalesce((b->'extra'->>p.post)::numeric, 0)); v_loss := erp.capacity_loss(c, p_reading, v_x);
      v_b := jsonb_build_object('possible', true, 'kind', 'call_up', 'post', p.label, 'post_en', p.label_en, 'number', v_n, 'people', v_who, 'productive_hours', v_h, 'gross', v_pay, 'pay', v_cost, 'overtime', b - 'extra', 'fits', b->'fits',
        'cost', v_cost + (b->>'cost')::numeric, 'lost', v_loss, 'saved', (z->>'amount')::numeric - (v_loss->>'amount')::numeric,
        'result', (z->>'amount')::numeric - (v_loss->>'amount')::numeric - v_cost - (b->>'cost')::numeric, 'less_than_overtime', (a->>'cost')::numeric - v_cost - (b->>'cost')::numeric);
    else v_b := jsonb_build_object('possible', false, 'kind', 'call_up', 'why', case when p.missing > 0 then 'empty_pool' else 'not_needed' end); end if;
  end if;
  return jsonb_build_object('missing', (select round(sum(greatest((x->>p_reading)::numeric - (x->>'capacity')::numeric, 0)), 2) from jsonb_array_elements(c->'posts') x),
    'options', jsonb_build_object('A', v_a, 'B', v_b, 'C', jsonb_build_object('cost', 0, 'lost', z, 'saved', 0, 'result', 0)))
    -- con bolsa, cuál deja más de las que cubren todas las horas. Es una cuenta, no una orden
    || case when c->'seasonal' ? p.post then jsonb_build_object('best', (select o.id from (values ('A', v_a), ('B', v_b)) o(id, x) where (o.x->>'fits')::boolean and (o.x->>'result')::numeric > 0 order by (o.x->>'result')::numeric desc limit 1)) else '{}' end;
end $function$
;
