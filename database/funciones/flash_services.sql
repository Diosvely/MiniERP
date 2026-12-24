-- =====================================================================
-- erp.flash_services · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_services(p_company uuid, p_date date, d date, f date, s numeric)
 RETURNS TABLE(kind text, metric text, item text, label text, label_en text, sort integer, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r record; b erp.budget_models; h jsonb; v_y int := extract(year from f); v_m int := extract(month from f); v_end date := (f + interval '1 month')::date - 1; v_last date; v_plan numeric; v_due numeric; v_det jsonb; v_std numeric; v_disc numeric;
begin
  select * into b from erp.budget_models where company_id = p_company and year = v_y; h := b.assumptions;
  select max(t.work_date) into v_last from erp.timesheets t where t.company_id = p_company and t.work_date between f and d;
  for r in select distinct on (c.code) c.code, c.name, c.name_en, c.sort, (erp.rate_at(p_company, c.code, d)).standard_rate as rate from erp.rate_cards c where c.company_id = p_company order by c.code, c.valid_from desc loop
    v_plan := (b.daily->'grades'->r.code->>(v_m - 1))::numeric; continue when v_plan is null;
    return query select 'metric', 'grade_hours', r.code, r.name, r.name_en, 300 + r.sort, 'up', 'flow', 'h', v_plan, case when v_last is not null then q.n end, null::numeric, v_last, null::text,
      case when v_last is not null then jsonb_build_array(erp.flash_cause('volume', (q.n - v_plan * s) * r.rate, array[q.n, round(v_plan * s, 2), r.rate])) end
      from (select coalesce(sum(t.hours), 0) as n from erp.timesheets t join erp.service_staff w on w.id = t.staff_id where t.company_id = p_company and w.grade = r.code and t.billable and t.work_date between f and d) q;
  end loop;
  -- la realización: lo cobrado ÷ lo que valen sus horas a tarifa. Solo se sabe al facturar: la última factura del mes o, si no, la anterior
  for r in select j.code, j.name, j.name_en, j.sort, x.* from erp.service_jobs j
           join lateral (select k.bill_date, k.standard_amount, k.amount from erp.job_bills k where k.job_id = j.id and k.bill_date between f - interval '1 month' and v_end order by k.bill_date desc limit 1) x on true
           where j.company_id = p_company and j.kind = 'hourly' and x.standard_amount > 0 order by j.sort loop
    v_plan := coalesce((b.daily->'realization'->>r.code)::numeric, erp.budget_at(h->'realization', extract(month from r.bill_date)::int, 100));
    return query select 'metric', 'realization', r.code, r.name, r.name_en, 100 + r.sort, 'up', 'level', 'pct', v_plan, round(100 * r.amount / r.standard_amount, 2), null::numeric, r.bill_date, null::text,
      jsonb_build_array(erp.flash_cause('discount', r.amount - r.standard_amount * v_plan / 100, array[r.amount, round(r.standard_amount * v_plan / 100, 2)]));
  end loop;
  -- lo vencido y sin cobrar a ayer, sin lo que ya está deteriorado
  select coalesce(sum(q.v), 0), jsonb_agg(erp.flash_cause('customer', q.v, null, q.name) order by q.v desc) into v_due, v_det
  from (select o.partner_name as name, sum(o.pending) as v from erp.open_items(p_company, d) o where o.invoice_type = 'sale' and o.pending > 0 and o.due_date <= d
          and not exists (select 1 from erp.receivable_impairments z where z.invoice_id = o.invoice_id and z.impair_date <= d and (z.end_date is null or z.end_date > d)) group by o.partner_name) q;
  return query select 'metric', 'overdue', 'all', 'Vencido y sin cobrar', 'Overdue and not collected', 200, 'down', 'level', 'eur', 0::numeric, v_due, null::numeric, d, null::text, coalesce(v_det, '[]');

  select coalesce(sum(k.amount - k.standard_amount * coalesce((b.daily->'realization'->>j.code)::numeric, erp.budget_at(h->'realization', v_m, 100)) / 100), 0) into v_disc
  from erp.job_bills k join erp.service_jobs j on j.id = k.job_id where k.company_id = p_company and k.bill_date between f and v_end;
  select round(sum(t.hours * (erp.rate_at(p_company, w.grade, t.work_date)).standard_rate * coalesce((b.daily->'realization'->>j.code)::numeric, erp.budget_at(h->'realization', v_m, 100)) / 100), 2) into v_std
  from erp.timesheets t join erp.service_jobs j on j.id = t.job_id join erp.service_staff w on w.id = t.staff_id where t.company_id = p_company and j.kind = 'hourly' and t.billable and t.work_date between f and d;
  return query select 'margin', l.concept, coalesce(l.label, 'all'), l.label, l.label_en, 100 + l.sort, 'up', null::text, 'eur', l.amount, case when l.concept = 'hours' then v_std end,
    round(case when l.concept = 'hours' and v_std is not null then v_std + l.amount * (1 - s) else l.amount end, 2), v_last, case when l.concept = 'hours' and v_std is not null then 'real' else 'plan' end, null::jsonb
    from erp.flash_model_lines(p_company, v_y, v_m) l where l.section = 'income';
  if round(v_disc, 2) <> 0 then
    return query select 'margin', 'billing_difference', 'all', null::text, null::text, 300, 'up', null::text, 'eur', 0::numeric, round(v_disc, 2), round(v_disc, 2), v_end, 'real', null::jsonb;
  end if;
  -- el riesgo de no cobrar: lo vencido a ayer y lo que ya se ha deteriorado en el mes
  v_due := v_due + (select coalesce(sum(z.amount), 0) from erp.receivable_impairments z where z.company_id = p_company and z.impair_date between f and d and (z.end_date is null or z.end_date > d));
  if v_due > 0 then
    return query select 'margin', 'overdue_risk', 'all', null::text, null::text, 400, 'down', null::text, 'eur', 0::numeric, v_due, v_due, d, 'real', null::jsonb;
  end if;
end $function$
;
