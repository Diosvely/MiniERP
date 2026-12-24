-- =====================================================================
-- erp.flash_frame · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_frame(p_company uuid, p_date date)
 RETURNS TABLE(engine text, d date, f date, t date, elapsed numeric, remaining numeric, days_done integer, days_left integer, share numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  d := p_date - 1; f := date_trunc('month', d)::date; t := (f + interval '1 month')::date - 1; engine := erp.flash_engine_of(p_company, extract(year from f)::int);
  if not (case when engine = 'factory' then exists (select 1 from erp.flash_factory_plan(p_company, extract(year from f)::int, extract(month from f)::int) x where x.kind = 'product')
              else exists (select 1 from erp.flash_model_lines(p_company, extract(year from f)::int, extract(month from f)::int)) end) then
    raise exception 'There is no plan for %: the daily plan comes from the monthly one', to_char(f, 'MM/YYYY'); end if;
  select coalesce(sum(c.weight) filter (where c.day <= flash_frame.d), 0), coalesce(sum(c.weight) filter (where c.day > flash_frame.d), 0),
         count(*) filter (where c.weight > 0 and c.day <= flash_frame.d), count(*) filter (where c.weight > 0 and c.day > flash_frame.d)
    into elapsed, remaining, days_done, days_left from erp.calendar_days(p_company, f, t) c;
  if elapsed + remaining = 0 then raise exception 'The calendar of % has no working days', to_char(f, 'MM/YYYY'); end if;
  share := elapsed / (elapsed + remaining);
  return next;
end $function$
;
