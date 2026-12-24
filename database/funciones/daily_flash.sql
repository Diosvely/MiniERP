-- =====================================================================
-- erp.daily_flash · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.daily_flash(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare z record; v_date date; k jsonb; v jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  v_date := coalesce(p_date, erp.flash_default_date(p_company)); k := erp.flash_settings_of(p_company);
  select * into z from erp.flash_frame(p_company, v_date);
  with r as (select * from erp.flash_rows(p_company, z.engine, v_date, z.d, z.f, z.share)),
  m as (select r.*, case r.mode when 'flow' then erp.flash_pace(r.plan, r.actual, z.elapsed, z.remaining) end as p,
               -- un coste en horas o en kilos se mira también en euros: gana la peor de las dos lecturas
               case when z.engine = 'factory' and r.metric in ('hours', 'material') then round(100 * e.actual / nullif(e.plan * z.share, 0), 2) end as eur_ratio
        from r left join r e on e.kind = 'margin' and e.item = r.item and e.metric = case r.metric when 'hours' then 'labour' when 'material' then 'materials' end where r.kind = 'metric'),
  q as (select m.*, case when m.actual is null then null when m.mode = 'flow' then (m.p->>'compliance')::numeric
                         when m.plan = 0 then case when m.actual > 0 then 999 else 100 end else round(100 * m.actual / m.plan, 2) end as ratio from m),
  w as (select q.*, erp.flash_light(q.direction, case when q.direction = 'down' then greatest(q.ratio, q.eur_ratio) else q.ratio end, (k->>'green_min')::numeric, (k->>'amber_min')::numeric, (k->>'cost_green')::numeric, (k->>'cost_red')::numeric) as light from q)
  select jsonb_agg(jsonb_build_object('metric', w.metric, 'item', w.item, 'label', w.label, 'label_en', w.label_en, 'direction', w.direction, 'mode', w.mode, 'unit', w.unit, 'plan', w.plan, 'actual', w.actual, 'pace', w.p,
      'ratio', case when w.plan <> 0 or w.actual = 0 then w.ratio end, 'eur_ratio', w.eur_ratio, 'light', w.light, 'data_date', w.data_date, 'late', w.data_date > v_date, 'old', w.data_date < z.f,
      'has_causes', jsonb_array_length(coalesce(w.causes, '[]')) > 0)
    order by array_position(array['red', 'amber', 'green', 'none'], w.light), w.sort, w.label) into v from w;
  return jsonb_build_object('date', v_date, 'data_date', z.d, 'month', z.f, 'engine', z.engine, 'default_date', erp.flash_default_date(p_company), 'settings', k,
    'days', jsonb_build_object('done', z.days_done, 'left', z.days_left, 'elapsed', z.elapsed, 'remaining', z.remaining),
    'metrics', coalesce(v, '[]'), 'lights', (select jsonb_object_agg(c.k, (select count(*) from jsonb_array_elements(coalesce(v, '[]')) y where y->>'light' = c.k)) from unnest(array['red', 'amber', 'green', 'none']) c(k)));
end $function$
;
