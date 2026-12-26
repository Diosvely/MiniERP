-- =====================================================================
-- erp.capacity_balance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_balance(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare c jsonb; v_posts jsonb; v_total jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  c := erp.capacity_core(p_company, coalesce(p_date, erp.flash_default_date(p_company)));
  if not (c->>'ready')::boolean then return c; end if;
  with p as (select o, x, (x->>'norm')::numeric as n, (x->>'real')::numeric as r, (x->>'capacity')::numeric as k from jsonb_array_elements(c->'posts') with ordinality q(x, o))
  select jsonb_agg(jsonb_build_object('post', x->>'post', 'label', x->>'label', 'label_en', x->>'label_en', 'left', (x->>'left')::numeric, 'people', x->'people', 'total', x->'total', 'capacity', round(k, 2),
      'norm', jsonb_build_object('hours', round(n, 2), 'missing', round(greatest(n - k, 0), 2), 'spare', round(greatest(k - n, 0), 2), 'hours_unit', round(n / nullif((x->>'left')::numeric, 0), 4)),
      'real', case when r is not null then jsonb_build_object('hours', round(r, 2), 'missing', round(greatest(r - k, 0), 2), 'spare', round(greatest(k - r, 0), 2), 'hours_unit', round(r / nullif((x->>'left')::numeric, 0), 4),
                'done', (x->>'done')::numeric, 'used', round((x->>'used')::numeric, 2)) end) order by o),
    -- las horas que le sobran a un puesto no tapan las que le faltan a otro
    jsonb_build_object('left', sum((x->>'left')::numeric), 'people', sum((x->>'people')::int), 'total', sum((x->>'total')::int), 'capacity', round(sum(k), 2),
      'norm', jsonb_build_object('hours', round(sum(n), 2), 'missing', round(sum(greatest(n - k, 0)), 2)),
      'real', case when count(r) = count(*) then jsonb_build_object('hours', round(sum(r), 2), 'missing', round(sum(greatest(r - k, 0)), 2)) end)
    into v_posts, v_total from p;
  return (c - 'posts' - 'people' - 'items' - 'pool' - 'seasonal') || case when c ? 'pool' then jsonb_build_object('pool', jsonb_array_length(c->'pool')) else '{}' end || jsonb_build_object('posts', v_posts, 'total', v_total,
    'absent', (select coalesce(jsonb_agg(jsonb_build_object('name', x->>'name', 'post', x->>'post', 'reason', x->>'reason', 'from', x->>'absent_from', 'to', x->>'absent_to', 'days', (x->>'absent')::int) order by x->>'absent_from', x->>'name'), '[]')
               from jsonb_array_elements(c->'people') x where (x->>'absent')::int > 0));
end $function$
;
