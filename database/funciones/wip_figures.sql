-- =====================================================================
-- erp.wip_figures · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.wip_figures(p_company uuid, p_date date)
 RETURNS TABLE(job_id uuid, hours numeric, standard numeric, posted numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select j.id, coalesce(h.hours, 0), coalesce(h.std, 0),
    coalesce((select sum(m.move) from erp.job_months m where m.job_id = j.id and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 <= p_date), 0)
      - coalesce((select sum(b.wip_amount) from erp.job_bills b where b.job_id = j.id and b.bill_date <= p_date), 0)
  from erp.service_jobs j
  left join lateral (select sum(t.hours) as hours, sum(round(t.hours * (erp.rate_at(p_company, s.grade, t.work_date)).standard_rate, 2)) as std
    from erp.timesheets t join erp.service_staff s on s.id = t.staff_id left join erp.job_bills b on b.id = t.bill_id
    where t.job_id = j.id and t.billable and t.work_date <= p_date and (b.id is null or b.bill_date > p_date)) h on true
  where j.company_id = p_company and j.kind = 'hourly';
$function$
;
