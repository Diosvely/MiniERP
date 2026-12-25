-- =====================================================================
-- erp.capacity_load · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_load(p_company uuid, p_engine text, f date, d date)
 RETURNS TABLE(post text, post_name text, post_name_en text, post_sort integer, item text, label text, label_en text, sort integer, plan numeric, done numeric, left_units numeric, hours_unit numeric, std numeric, used numeric, margin numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_y int := extract(year from f); v_m int := extract(month from f);
begin
  if p_engine = 'factory' then
    return query
    with p as (select * from erp.flash_factory_plan(p_company, v_y, v_m)),
    r as (select z.product_id, sum(z.boxes) as boxes, sum(z.hours) as hours from erp.production_reports z where z.company_id = p_company and z.report_date between f and d group by z.product_id),
    x as (select n.post, b.product_id, b.concept, b.concept_en, b.sort, b.qty, coalesce(r.boxes, 0) as boxes, 1 / n.units_per_hour as h,
                 b.price - coalesce((select sum(m.qty * m.price) from p m where m.kind in ('material', 'variable') and (m.product_id is null or m.product_id = b.product_id)), 0) as mg
          from p b join (select distinct w.post from erp.workforce_people w where w.company_id = p_company) w on true
          join lateral (select q.post, q.units_per_hour from erp.productivity_norms q where q.company_id = p_company and q.post = w.post and (q.product_id = b.product_id or q.product_id is null) order by q.product_id nulls last limit 1) n on true
          left join r on r.product_id = b.product_id where b.kind = 'product'),
    k as (select (select sum(r.hours) from r) / nullif(sum(x.boxes * x.h), 0) as factor from x)
    select x.post, x.post, null::text, 0, x.product_id::text, x.concept, x.concept_en, x.sort, x.qty, x.boxes, greatest(x.qty - x.boxes, 0), x.h, x.boxes * x.h, x.boxes * x.h * k.factor, x.mg from x cross join k;
  elsif p_engine = 'services' then
    return query
    with g as (select distinct on (c.code) c.code, c.name, c.name_en, c.sort, (erp.rate_at(p_company, c.code, greatest(d, f))).standard_rate as rate from erp.rate_cards c where c.company_id = p_company order by c.code, c.valid_from desc),
    b as (select m.daily->'grades' as grades from erp.budget_models m where m.company_id = p_company and m.year = v_y)
    select g.code, g.name, g.name_en, g.sort, g.code, g.name, g.name_en, g.sort, q.plan, q.done, greatest(q.plan - q.done, 0), 1 / n.units_per_hour, q.done / n.units_per_hour,
           case when d >= f then (select sum(w.days * w.hours_day) from erp.capacity_people(p_company, f, d, d) w where w.post = g.code) end, g.rate
    from g cross join b join erp.productivity_norms n on n.company_id = p_company and n.post = g.code and n.product_id is null
    cross join lateral (select (b.grades->g.code->>(v_m - 1))::numeric as plan, coalesce((select sum(t.hours) from erp.timesheets t join erp.service_staff s on s.id = t.staff_id
      where t.company_id = p_company and s.grade = g.code and t.billable and t.work_date between f and d), 0) as done) q
    where q.plan is not null and exists (select 1 from erp.workforce_people w where w.company_id = p_company and w.post = g.code);
  elsif p_engine = 'hotel' then
    -- v1.7.0: habitaciones por limpiar. Las del mes salen de la previsión llevada a la operación; sin ella, del presupuesto
    return query
    with n as (select q.post, q.units_per_hour from erp.productivity_norms q where q.company_id = p_company and q.product_id is null),
    q as (select coalesce((select o.nights from erp.operation_forecasts o where o.company_id = p_company and o.month = f), erp.plan_nights(p_company, v_y, v_m)) as plan,
                 (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, f, d)), 0)::numeric from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled')) as done)
    select n.post, n.post, case when lower(n.post) = 'pisos' then 'Housekeeping' end, 0, 'nights', 'Noches', 'Nights', 0, q.plan, q.done, greatest(q.plan - q.done, 0), 1 / n.units_per_hour, q.done / n.units_per_hour,
           case when d >= f then (select sum(w.days * w.hours_day) from erp.capacity_people(p_company, f, d, d) w where w.post = n.post) end,
           (select sum(case l.section when 'income' then l.amount else -l.amount end) from erp.flash_model_lines(p_company, v_y, v_m) l where l.section <> 'fixed') / nullif(q.plan, 0)
    from n cross join q where q.plan is not null;
  end if;
end $function$
;
