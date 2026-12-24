-- =====================================================================
-- erp.save_flash_settings · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_flash_settings(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; s erp.flash_settings;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  s.green_min := (p->>'green_min')::numeric; s.amber_min := (p->>'amber_min')::numeric; s.cost_green := (p->>'cost_green')::numeric; s.cost_red := (p->>'cost_red')::numeric;
  if s.green_min is null or s.amber_min is null or s.cost_green is null or s.cost_red is null or s.amber_min <= 0 or s.amber_min >= s.green_min or s.green_min > 100
     or s.cost_green < 100 or s.cost_green >= s.cost_red or s.cost_red > 1000 then
    raise exception 'The thresholds are not in order: amber below green, and green below red for costs'; end if;
  insert into erp.flash_settings (company_id, green_min, amber_min, cost_green, cost_red) values (v_company, s.green_min, s.amber_min, s.cost_green, s.cost_red)
  on conflict (company_id) do update set green_min = excluded.green_min, amber_min = excluded.amber_min, cost_green = excluded.cost_green, cost_red = excluded.cost_red;
  return jsonb_build_object('green_min', s.green_min, 'amber_min', s.amber_min, 'cost_green', s.cost_green, 'cost_red', s.cost_red);
end $function$
;
