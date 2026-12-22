-- =====================================================================
-- erp.advisory_case_hours · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.advisory_case_hours(e uuid, m integer, p_rows jsonb)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with days as (
    select d::date as d, row_number() over (order by d) - 1 as n, count(*) over () as total
    from generate_series(make_date(2026, m, 1)::timestamp, (make_date(2026, m, 1) + interval '1 month - 1 day'), interval '1 day') d
    where extract(isodow from d) < 6 and to_char(d, 'MM-DD') not in ('01-01', '01-06', '05-01', '10-12', '12-08', '12-25')),
  r as (select x.v->>0 as person, (x.v->>1)::uuid as job, (x.v->>2)::uuid as client, (x.v->>3)::numeric as hours, x.n from jsonb_array_elements(p_rows) with ordinality x(v, n)),
  c as (select r.person, r.job, r.client, least(3, r.hours - 3 * g) as hours, md5(r.person || r.n || '/' || g || '/' || m) as o
        from r cross join lateral generate_series(0, ceil(r.hours / 3)::int - 1) g),
  a as (select c.*, sum(c.hours) over w - c.hours as before, sum(c.hours) over (partition by c.person) as total from c window w as (partition by c.person order by c.o))
  insert into erp.timesheets (company_id, staff_id, work_date, job_id, partner_id, hours)
  select e, s.id, d.d, a.job, a.client, a.hours
  from a join erp.service_staff s on s.company_id = e and s.code = a.person join days d on d.n = floor(a.before / a.total * d.total);
$function$
;
