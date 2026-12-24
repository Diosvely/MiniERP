-- =====================================================================
-- erp.irpf_opening_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.irpf_opening_calc(p_employee uuid, p_year integer, p_months integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare e erp.employees; pr erp.irpf_params; f jsonb; q jsonb; v_total int; v_pct numeric;
begin
  select * into e from erp.employees where id = p_employee;
  select * into pr from erp.irpf_params where year = erp.payroll_rates_year(e.company_id, p_year, 'irpf');   -- v1.0.0
  if pr.year is null then raise exception 'There are no IRPF parameters for %: the withholding procedure changes each year and is not assumed', p_year; end if;
  if p_months not between 1 and 11 then raise exception 'The opening months must be between 1 and 11'; end if;
  f := erp.payslip_core(e.id, (make_date(p_year, p_months + 1, 1) + interval '1 month - 1 day')::date, true);
  v_total := erp.irpf_active_months(e.hire_date, e.end_date, p_year, 1, 12);
  q := erp.irpf_quota(pr, e, v_total * (f->>'taxable')::numeric, v_total * (f->>'ss_employee')::numeric);
  v_pct := erp.irpf_general_pct(pr, e, q);
  return jsonb_build_object('months', p_months, 'gross', p_months * (f->>'taxable')::numeric, 'ss', p_months * (f->>'ss_employee')::numeric,
    'irpf', p_months * round((f->>'taxable')::numeric * v_pct / 100, 2), 'irpf_pct', v_pct);
end $function$
;
