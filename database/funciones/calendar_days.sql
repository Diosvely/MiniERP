-- =====================================================================
-- erp.calendar_days · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.calendar_days(p_company uuid, p_from date, p_to date)
 RETURNS TABLE(day date, working boolean, weight numeric, note text, saved boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select t.day, coalesce(w.working, t.working), coalesce(w.weight, t.weight), case when w.day is null then t.note else w.note end, w.day is not null
  from generate_series(extract(year from p_from)::int, extract(year from p_to)::int) y
  cross join lateral erp.calendar_template(erp.flash_engine_of(p_company, y), y) t
  left join erp.work_calendars w on w.company_id = p_company and w.day = t.day
  where t.day between p_from and p_to;
$function$
;
