-- =====================================================================
-- erp.withholding_summary · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0018_withholding_exempt 0050_payroll_integration 0117_payroll_irpf 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.withholding_summary(p_company uuid, p_year integer, p_quarter integer)
 RETURNS TABLE(side text, form text, withholding_code text, rate_pct numeric, recipients integer, base numeric, amount numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select x.side, x.form, x.withholding_code, x.rate_pct, count(distinct x.recipient_key)::int, sum(x.base), sum(x.amount)
  from erp.withholding_events(p_company) x
  where x.event_date between erp.quarter_start(p_year, p_quarter) and erp.quarter_end(p_year, p_quarter)
  group by x.side, x.form, x.withholding_code, x.rate_pct
  order by x.side desc, x.form, (x.withholding_code = 'payroll') desc, x.withholding_code;
$function$
;
