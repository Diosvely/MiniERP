-- =====================================================================
-- erp.timesheets_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.timesheets_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  return jsonb_build_object('year', p_year, 'month', p_month,
    'grades', (select coalesce(jsonb_agg(jsonb_build_object('code', g.code, 'name', g.name, 'name_en', g.name_en, 'monthly_cost', g.monthly_cost, 'monthly_hours', g.monthly_hours,
        'standard_rate', g.standard_rate) order by g.sort, g.code), '[]'::jsonb)
      from (select distinct on (code) * from erp.rate_cards where company_id = p_company and valid_from <= v_to order by code, valid_from desc) g),
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'name', s.name, 'grade', s.grade, 'grade_name', r.name, 'grade_name_en', r.name_en,
        'available', r.monthly_hours, 'rate', r.standard_rate, 'billable', coalesce(h.bill, 0), 'other', coalesce(h.rest, 0),
        'utilization', round(coalesce(h.bill, 0) / r.monthly_hours * 100, 2)) order by r.sort, s.code), '[]'::jsonb)
      from erp.service_staff s cross join lateral erp.rate_at(p_company, s.grade, v_to) r
      left join lateral (select sum(t.hours) filter (where t.billable) as bill, sum(t.hours) filter (where not t.billable) as rest
        from erp.timesheets t where t.staff_id = s.id and t.work_date between v_from and v_to) h on true
      where s.company_id = p_company and s.start_date <= v_to and coalesce(s.end_date, v_to) >= v_from),
    'jobs', (select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'code', j.code, 'name', j.name, 'name_en', j.name_en, 'kind', j.kind, 'partner_id', j.partner_id, 'customer', bp.name,
        'tax_code', j.tax_code, 'status', case when c.status = 'closed' then 'closed' else j.status end, 'hours', coalesce(h.hours, 0),
        'by_staff', coalesce(h.by_staff, '{}'::jsonb), 'pending_hours', w.hours, 'pending_standard', w.standard, 'posted', w.posted,
        'done', exists (select 1 from erp.job_months m where m.job_id = j.id and m.year = p_year and m.month = p_month)) order by j.sort, j.code), '[]'::jsonb)
      from erp.service_jobs j left join erp.business_partners bp on bp.id = j.partner_id left join erp.contracts c on c.id = j.contract_id
      left join erp.wip_figures(p_company, v_to) w on w.job_id = j.id
      left join lateral (select sum(q.h) as hours, jsonb_object_agg(q.code, q.h) as by_staff from (select s.code, sum(t.hours) as h from erp.timesheets t join erp.service_staff s on s.id = t.staff_id
        where t.job_id = j.id and t.work_date between v_from and v_to group by s.code) q) h on true
      where j.company_id = p_company),
    'bills', (select coalesce(jsonb_agg(jsonb_build_object('job', j.name, 'job_en', j.name_en, 'invoice_no', i.invoice_no, 'date', b.bill_date, 'hours', b.hours, 'standard', b.standard_amount,
        'wip', b.wip_amount, 'amount', b.amount, 'realization', erp.realization(b.amount, b.standard_amount)) order by b.bill_date, i.invoice_no), '[]'::jsonb)
      from erp.job_bills b join erp.service_jobs j on j.id = b.job_id join erp.invoices i on i.id = b.invoice_id where b.company_id = p_company and b.bill_date between v_from and v_to),
    'last_entries', (select coalesce(jsonb_agg(to_jsonb(q) order by q.date desc, q.person), '[]'::jsonb) from (
        select t.id, t.work_date as date, s.name as person, j.name as job, j.name_en as job_en, bp.name as customer, t.hours, t.billable, t.note, t.bill_id is not null as billed
        from erp.timesheets t join erp.service_staff s on s.id = t.staff_id left join erp.service_jobs j on j.id = t.job_id left join erp.business_partners bp on bp.id = t.partner_id
        where t.company_id = p_company and t.work_date between v_from and v_to order by t.created_at desc, t.work_date desc, t.id limit 20) q),
    'entries', (select count(*) from erp.timesheets t where t.company_id = p_company and t.work_date between v_from and v_to),
    'later', exists (select 1 from erp.job_months m where m.company_id = p_company and (m.year, m.month) > (p_year, p_month)),
    'to_post', (select coalesce(sum(abs(w.standard - w.posted)), 0) from erp.wip_figures(p_company, v_to) w));
end $function$
;
