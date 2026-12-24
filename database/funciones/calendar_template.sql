-- =====================================================================
-- erp.calendar_template · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.calendar_template(p_template text, p_year integer)
 RETURNS TABLE(day date, working boolean, weight numeric, note text)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select q.d, q.w > 0, q.w, case when q.w = 0 or p_template = 'retail' then q.name end
  from (select g::date as d, h.name,
          case when p_template in ('online', 'hotel') then 1.0
               when p_template = 'retail' then case when to_char(g, 'MM-DD') in ('01-01', '12-25') then 0.0 when extract(isodow from g) = 6 then 1.3 else 1.0 end
               when extract(isodow from g) > 5 or h.day is not null then 0.0 else 1.0 end as w
        from generate_series(make_date(p_year, 1, 1)::timestamp, make_date(p_year, 12, 31)::timestamp, interval '1 day') g
        left join erp.calendar_holidays(p_year) h on h.day = g::date) q;
$function$
;
