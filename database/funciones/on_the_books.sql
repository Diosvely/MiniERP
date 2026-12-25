-- =====================================================================
-- erp.on_the_books · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.on_the_books(p_company uuid, p_cut date, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date := date_trunc('month', p_month)::date; t date; v_days int; v_av numeric; v_plan numeric; v_seg jsonb; v_tot jsonb; v_days_j jsonb; v_open boolean; v_fc numeric; v_al jsonb; v_held numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_cut is null or p_month is null then raise exception 'Choose the cut-off date and the month'; end if;
  if p_cut > f then raise exception 'The cut-off date goes before the first arrivals of the month (%)', to_char(f, 'DD/MM/YYYY'); end if;
  t := (f + interval '1 month')::date - 1; v_days := f - p_cut;
  select coalesce(b.available_nights, b.rooms * (t - f + 1)) into v_av from erp.business_facts b where b.company_id = p_company and b.year = extract(year from f) and b.month = extract(month from f);
  -- sin la ficha de ese mes, las habitaciones de la última que haya
  if v_av is null then select b.rooms * (t - f + 1) into v_av from erp.business_facts b where b.company_id = p_company and b.rooms > 0 order by b.year desc, b.month desc limit 1; end if;
  v_plan := erp.plan_nights(p_company, extract(year from f)::int, extract(month from f)::int);
  with s as (
    select y.segment, y.check_in, y.price, y.rooms * erp.stay_nights_in(y.check_in, y.check_out, f, t) as n, y.status, y.booked_on, y.cancelled_on, y.bundle_id,
           coalesce(y.booked_on, y.check_in) < p_cut and (y.cancelled_on is null or y.cancelled_on >= p_cut) as firm,
           coalesce(y.booked_on, y.check_in) between p_cut - 7 and p_cut - 1 and (y.cancelled_on is null or y.cancelled_on >= p_cut) as pace
    from erp.stays y where y.company_id = p_company and y.status <> 'no_show' and y.check_in <= t and y.check_out > f),
  sh as (select b.id, coalesce(sum(y.standalone_price) filter (where q.role = 'rooms') / nullif(sum(y.standalone_price), 0), 1) as share
         from erp.bundles b join erp.bundle_parts y on y.bundle_id = b.id left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = y.account_id
         left join erp.departments q on q.id = ad.department_id where b.company_id = p_company group by b.id),
  g as (select s.segment, coalesce(sum(s.n) filter (where s.status <> 'cancelled'), 0) as final, coalesce(sum(s.n) filter (where s.firm), 0) as firm, coalesce(sum(s.n) filter (where s.pace), 0) as pace,
               coalesce(sum(s.n * s.price * coalesce(sh.share, 1)) filter (where s.firm), 0) as rooms_revenue, coalesce(sum(s.n * s.price) filter (where s.firm), 0) as revenue
        from s left join sh on sh.id = s.bundle_id group by s.segment),
  x as (select g.*, c.pct, c.days_before, erp.booking_forecast(g.firm, c.pct) as forecast from g left join lateral erp.booking_curve_at(p_company, g.segment, v_days) c on true),
  d as (select s.check_in, s.segment, sum(s.n) as n, sum(s.n) filter (where s.pace) as pace from s where s.firm and s.n > 0 group by 1, 2),
  a as (select greatest(d.check_in, f) as day, sum(d.n) as n, coalesce(sum(d.pace), 0) as pace, jsonb_object_agg(d.segment, d.n) as segs from d group by 1)
  select (select jsonb_agg(jsonb_build_object('segment', x.segment, 'final', x.final, 'firm', x.firm, 'pace', x.pace, 'pct', x.pct, 'curve_days', x.days_before, 'forecast', x.forecast,
            'share', round(100 * x.firm / nullif(x.final, 0), 2)) order by array_position(array['tour_operator', 'direct', 'online_agency', 'other'], x.segment)) from x),
         (select jsonb_build_object('final', coalesce(sum(x.final), 0), 'firm', coalesce(sum(x.firm), 0), 'pace', coalesce(sum(x.pace), 0), 'forecast', coalesce(sum(x.forecast), 0),
            'rooms_revenue', round(coalesce(sum(x.rooms_revenue), 0), 2), 'revenue', round(coalesce(sum(x.revenue), 0), 2), 'adr', round(sum(x.rooms_revenue) / nullif(sum(x.firm), 0), 2)) from x),
         (select jsonb_agg(jsonb_build_object('day', a.day, 'nights', a.n, 'pace', a.pace, 'segments', a.segs) order by a.day) from a),
         (select coalesce(bool_or(s.status in ('reserved', 'in_house')), true) from s)
    into v_seg, v_tot, v_days_j, v_open;
  v_fc := (v_tot->>'forecast')::numeric;
  -- v1.8.0 · el cupo de los turoperadores: lo que se les guarda no está libre; lo liberado, sí (ADR 0119)
  select jsonb_build_object('allotted', sum(x.rooms), 'sold', sum(x.sold), 'released', sum(x.released), 'held', sum(x.held)), coalesce(sum(x.held), 0) into v_al, v_held from erp.allotment_days(p_company, p_cut, f) x;
  return jsonb_build_object('cut', p_cut, 'month', f, 'month_end', t, 'days_before', v_days, 'available', v_av, 'segments', coalesce(v_seg, '[]'), 'arrivals', coalesce(v_days_j, '[]'), 'open', v_open,
    'allotment', case when (v_al->>'allotted')::numeric > 0 then v_al end, 'free', v_av - (v_tot->>'firm')::numeric - v_held,
    'total', v_tot || jsonb_build_object('firm_pct', round(100 * (v_tot->>'firm')::numeric / nullif(v_av, 0), 2), 'pace_pct', round(100 * (v_tot->>'pace')::numeric / nullif(v_av, 0), 2),
      'forecast_pct', round(100 * v_fc / nullif(v_av, 0), 2), 'final_pct', round(100 * (v_tot->>'final')::numeric / nullif(v_av, 0), 2)),
    'plan', v_plan, 'ratio', round(100 * v_fc / nullif(v_plan, 0), 2), 'light', erp.flash_light('up', round(100 * v_fc / nullif(v_plan, 0), 2)),
    'no_curve', (select coalesce(jsonb_agg(y->>'segment'), '[]') from jsonb_array_elements(coalesce(v_seg, '[]')) y where y->>'pct' is null));
end $function$
;
