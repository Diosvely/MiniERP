-- =====================================================================
-- erp.capacity_case_mareta · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_case_mareta(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  if exists (select 1 from erp.workforce_people where company_id = e) then return; end if;
  -- el sueldo por hora: el coste del puesto entre sus horas, sin el 32 % de Seguridad Social
  insert into erp.workforce_people (company_id, staff_id, post, hours_day, hour_wage)
  select e, s.id, s.grade, 8, round(r.monthly_cost / r.monthly_hours / 1.32, 4) from erp.service_staff s cross join lateral erp.rate_at(e, s.grade, date '2026-02-28') r where s.company_id = e;
  insert into erp.productivity_norms (company_id, post, units_per_hour) select distinct e, w.post, 0.75 from erp.workforce_people w where w.company_id = e on conflict do nothing;
  insert into erp.capacity_settings (company_id, ss_pct) values (e, 32) on conflict do nothing;
  insert into erp.workforce_availability (person_id, day, company_id, available, reason, known_on)
  select w.id, g::date, e, false, 'sick', '2026-02-15' from erp.workforce_people w join erp.service_staff s on s.id = w.staff_id and s.code = 'J3' cross join generate_series(timestamp '2026-02-15', timestamp '2026-02-28', interval '1 day') g where w.company_id = e;
end $function$
;
