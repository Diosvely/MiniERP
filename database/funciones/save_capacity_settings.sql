-- =====================================================================
-- erp.save_capacity_settings · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_capacity_settings(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; k jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  k := erp.capacity_settings_of(v_company, p - 'company_id');
  insert into erp.capacity_settings (company_id) values (v_company) on conflict do nothing;
  update erp.capacity_settings s set overtime_pct = r.overtime_pct, overtime_cap = r.overtime_cap, overtime_warn = r.overtime_warn, rest_hours = r.rest_hours, ss_pct = r.ss_pct, severance_days = r.severance_days,
    training_days = r.training_days, temp_wage = r.temp_wage, bonus_per_unit = r.bonus_per_unit from jsonb_populate_record(null::erp.capacity_settings, k) r where s.company_id = v_company;
  return k;
end $function$
;
