-- =====================================================================
-- erp.allotment_status · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.allotment_status(p_company uuid, p_date date, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date := date_trunc('month', p_month)::date; v jsonb; v_tot jsonb; v_days jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null or p_month is null then raise exception 'Choose the date and the month'; end if;
  with d as (select * from erp.allotment_days(p_company, p_date, f)),
  k as (select d.contract_id, sum(d.rooms) as allotted, sum(d.sold) as sold, sum(d.extra) as extra, sum(d.released) as released, sum(d.held) as held from d group by 1),
  n as (select d.day, sum(d.rooms) as rooms, sum(d.sold) as sold, sum(d.released) as released, sum(d.held) as held from d group by 1)
  select (select jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'partner_id', c.partner_id, 'partner', b.name, 'start_date', c.start_date, 'end_date', c.end_date, 'rooms', c.rooms, 'release_days', c.release_days, 'note', c.note,
            'first_release', c.start_date - c.release_days, 'last_release', c.end_date - c.release_days,
            'allotted', k.allotted, 'sold', k.sold, 'extra', k.extra, 'released', k.released, 'held', k.held, 'use_pct', round(100.0 * k.sold / nullif(k.allotted, 0), 2),
            'lines', (select jsonb_agg(jsonb_build_object('bundle', u.code, 'name', u.name, 'name_en', u.name_en, 'price', l.price) order by u.code) from erp.allotment_lines l join erp.bundles u on u.id = l.bundle_id where l.contract_id = c.id)) order by c.start_date, c.code)
          from k join erp.allotment_contracts c on c.id = k.contract_id join erp.business_partners b on b.id = c.partner_id),
         (select jsonb_build_object('allotted', coalesce(sum(k.allotted), 0), 'sold', coalesce(sum(k.sold), 0), 'extra', coalesce(sum(k.extra), 0), 'released', coalesce(sum(k.released), 0), 'held', coalesce(sum(k.held), 0),
            'use_pct', round(100.0 * sum(k.sold) / nullif(sum(k.allotted), 0), 2)) from k),
         (select jsonb_agg(jsonb_build_object('day', n.day, 'rooms', n.rooms, 'sold', n.sold, 'released', n.released, 'held', n.held) order by n.day) from n)
    into v, v_tot, v_days;
  return jsonb_build_object('date', p_date, 'month', f, 'contracts', coalesce(v, '[]'), 'total', v_tot, 'days', coalesce(v_days, '[]'));
end $function$
;
