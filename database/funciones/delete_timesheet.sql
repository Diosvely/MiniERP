-- =====================================================================
-- erp.delete_timesheet · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_timesheet(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.timesheets;
begin
  select * into v from erp.timesheets where id = nullif(btrim(p->>'id'), '')::uuid and company_id = (p->>'company_id')::uuid for update;
  if v.id is null or not erp.can_write(v.company_id) then raise exception 'Timesheet not found (or no permission)'; end if;
  if v.bill_id is not null then raise exception 'Those hours are already invoiced'; end if;
  perform erp.open_month_of(v.company_id, v.work_date);
  delete from erp.timesheets where id = v.id;
  return jsonb_build_object('hours', v.hours);
end $function$
;
