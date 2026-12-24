-- =====================================================================
-- erp.calendar_default · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.calendar_default(p_company uuid, p_year integer, p_template text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_template text := coalesce(nullif(btrim(p_template), ''), erp.flash_engine_of(p_company, p_year)); n int;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_year is null or p_year not between 2000 and 2100 then raise exception 'Choose the year'; end if;
  if v_template not in ('factory', 'retail', 'online', 'hotel', 'services', 'construction') then raise exception 'Unknown calendar template: %', v_template; end if;
  delete from erp.work_calendars where company_id = p_company and day between make_date(p_year, 1, 1) and make_date(p_year, 12, 31);
  insert into erp.work_calendars (company_id, day, working, weight, note) select p_company, t.day, t.working, t.weight, t.note from erp.calendar_template(v_template, p_year) t;
  select count(*) into n from erp.work_calendars where company_id = p_company and working and day between make_date(p_year, 1, 1) and make_date(p_year, 12, 31);
  return jsonb_build_object('year', p_year, 'template', v_template, 'working_days', n);
end $function$
;
