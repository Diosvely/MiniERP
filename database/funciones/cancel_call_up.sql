-- =====================================================================
-- erp.cancel_call_up · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cancel_call_up(p_activity uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare a erp.activity_periods; v_run date;
begin
  select * into a from erp.activity_periods where id = p_activity;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'Call-up not found (or no permission)'; end if;
  if a.status = 'cancelled' then raise exception 'This call-up is already cancelled'; end if;
  select max(x.period) into v_run from erp.payroll_runs x where x.company_id = a.company_id and x.status = 'posted' and x.kind = 'monthly' and x.period >= a.start_date;
  if v_run is not null then raise exception 'The payroll of % is already posted: the activity cannot change up to that month', to_char(v_run, 'MM/YYYY'); end if;
  update erp.activity_periods set status = 'cancelled' where id = a.id;
end $function$
;
