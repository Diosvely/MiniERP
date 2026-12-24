-- =====================================================================
-- erp.calendar_year · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.calendar_year(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_year is null or p_year not between 2000 and 2100 then raise exception 'Choose the year'; end if;
  return (select jsonb_build_object('year', p_year, 'template', erp.flash_engine_of(p_company, p_year), 'settings', erp.flash_settings_of(p_company),
      'saved', bool_or(d.saved), 'days', jsonb_agg(jsonb_build_object('day', d.day, 'weight', d.weight, 'note', d.note) order by d.day))
    from erp.calendar_days(p_company, make_date(p_year, 1, 1), make_date(p_year, 12, 31)) d);
end $function$
;
