-- =====================================================================
-- erp.save_calendar_day · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_calendar_day(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(p->>'date', '')::date; v_weight numeric := nullif(btrim(p->>'weight'), '')::numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'Choose the day'; end if;
  if v_weight is null or v_weight < 0 or v_weight > 10 then raise exception 'The weight of a day goes from 0 to 10'; end if;
  insert into erp.work_calendars (company_id, day, working, weight, note) values (v_company, v_date, round(v_weight, 2) > 0, round(v_weight, 2), left(nullif(btrim(p->>'note'), ''), 100))
  on conflict (company_id, day) do update set working = excluded.working, weight = excluded.weight, note = excluded.note;
  return jsonb_build_object('date', v_date, 'weight', round(v_weight, 2));
end $function$
;
