-- =====================================================================
-- erp.capacity_core · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0143_hotel_bookings_daily_close 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_core(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date; t date; v_engine text; v_missing text; v_posts jsonb; v_items jsonb; v_people jsonb; v_days int; v_share numeric; v_pool jsonb; v_seasonal jsonb; v_part numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  f := date_trunc('month', p_date)::date; t := (f + interval '1 month')::date - 1; v_engine := erp.flash_engine_of(p_company, extract(year from f)::int);
  v_missing := case when v_engine not in ('factory', 'services', 'hotel') then 'engine'
    when v_engine = 'factory' and not exists (select 1 from erp.flash_factory_plan(p_company, extract(year from f)::int, extract(month from f)::int) x where x.kind = 'product') then 'plan'
    when v_engine = 'services' and not exists (select 1 from erp.budget_models b where b.company_id = p_company and b.year = extract(year from f) and b.daily ? 'grades') then 'plan'
    when v_engine = 'hotel' and not exists (select 1 from erp.capacity_load(p_company, v_engine, f, p_date - 1)) then 'norms'   -- v1.7.0
    when v_engine = 'hotel' and not exists (select 1 from erp.capacity_people(p_company, p_date, t, p_date)) then 'people'   -- v1.10.0: nadie de la plantilla ese mes
    when not exists (select 1 from erp.workforce_people where company_id = p_company) then 'people'
    when not exists (select 1 from erp.capacity_load(p_company, v_engine, f, p_date - 1)) then 'norms' end;
  if v_missing is not null then return jsonb_build_object('ready', false, 'missing', v_missing, 'date', p_date, 'month', f, 'engine', v_engine)
      -- v1.7.0: en un hotel sin turnos, al menos las horas que pide la previsión
      || case when v_engine = 'hotel' and v_missing = 'people' then (select jsonb_build_object('need', jsonb_agg(jsonb_build_object('post', x.post, 'label', x.post_name, 'label_en', x.post_name_en, 'units', x.plan, 'hours', round(x.plan * x.hours_unit, 2),
           'real_hours', (select b.housekeeping_hours from erp.business_facts b where b.company_id = p_company and b.year = extract(year from f) and b.month = extract(month from f))) order by x.post)) from erp.capacity_load(p_company, v_engine, f, p_date - 1) x) else '{}'::jsonb end; end if;
  select count(*) filter (where c.weight > 0 and c.day >= p_date), coalesce(sum(c.weight) filter (where c.day < p_date), 0) / nullif(sum(c.weight), 0) into v_days, v_share from erp.calendar_days(p_company, f, t) c;
  select jsonb_agg(to_jsonb(w) order by w.post, w.name) into v_people from erp.capacity_people(p_company, p_date, t, p_date) w;
  with l as (select * from erp.capacity_load(p_company, v_engine, f, p_date - 1)),
  g as (select l.post, max(l.post_name) as name, max(l.post_name_en) as name_en, min(l.post_sort) as sort, sum(l.left_units) as left_units, sum(l.done) as done, sum(l.left_units * l.hours_unit) as norm,
               sum(l.left_units * l.hours_unit) * case when sum(l.std) > 0 then sum(l.used) / sum(l.std) end as real, sum(l.std) as std, sum(l.used) as used, max(l.margin) as margin from l group by l.post)
  select jsonb_agg(jsonb_build_object('post', g.post, 'label', g.name, 'label_en', g.name_en, 'left', g.left_units, 'done', g.done, 'norm', g.norm, 'real', g.real, 'std', g.std, 'used', g.used, 'margin', g.margin,
      'capacity', coalesce(w.capacity, 0), 'people', coalesce(w.people, 0), 'total', coalesce(w.total, 0)) order by g.sort, g.post) into v_posts
  from g left join lateral (select sum((x->>'capacity')::numeric) as capacity, count(*) filter (where (x->>'days')::int > 0) as people, count(*) as total from jsonb_array_elements(v_people) x where x->>'post' = g.post) w on true;
  -- lo que falta de cada producto. Si no llega, se queda sin hacer primero lo que va más retrasado sobre su plan
  if v_engine = 'factory' then
    select jsonb_agg(jsonb_build_object('item', q.item, 'label', q.label, 'label_en', q.label_en, 'left', q.left_units, 'margin', q.margin) order by q.pace nulls last, q.margin, q.sort) into v_items
    from (select distinct on (l.item) l.*, l.done / nullif(l.plan * v_share, 0) as pace from erp.capacity_load(p_company, v_engine, f, p_date - 1) l order by l.item) q;
  end if;
  -- v1.10.0 · los puestos con fijos discontinuos, y quién queda en la bolsa: por antigüedad, con lo que cobraría y las horas que daría hasta fin de mes
  select jsonb_agg(distinct p.post) into v_seasonal from erp.workforce_people p join erp.employees e on e.id = p.employee_id where p.company_id = p_company and e.contract_type = 'fixed_discontinuous' and coalesce(e.end_date, t) >= f and coalesce(p.start_date, t) <= t and coalesce(p.end_date, t) >= f;
  if v_seasonal is not null then
    v_part := (t - p_date + 1)::numeric / (t - f + 1);
    select jsonb_agg(jsonb_build_object('employee_id', q.employee_id, 'name', q.name, 'since', q.seniority_date, 'post', p.post, 'at_ep', e.at_ep_pct, 'pay', round(erp.agreement_month_pay(e, p_date) * v_part, 2),
        'hours', case when p.month_hours is null then v_days * p.hours_day else round(p.month_hours * v_part, 2) end) order by q.rank) into v_pool
    from erp.call_up_queue(p_company, p_date, t) q join erp.workforce_people p on p.employee_id = q.employee_id join erp.employees e on e.id = q.employee_id where coalesce(p.start_date, t) <= t and coalesce(p.end_date, t) >= t;
  end if;
  return jsonb_build_object('ready', true, 'date', p_date, 'data_date', p_date - 1, 'month', f, 'month_end', t, 'engine', v_engine, 'unit', case v_engine when 'factory' then 'box' when 'hotel' then 'night' else 'billable_hour' end,
    'days_left', v_days, 'posts', v_posts, 'items', v_items, 'people', coalesce(v_people, '[]'))
    || case when v_seasonal is not null then jsonb_build_object('seasonal', v_seasonal, 'pool', coalesce(v_pool, '[]')) else '{}' end
    || coalesce((select jsonb_build_object('forecast', jsonb_build_object('cut', o.cut_date, 'nights', o.nights)) from erp.operation_forecasts o where v_engine = 'hotel' and o.company_id = p_company and o.month = f), '{}');
end $function$
;
