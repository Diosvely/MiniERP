-- =====================================================================
-- erp.daily_plan · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.daily_plan(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare z record; v jsonb;
begin
  if p_date is null then raise exception 'Choose the day'; end if;
  select * into z from erp.flash_frame(p_company, date_trunc('month', p_date)::date + 1);
  with days as (select c.day, c.weight, sum(c.weight) over () as total, c.day = max(c.day) filter (where c.weight > 0) over () as last from erp.calendar_days(p_company, z.f, z.t) c),
  rows as (select r.kind, r.metric, r.item, r.label, r.label_en, r.sort, r.unit, coalesce(r.plan, 0) as plan from erp.flash_rows(p_company, z.engine, z.d + 1, z.d, z.f, z.share) r where (r.kind = 'metric' and r.mode = 'flow') or r.kind = 'margin'),
  parts as (select r.*, x.day, case when x.last then r.plan - coalesce(sum(round(r.plan * x.weight / x.total, 2)) filter (where not x.last) over (partition by r.kind, r.metric, r.item), 0) else round(r.plan * x.weight / x.total, 2) end as v from rows r cross join days x)
  select jsonb_build_object('month', z.f, 'engine', z.engine, 'days', (select jsonb_agg(jsonb_build_object('day', x.day, 'weight', x.weight) order by x.day) from days x),
    'rows', (select jsonb_agg(q.j order by q.kind desc, q.sort, q.label) from (select p.kind, p.sort, p.label,
       jsonb_build_object('kind', p.kind, 'metric', p.metric, 'item', p.item, 'label', p.label, 'label_en', p.label_en, 'unit', p.unit, 'plan', p.plan, 'days', jsonb_agg(p.v order by p.day)) as j
       from parts p group by p.kind, p.metric, p.item, p.label, p.label_en, p.sort, p.unit, p.plan) q)) into v;
  return v;
end $function$
;
