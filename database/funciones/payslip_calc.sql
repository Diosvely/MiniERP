-- =====================================================================
-- erp.payslip_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0049_payroll 0116_payroll_agreement 0117_payroll_irpf   →   la vigente es la de 0117_payroll_irpf
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.payslip_calc(p_employee uuid, p_period date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
declare e erp.employees; c jsonb; ic jsonb; v_pct numeric; v_irpf numeric; v_base numeric;
begin
  select * into e from erp.employees where id = p_employee;
  c := erp.payslip_core(p_employee, p_period, false);
  v_base := (c->>'irpf_base')::numeric;
  if e.irpf_auto then
    ic := erp.irpf_compute(e, p_period, c);
    v_pct := (ic->>'pct')::numeric;
  else
    v_pct := e.irpf_pct;
  end if;
  v_irpf := round(v_base * v_pct / 100, 2);
  return (c - 'employer_lines') || jsonb_build_object('irpf_pct', v_pct, 'irpf', v_irpf, 'irpf_auto', e.irpf_auto, 'irpf_detail', ic,
    'irpf_quota', (ic->>'quota')::numeric,
    'net', (c->>'salary')::numeric + (c->>'extra_paid')::numeric - v_irpf - (c->>'ss_employee')::numeric,
    'lines', (c->'lines') || jsonb_build_array(jsonb_build_object('section', 'irpf', 'concept', 'irpf', 'base', v_base, 'pct', v_pct, 'amount', v_irpf))
             || (c->'employer_lines'));
end $function$
;
