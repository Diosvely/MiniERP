-- =====================================================================
-- erp.flash_margin_forecast · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_margin_forecast(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare z record; v jsonb;
begin
  if p_date is null then raise exception 'Choose the day'; end if;
  select * into z from erp.flash_frame(p_company, p_date);
  with r as (select * from erp.flash_rows(p_company, z.engine, p_date, z.d, z.f, z.share) x where x.kind = 'margin'),
  c as (select r.metric, r.direction, min(r.sort) as sort, sum(r.plan) as plan, sum(r.actual) as actual, sum(r.forecast) as forecast, bool_or(r.basis = 'real') as has_real,
               jsonb_agg(jsonb_build_object('item', r.item, 'label', r.label, 'label_en', r.label_en, 'plan', r.plan, 'actual', r.actual, 'forecast', r.forecast, 'gap', r.forecast - r.plan, 'basis', r.basis, 'data_date', r.data_date) order by r.sort, r.label) as items
        from r group by r.metric, r.direction)
  select jsonb_build_object('date', p_date, 'data_date', z.d, 'month', z.f, 'engine', z.engine,
    'concepts', jsonb_agg(jsonb_build_object('metric', c.metric, 'direction', c.direction, 'plan', c.plan, 'actual', c.actual, 'forecast', c.forecast, 'gap', c.forecast - c.plan, 'basis', case when c.has_real then 'real' else 'plan' end, 'items', c.items) order by c.sort),
    'plan', sum(case c.direction when 'up' then c.plan else -c.plan end), 'forecast', sum(case c.direction when 'up' then c.forecast else -c.forecast end),
    'gap', sum(case c.direction when 'up' then c.forecast - c.plan else c.plan - c.forecast end)) into v from c;
  return v;
end $function$
;
