-- =====================================================================
-- erp.delete_production_report · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_production_report(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare n int;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  delete from erp.production_reports where company_id = p_company and report_date = p_date; get diagnostics n = row_count;
  if n = 0 then raise exception 'There is no report for that day'; end if;
  delete from erp.daily_costs where company_id = p_company and cost_date = p_date;
  return jsonb_build_object('date', p_date, 'products', n);
end $function$
;
