-- =====================================================================
-- erp.employee_productivity_bonus · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.employee_productivity_bonus(p_employee uuid, p_period date)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid;
begin
  select w.company_id into v_company from erp.workforce_people w join erp.capacity_settings s on s.company_id = w.company_id and s.bonus_per_unit > 0 where w.employee_id = p_employee;
  if v_company is null or not erp.can_read(v_company) or not exists (select 1 from erp.production_reports r where r.company_id = v_company and r.report_date between date_trunc('month', p_period)::date and p_period) then return 0; end if;
  return coalesce((select (x->>'amount')::numeric from jsonb_array_elements(erp.productivity_bonus(v_company, p_period)->'people') x where (x->>'employee_id')::uuid = p_employee), 0);
end $function$
;
