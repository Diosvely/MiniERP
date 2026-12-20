-- =====================================================================
-- erp.forecast_month_state · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0126_forecast_accuracy   →   la vigente es la de 0126_forecast_accuracy
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_month_state(p_company uuid, p_month date)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case
    when current_date <= (date_trunc('month', p_month) + interval '1 month - 1 day')::date then 'open'
    when not exists (select 1 from erp.payroll_runs r where r.company_id = p_company and r.kind = 'monthly' and r.status = 'posted'
                     and r.period = (date_trunc('month', p_month) + interval '1 month - 1 day')::date) then 'payroll'
    else 'closed' end;
$function$
;
