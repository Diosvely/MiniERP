-- =====================================================================
-- erp.productivity_bonus · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.productivity_bonus(p_company uuid, p_month date, p_to date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date; t date; k jsonb; v_units numeric; v_std numeric; v_used numeric; v_over numeric; v_amount numeric; v_people jsonb; v_payroll boolean; v_ss numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'Choose the month'; end if;
  f := date_trunc('month', p_month)::date; t := least(coalesce(p_to, 'infinity'::date), (f + interval '1 month')::date - 1); k := erp.capacity_settings_of(p_company);
  select sum(q.done), round(sum(q.std), 6), round(sum(q.used), 6) into v_units, v_std, v_used
  from (select l.item, max(l.done) as done, sum(l.std) as std, sum(l.used) as used from erp.capacity_load(p_company, case when erp.flash_engine_of(p_company, extract(year from f)::int) = 'factory' then 'factory' else 'none' end, f, t) l group by l.item) q;
  v_over := coalesce(round(erp.capacity_over_norm(v_units, v_std, v_used), 6), 0); v_amount := round(v_over * (k->>'bonus_per_unit')::numeric, 2);
  v_payroll := exists (select 1 from erp.payroll_hours h join erp.workforce_people w on w.employee_id = h.employee_id where h.company_id = p_company and h.period = (f + interval '1 month')::date - 1);
  with d as (select distinct r.report_date as day from erp.production_reports r where r.company_id = p_company and r.report_date between f and t),
  h as (select w.id, w.employee_id, e.name, e.at_ep_pct, case when v_payroll then coalesce((select sum(x.normal_hours + x.extra_hours) from erp.payroll_hours x where x.employee_id = w.employee_id and x.period = (f + interval '1 month')::date - 1), 0)
                 else w.hours_day * (select count(*) from d where d.day between greatest(w.start_date, e.hire_date) and coalesce(least(w.end_date, e.end_date), d.day)
                      and not exists (select 1 from erp.workforce_availability a where a.person_id = w.id and a.day = d.day and not a.available)) end as hours
        from erp.workforce_people w join erp.employees e on e.id = w.employee_id where w.company_id = p_company
          and exists (select 1 from erp.productivity_norms n where n.company_id = p_company and n.post = w.post)),
  s as (select h.*, sum(h.hours) over (order by h.name, h.id) as cum, sum(h.hours) over () as total from h where h.hours > 0)
  -- cada parte, con el redondeo que arrastra la anterior: así la suma es exacta
  select jsonb_agg(jsonb_build_object('employee_id', s.employee_id, 'name', s.name, 'hours', s.hours, 'amount', round(v_amount * s.cum / s.total, 2) - round(v_amount * (s.cum - s.hours) / s.total, 2)) order by s.name, s.id), avg(s.at_ep_pct) into v_people, v_ss from s;
  v_ss := erp.capacity_ss_pct((k->>'ss_pct')::numeric, 'salary', extract(year from f)::int, v_ss);
  return jsonb_build_object('month', f, 'to', t, 'units', coalesce(v_units, 0), 'hours', coalesce(v_used, 0), 'norm_units', round(coalesce(v_units * v_used / nullif(v_std, 0), 0), 2), 'over', round(v_over, 2), 'per_unit', (k->>'bonus_per_unit')::numeric,
    'amount', v_amount, 'ss_pct', v_ss, 'with_ss', round(v_amount * (1 + v_ss / 100), 2), 'hours_source', case when v_payroll then 'payroll' else 'reports' end, 'people', coalesce(v_people, '[]'));
end $function$
;
