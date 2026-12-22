-- =====================================================================
-- erp.service_profitability · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.service_profitability(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_op numeric; v_result numeric; v_staff numeric; v_hours numeric; v_over numeric; v_grades jsonb; v_jobs jsonb; v_clients jsonb; t record; v_bill numeric;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select coalesce(sum(l.debit - l.credit) filter (where g.account_no ~ '^(60|61|62|631|64|68)'), 0), coalesce(sum(l.credit - l.debit), 0) into v_op, v_result
  from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to and g.account_no ~ '^[67]';
  select coalesce(sum(r.monthly_cost), 0), coalesce(sum(r.monthly_hours), 0) into v_staff, v_hours
  from erp.service_staff s cross join lateral erp.rate_at(p_company, s.grade, v_to) r
  where s.company_id = p_company and s.start_date <= v_to and coalesce(s.end_date, v_to) >= v_from;
  v_over := greatest(v_op - v_staff, 0);

  -- por puesto: coste por hora y utilización
  select coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'name', q.name, 'name_en', q.name_en, 'people', q.people, 'cost', q.cost, 'available', q.available, 'billable', q.billable, 'other', q.other,
      'rate', q.standard_rate, 'direct_hour', round(q.monthly_cost / q.monthly_hours, 2), 'overhead_hour', round(case when v_hours > 0 then v_over / v_hours else 0 end, 2),
      'cost_hour', round(erp.hour_cost(q.monthly_cost, q.monthly_hours, v_over, v_hours), 2), 'utilization', round(q.billable / q.available * 100, 2)) order by q.sort, q.code), '[]'::jsonb), coalesce(sum(q.billable), 0)
    into v_grades, v_bill
  from (select r.code, r.name, r.name_en, r.sort, r.monthly_cost, r.monthly_hours, r.standard_rate, count(*) as people, sum(r.monthly_cost) as cost, sum(r.monthly_hours) as available,
          coalesce(sum(h.bill), 0) as billable, coalesce(sum(h.rest), 0) as other
        from erp.service_staff s cross join lateral erp.rate_at(p_company, s.grade, v_to) r
        left join lateral (select sum(x.hours) filter (where x.billable) as bill, sum(x.hours) filter (where not x.billable) as rest from erp.timesheets x
          where x.staff_id = s.id and x.work_date between v_from and v_to) h on true
        where s.company_id = p_company and s.start_date <= v_to and coalesce(s.end_date, v_to) >= v_from
        group by r.code, r.name, r.name_en, r.sort, r.monthly_cost, r.monthly_hours, r.standard_rate) q;

  -- las horas facturables del mes, con su coste y su valor a tarifa, por trabajo y cliente; y el ingreso, igual
  with h as (
    select x.job_id, x.partner_id, s.grade, sum(x.hours) as hours, sum(x.hours * erp.hour_cost(m.monthly_cost, m.monthly_hours, v_over, v_hours)) as cost, sum(round(x.hours * d.standard_rate, 2)) as std
    from erp.timesheets x join erp.service_staff s on s.id = x.staff_id cross join lateral erp.rate_at(p_company, s.grade, v_to) m cross join lateral erp.rate_at(p_company, s.grade, x.work_date) d
    where x.company_id = p_company and x.billable and x.work_date between v_from and v_to group by x.job_id, x.partner_id, s.grade),
  i as (
    select b.id as job_id, coalesce(b.partner_id, l.partner_id) as partner_id, sum(l.credit - l.debit) as income
    from erp.service_jobs b join erp.journal_lines l on l.gl_account_id = b.income_account_id join erp.journal_entries e on e.id = l.entry_id
    where b.company_id = p_company and e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal' and e.posting_date between v_from and v_to group by 1, 2),
  k as (select coalesce(a.job_id, i.job_id) as job_id, coalesce(a.partner_id, i.partner_id) as partner_id, coalesce(i.income, 0) as income, coalesce(a.hours, 0) as hours, coalesce(a.cost, 0) as cost, coalesce(a.std, 0) as std
        from (select h.job_id, h.partner_id, sum(h.hours) as hours, sum(h.cost) as cost, sum(h.std) as std from h group by 1, 2) a full join i on i.job_id = a.job_id and i.partner_id is not distinct from a.partner_id),
  j as (select k.job_id, sum(k.income) as income, sum(k.hours) as hours, round(sum(k.cost), 2) as cost, sum(k.std) as std, count(distinct k.partner_id) as customers from k group by 1),
  c as (select k.partner_id, sum(k.income) as income, sum(k.hours) as hours, round(sum(k.cost), 2) as cost, sum(k.std) as std, string_agg(b.name, ', ' order by b.sort, b.code) as jobs,
          string_agg(coalesce(b.name_en, b.name), ', ' order by b.sort, b.code) as jobs_en from k join erp.service_jobs b on b.id = k.job_id group by 1)
  select (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'code', b.code, 'name', b.name, 'name_en', b.name_en, 'kind', b.kind, 'customers', j.customers, 'income', j.income, 'hours', j.hours,
        'hours_by', (select jsonb_object_agg(g.grade, g.hours) from (select h.grade, sum(h.hours) as hours from h where h.job_id = j.job_id group by 1) g),
        'cost', j.cost, 'standard', j.std, 'margin', j.income - j.cost, 'margin_pct', case when j.income > 0 then round((j.income - j.cost) / j.income * 100, 2) end, 'realization', erp.realization(j.income, j.std),
        -- lo facturado este mes frente a las horas que cubre, aunque sean de meses anteriores
        'billed', (select jsonb_build_object('amount', sum(z.amount), 'standard', sum(z.standard_amount), 'realization', erp.realization(sum(z.amount), sum(z.standard_amount))) from erp.job_bills z
          where z.job_id = j.job_id and z.bill_date between v_from and v_to having count(*) > 0)) order by b.sort, b.code), '[]'::jsonb) from j join erp.service_jobs b on b.id = j.job_id),
    (select coalesce(jsonb_agg(jsonb_build_object('partner_id', c.partner_id, 'customer', bp.name, 'jobs', c.jobs, 'jobs_en', c.jobs_en, 'income', c.income, 'hours', c.hours, 'cost', c.cost, 'standard', c.std,
        'margin', c.income - c.cost, 'margin_pct', case when c.income > 0 then round((c.income - c.cost) / c.income * 100, 2) end, 'realization', erp.realization(c.income, c.std)) order by c.income - c.cost desc, bp.name), '[]'::jsonb)
      from c left join erp.business_partners bp on bp.id = c.partner_id)
  into v_jobs, v_clients;
  select coalesce(sum(x.income), 0) as income, coalesce(sum(x.cost), 0) as cost, coalesce(sum(x.standard), 0) as std, coalesce(sum(x.income) filter (where x.kind = 'retainer'), 0) as retainers into t
  from jsonb_to_recordset(v_jobs) x(income numeric, cost numeric, standard numeric, kind text);

  return jsonb_build_object('year', p_year, 'month', p_month, 'grades', v_grades, 'jobs', v_jobs, 'clients', v_clients,
    'totals', jsonb_build_object('income', t.income, 'retainers', t.retainers, 'cost', t.cost, 'margin', t.income - t.cost, 'margin_pct', case when t.income > 0 then round((t.income - t.cost) / t.income * 100, 2) end,
      'standard', t.std, 'realization', erp.realization(t.income, t.std), 'available', v_hours, 'billable', v_bill, 'utilization', case when v_hours > 0 then round(v_bill / v_hours * 100, 2) end,
      'staff_cost', v_staff, 'overhead', v_over, 'operating_cost', v_staff + v_over, 'idle', v_staff + v_over - t.cost,
      'idle_share', case when t.income - t.cost > 0 then round((v_staff + v_over - t.cost) / (t.income - t.cost) * 100, 2) end,
      'others', v_result - t.income + v_staff + v_over, 'result', v_result,
      -- el coste de las personas aún no está en los libros: la estructura saldría negativa
      'missing_cost', v_op < v_staff));
end $function$
;
