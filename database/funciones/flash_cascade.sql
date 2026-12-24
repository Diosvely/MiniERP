-- =====================================================================
-- erp.flash_cascade · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_cascade(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare z record;
begin
  if p_date is null then raise exception 'Choose the day'; end if;
  select * into z from erp.flash_frame(p_company, p_date);
  return (select jsonb_build_object('date', p_date, 'data_date', z.d, 'month', z.f, 'engine', z.engine, 'metrics', coalesce(jsonb_agg(jsonb_build_object('metric', r.metric, 'item', r.item, 'label', r.label, 'label_en', r.label_en,
      'direction', r.direction, 'mode', r.mode, 'unit', r.unit, 'causes', r.causes, 'total', q.total) order by r.sort, r.label), '[]'))
    from erp.flash_rows(p_company, z.engine, p_date, z.d, z.f, z.share) r
    cross join lateral (select sum((c->>'amount')::numeric) filter (where c->>'cause' <> 'reason') as total from jsonb_array_elements(r.causes) c) q
    where r.kind = 'metric' and jsonb_array_length(coalesce(r.causes, '[]')) > 0);
end $function$
;
