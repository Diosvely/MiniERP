-- =====================================================================
-- erp.capacity_people · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_people(p_company uuid, p_from date, p_to date, p_known date)
 RETURNS TABLE(id uuid, employee_id uuid, name text, post text, hours_day numeric, hour_wage numeric, at_ep numeric, days integer, absent integer, reason text, absent_from date, absent_to date, overtime numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with d as (select c.day from erp.calendar_days(p_company, p_from, p_to) c where c.weight > 0),
  w as (select p.*, coalesce(e.name, s.name) as who, e.at_ep_pct, greatest(p.start_date, e.hire_date, s.start_date) as f, least(p.end_date, e.end_date, s.end_date) as t
        from erp.workforce_people p left join erp.employees e on e.id = p.employee_id left join erp.service_staff s on s.id = p.staff_id where p.company_id = p_company),
  a as (select x.* from erp.workforce_availability x where x.company_id = p_company and not x.available and x.day between p_from and p_to and coalesce(x.known_on, x.day - 366) <= p_known)
  select w.id, w.employee_id, w.who, w.post, w.hours_day, w.hour_wage, w.at_ep_pct,
         (select count(*) from d where d.day >= coalesce(w.f, d.day) and d.day <= coalesce(w.t, d.day) and not exists (select 1 from a where a.person_id = w.id and a.day = d.day))::int,
         (select count(*) from d join a on a.day = d.day where a.person_id = w.id)::int,
         (select a.reason from a where a.person_id = w.id order by a.day limit 1), (select min(a.day) from a where a.person_id = w.id), (select max(a.day) from a where a.person_id = w.id),
         -- las extras del año: las de fuerza mayor no cuentan (art. 35.3 ET); las compensadas con descanso no están en la nómina
         coalesce((select sum(h.extra_hours) from erp.payroll_hours h where h.employee_id = w.employee_id and h.overtime_kind = 'ordinary'
                   and h.period between date_trunc('year', p_from)::date and (date_trunc('month', p_from) + interval '1 month')::date - 1), 0)
  from w where coalesce(w.f, p_to) <= p_to and coalesce(w.t, p_from) >= p_from;
$function$
;
