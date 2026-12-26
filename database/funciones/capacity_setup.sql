-- =====================================================================
-- erp.capacity_setup · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_setup(p_company uuid, p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date; t date; v_engine text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  f := date_trunc('month', coalesce(p_month, erp.flash_default_date(p_company)))::date; t := (f + interval '1 month')::date - 1; v_engine := erp.flash_engine_of(p_company, extract(year from f)::int);
  return jsonb_build_object('month', f, 'engine', v_engine, 'default_date', erp.flash_default_date(p_company), 'settings', erp.capacity_settings_of(p_company),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'employee_id', w.employee_id, 'staff_id', w.staff_id, 'name', coalesce(e.name, s.name), 'post', w.post, 'hours_day', w.hours_day, 'month_hours', w.month_hours, 'capacity', q.capacity, 'fixed_discontinuous', coalesce(e.contract_type = 'fixed_discontinuous', false), 'hour_wage', w.hour_wage, 'start_date', w.start_date, 'end_date', w.end_date,
        'overtime', q.overtime, 'days', q.days,
        'absences', (select coalesce(jsonb_agg(jsonb_build_object('from', z.a, 'to', z.b, 'reason', z.reason, 'days', z.n) order by z.a), '[]')
          from (select min(y.day) as a, max(y.day) as b, y.reason, count(*) as n from (select a.day, a.reason, a.day - (row_number() over (partition by a.reason order by a.day))::int as g from erp.workforce_availability a
                where a.person_id = w.id and not a.available and a.day between f and t) y group by y.g, y.reason) z)) order by w.post, coalesce(e.name, s.name)), '[]')
      from erp.workforce_people w left join erp.employees e on e.id = w.employee_id left join erp.service_staff s on s.id = w.staff_id left join erp.capacity_people(p_company, f, t, t) q on q.id = w.id where w.company_id = p_company),
    'candidates', (select coalesce(jsonb_agg(jsonb_build_object('kind', q.kind, 'id', q.id, 'name', q.name, 'post', q.post) order by q.name), '[]') from (
      select 'employee' as kind, e.id, e.name, null::text as post from erp.employees e where e.company_id = p_company and v_engine <> 'services' and coalesce(e.end_date, t) >= f and not exists (select 1 from erp.workforce_people w where w.employee_id = e.id)
      union all select 'staff', s.id, s.name, s.grade from erp.service_staff s where s.company_id = p_company and v_engine = 'services' and coalesce(s.end_date, t) >= f and not exists (select 1 from erp.workforce_people w where w.staff_id = s.id)) q),
    'norms', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'post', n.post, 'product_id', n.product_id, 'product', c.name, 'product_en', c.name_en, 'units_per_hour', n.units_per_hour) order by n.post, c.sort nulls first), '[]')
      from erp.productivity_norms n left join erp.cost_products c on c.id = n.product_id where n.company_id = p_company),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code), '[]') from erp.cost_products c where c.company_id = p_company),
    'posts', (select coalesce(jsonb_object_agg(q.code, jsonb_build_object('name', q.name, 'name_en', q.name_en)), '{}') from (select distinct on (r.code) r.code, r.name, r.name_en from erp.rate_cards r where r.company_id = p_company order by r.code, r.valid_from desc) q));
end $function$
;
