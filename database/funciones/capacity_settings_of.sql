-- =====================================================================
-- erp.capacity_settings_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_settings_of(p_company uuid, p_params jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v jsonb; k text; n numeric;
begin
  select to_jsonb(s) - 'company_id' into v from erp.capacity_settings s where s.company_id = p_company;
  v := coalesce(v, '{"overtime_pct": 125, "overtime_cap": 80, "overtime_warn": 70, "rest_hours": 12, "ss_pct": null, "severance_days": 12, "training_days": 1, "temp_wage": null, "bonus_per_unit": 0}');
  for k in select jsonb_object_keys(coalesce(p_params, '{}')) loop
    if not v ? k then raise exception 'Unknown capacity parameter: %', k; end if;
  end loop;
  v := v || coalesce(p_params, '{}');
  for k in select jsonb_object_keys(v) loop
    n := (v->>k)::numeric;
    if (n is null and k not in ('ss_pct', 'temp_wage')) or n < 0
       or (k = 'overtime_pct' and n not between 100 and 400) or (k = 'overtime_cap' and n > 80) or (k = 'rest_hours' and n not between 12 and 24)
       or (k = 'ss_pct' and n > 100) or (k = 'severance_days' and n > 60) or (k = 'training_days' and (n > 30 or n <> trunc(n))) then
      raise exception 'Capacity parameter out of range: %', k; end if;
  end loop;
  if (v->>'overtime_warn')::numeric > (v->>'overtime_cap')::numeric then raise exception 'Capacity parameter out of range: %', 'overtime_warn'; end if;
  return v;
end $function$
;
