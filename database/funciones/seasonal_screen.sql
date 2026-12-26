-- =====================================================================
-- erp.seasonal_screen · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.seasonal_screen(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the day'; end if;
  select coalesce(jsonb_agg(erp.seniority(e.id, p_date) || jsonb_build_object('code', e.code, 'hire_date', e.hire_date, 'end_date', e.end_date, 'agreement_group', e.agreement_group,
      'group_name', (select g.name from erp.agreement_groups g join erp.labor_agreements a on a.id = g.agreement_id where a.company_id = p_company and g.code = e.agreement_group order by a.year desc limit 1),
      'month_pay', erp.agreement_month_pay(e, p_date),
      'active', erp.activity_days(e.id, p_date, p_date) = 1,
      'current', (select to_jsonb(x) from erp.activity_periods x where x.employee_id = e.id and x.status <> 'cancelled' and x.start_date <= p_date and coalesce(x.end_date, p_date) >= p_date limit 1),
      'next', (select to_jsonb(x) from erp.activity_periods x where x.employee_id = e.id and x.status <> 'cancelled' and x.start_date > p_date order by x.start_date limit 1),
      'periods', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'notice_date', x.notice_date, 'start_date', x.start_date, 'end_date', x.end_date, 'status', x.status, 'out_of_order', x.out_of_order,
          -- anular solo se puede antes de la primera nómina de ese periodo
          'cancellable', x.status <> 'cancelled' and not exists (select 1 from erp.payroll_runs r where r.company_id = p_company and r.status = 'posted' and r.kind = 'monthly' and r.period >= x.start_date)) order by x.start_date desc, x.created_at desc), '[]')
        from erp.activity_periods x where x.employee_id = e.id))
      order by coalesce(e.seniority_date, e.hire_date), e.code), '[]') into v
  from erp.employees e where e.company_id = p_company and e.hire_date <= p_date and coalesce(e.end_date, p_date) >= p_date;
  return jsonb_build_object('date', p_date, 'people', v,
    'last_payroll', (select max(r.period) from erp.payroll_runs r where r.company_id = p_company and r.status = 'posted' and r.kind = 'monthly'));
end $function$
;
