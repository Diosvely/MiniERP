-- =====================================================================
-- erp.forecast_to_operations · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_to_operations(p_company uuid, p_cut date, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare o jsonb; f date := date_trunc('month', p_month)::date; t date; v_nights numeric; v_kitchen jsonb; n record; v_facts erp.business_facts; v_plan numeric; v_staff jsonb; m jsonb;
begin
  o := erp.on_the_books(p_company, p_cut, p_month); t := (f + interval '1 month')::date - 1;
  v_nights := (o->'total'->>'forecast')::numeric; v_plan := (o->>'plan')::numeric;
  select * into v_facts from erp.business_facts b where b.company_id = p_company and b.year = extract(year from f) and b.month = extract(month from f);
  -- cocina: las noches previstas de cada segmento, repartidas por el paquete que ya tienen reservado; por persona, el escandallo
  with s as (select y.segment, y.bundle_id, sum(y.rooms * erp.stay_nights_in(y.check_in, y.check_out, f, t)) as n from erp.stays y
             where y.company_id = p_company and y.status <> 'no_show' and coalesce(y.booked_on, y.check_in) < p_cut and (y.cancelled_on is null or y.cancelled_on >= p_cut) and y.check_in <= t and y.check_out > f group by 1, 2),
  q as (select s.bundle_id, sum((g->>'forecast')::numeric * s.n / nullif((g->>'firm')::numeric, 0)) as n from s join jsonb_array_elements(o->'segments') g on g->>'segment' = s.segment group by 1),
  r as (select c.code, c.name, c.name_en, round(q.n, 2) as nights, c.people_per_unit as people, round(q.n * c.people_per_unit, 2) as units, erp.recipe_cost(c.id) as cost
        from erp.recipes c join q on q.bundle_id = c.bundle_id where c.company_id = p_company and c.service_unit = 'person_day')
  select jsonb_agg(jsonb_build_object('code', r.code, 'name', r.name, 'name_en', r.name_en, 'nights', r.nights, 'people', r.people, 'units', r.units, 'cost', r.cost, 'purchases', round(r.units * r.cost, 2)) order by r.code) into v_kitchen from r;
  select p.post, p.units_per_hour into n from erp.productivity_norms p where p.company_id = p_company and p.product_id is null and lower(p.post) in ('pisos', 'housekeeping') order by p.post desc limit 1;
  if n.post is not null then
    v_staff := jsonb_build_object('post', n.post, 'norm', n.units_per_hour, 'hours', round(v_nights / n.units_per_hour, 2), 'real_hours', v_facts.housekeeping_hours,
      'real_rate', round((o->'total'->>'final')::numeric / v_facts.housekeeping_hours, 2), 'diff', round(v_nights / n.units_per_hour, 2) - v_facts.housekeeping_hours);
  end if;
  select jsonb_object_agg(l.concept, round(l.a * case when l.section = 'fixed' then 1 else v_nights / nullif(v_plan, 0) end, 2)) into m
  from (select l.section, case l.section when 'fixed' then 'fixed' else l.concept end as concept, sum(l.amount) as a from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
        where b.company_id = p_company and b.year = extract(year from f) and b.engine = 'hotel' and l.month = extract(month from f) and l.section in ('income', 'variable', 'fixed') group by 1, 2) l;
  return jsonb_build_object('cut', p_cut, 'month', f, 'nights', v_nights, 'plan_nights', v_plan, 'kitchen', coalesce(v_kitchen, '[]'), 'housekeeping', v_staff, 'plan_lines', m);
end $function$
;
