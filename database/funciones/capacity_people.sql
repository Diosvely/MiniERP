-- =====================================================================
-- erp.capacity_people · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_people(p_company uuid, p_from date, p_to date, p_known date)
 RETURNS TABLE(id uuid, employee_id uuid, name text, post text, hours_day numeric, hour_wage numeric, at_ep numeric, days integer, absent integer, reason text, absent_from date, absent_to date, overtime numeric, capacity numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with d as (select c.day from erp.calendar_days(p_company, p_from, p_to) c where c.weight > 0),
  w as (select p.*, coalesce(e.name, s.name) as who, e.at_ep_pct, coalesce(e.contract_type = 'fixed_discontinuous', false) as fd, greatest(p.start_date, e.hire_date, s.start_date) as f, least(p.end_date, e.end_date, s.end_date) as t
        from erp.workforce_people p left join erp.employees e on e.id = p.employee_id left join erp.service_staff s on s.id = p.staff_id where p.company_id = p_company),
  -- v1.10.0 · un fijo discontinuo solo cuenta en sus periodos de actividad, y desde que se le llama
  k as (select x.* from erp.activity_periods x where x.company_id = p_company and x.status <> 'cancelled' and x.notice_date <= p_known and x.start_date <= p_to and coalesce(x.end_date, p_to) >= p_from),
  a as (select x.* from erp.workforce_availability x where x.company_id = p_company and not x.available and x.day between p_from and p_to and coalesce(x.known_on, x.day - 366) <= p_known),
  q as (select w.*, (select count(*) from d where d.day >= coalesce(w.f, d.day) and d.day <= coalesce(w.t, d.day) and not exists (select 1 from a where a.person_id = w.id and a.day = d.day)
                       and (not w.fd or exists (select 1 from k where k.employee_id = w.employee_id and d.day >= k.start_date and d.day <= coalesce(k.end_date, d.day))))::int as n
        from w where coalesce(w.f, p_to) <= p_to and coalesce(w.t, p_from) >= p_from and (not w.fd or exists (select 1 from k where k.employee_id = w.employee_id)))
  select q.id, q.employee_id, q.who, q.post, q.hours_day, q.hour_wage, q.at_ep_pct, q.n,
         (select count(*) from d join a on a.day = d.day where a.person_id = q.id)::int,
         (select a.reason from a where a.person_id = q.id order by a.day limit 1), (select min(a.day) from a where a.person_id = q.id), (select max(a.day) from a where a.person_id = q.id),
         -- las extras del año: las de fuerza mayor no cuentan (art. 35.3 ET); las compensadas con descanso no están en la nómina
         coalesce((select sum(h.extra_hours) from erp.payroll_hours h where h.employee_id = q.employee_id and h.overtime_kind = 'ordinary'
                   and h.period between date_trunc('year', p_from)::date and (date_trunc('month', p_from) + interval '1 month')::date - 1), 0),
         -- v1.10.0 · con sus horas al mes, la parte que toca a esos días; sin ellas, días por horas al día
         case when q.month_hours is null then q.n * q.hours_day
              else round(q.month_hours * q.n / nullif((select count(*) from erp.calendar_days(p_company, date_trunc('month', p_from)::date, (date_trunc('month', p_from) + interval '1 month')::date - 1) c where c.weight > 0), 0), 2) end
  from q;
$function$
;
