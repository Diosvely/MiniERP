-- =====================================================================
-- erp.hotel_kpis · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case 0142_recipes_accept_order 0143_hotel_bookings_daily_close 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_days int; v_facts erp.business_facts; v_av numeric; v_occ numeric; d jsonb; t jsonb;
  v_rooms_rev numeric := 0; v_fb_rev numeric := 0; v_fb_cost numeric := 0; v_staff numeric := 0; v_comm numeric := 0;
  v_rev numeric; v_gop numeric; v_rooms_cost numeric; v_undist numeric; v_ru numeric; v_rs numeric; v_rr numeric; v_ds numeric; v_dr numeric; v_norm numeric;   -- v1.6.0
  v_as numeric; v_an numeric; v_lead numeric; v_cn numeric; v_cut date; o jsonb;   -- v1.7.0
  v_tos uuid[]; w jsonb; ag record; v_al jsonb; v_pn numeric; v_ota numeric;   -- v1.8.0
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1;
  select * into v_facts from erp.business_facts where company_id = p_company and year = p_year and month = p_month;
  v_av := coalesce(v_facts.available_nights, v_facts.rooms * v_days);
  v_occ := coalesce(v_facts.occupied_nights, (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0)
             from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled')));
  d := erp.departmental_pl(p_company, p_year, p_month); t := d->'totals';
  v_rev := (t->>'operating_revenue')::numeric; v_gop := (t->>'gop')::numeric;
  select coalesce(sum((x->>'revenue')::numeric) filter (where x->>'role' = 'rooms'), 0),
         coalesce(sum((x->>'revenue')::numeric) filter (where x->>'role' = 'food_beverage'), 0)
    into v_rooms_rev, v_fb_rev from jsonb_array_elements(d->'departments') x;
  -- coste de lo vendido en alimentos y bebidas: compras y variación de existencias (60 y 61) del departamento
  select coalesce(sum((l->>'cost')::numeric), 0) into v_fb_cost from jsonb_array_elements(d->'departments') x,
    jsonb_array_elements(x->'lines') l where x->>'role' = 'food_beverage' and l->>'account_no' ~ '^6[01]';
  -- personal: sueldos, indemnizaciones y Seguridad Social de la empresa (640 a 644; las comidas de personal, 649, no)
  select coalesce(sum((l->>'cost')::numeric), 0) into v_staff from jsonb_array_elements(d->'departments') x,
    jsonb_array_elements(x->'lines') l where l->>'account_no' ~ '^64[0-4]';
  select coalesce(sum((l->>'cost')::numeric), 0) into v_comm from jsonb_array_elements(d->'departments') x,
    jsonb_array_elements(x->'lines') l where x->>'role' = 'rooms' and l->>'account_no' ~ '^623';
  -- v1.6.0 · los costes de Habitaciones y los no distribuidos; el escandallo de los paquetes con comida; la norma de pisos (ADR 0117)
  select coalesce(sum((x->>'costs')::numeric) filter (where x->>'role' = 'rooms'), 0) into v_rooms_cost from jsonb_array_elements(d->'departments') x;
  v_undist := -(t->>'undistributed')::numeric;
  select sum((q.v->>'units')::numeric), sum((q.v->>'standard')::numeric), sum((q.v->>'real')::numeric), sum((q.v->>'drink_standard')::numeric), sum((q.v->>'drink_real')::numeric) into v_ru, v_rs, v_rr, v_ds, v_dr
  from (select erp.recipe_variance(p_company, v_from, r.id) as v from erp.recipes r where r.company_id = p_company and r.bundle_id is not null and r.service_unit = 'person_day') q where (q.v->>'units')::numeric > 0;
  select n.units_per_hour into v_norm from erp.productivity_norms n where n.company_id = p_company and n.product_id is null and lower(n.post) in ('pisos', 'housekeeping') order by n.post desc limit 1;
  -- v1.7.0 · las reservas: estancia media y antelación (de lo que llega en el mes), anulaciones y lo que se veía el día 15 del mes anterior (ADR 0118)
  select sum(s.rooms), sum(s.rooms * (s.check_out - s.check_in)), sum(s.rooms * (s.check_in - s.booked_on)) into v_as, v_an, v_lead
  from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled') and s.check_in between v_from and v_to;
  select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0) into v_cn from erp.stays s where s.company_id = p_company and s.status = 'cancelled';
  v_cut := (v_from - interval '1 month')::date + 14; o := erp.on_the_books(p_company, v_cut, v_from);
  if (o->'total'->>'firm')::numeric = 0 then o := null; end if;
  -- v1.8.0 · los turoperadores (cupo, periodo medio de cobro y saldo vencido) y el peso del prepago en la agencia online (ADR 0119)
  select array_agg(distinct q.id) into v_tos from (select s.partner_id as id from erp.stays s where s.company_id = p_company and s.segment = 'tour_operator' union select c.partner_id from erp.allotment_contracts c where c.company_id = p_company) q;
  if v_tos is not null then
    w := erp.partners_collection(p_company, v_tos, v_to);
    select coalesce(sum(g.total - g.not_due), 0) as overdue, coalesce(sum(g.not_due), 0) as not_due, coalesce(sum(g.d1_30), 0) as d1, coalesce(sum(g.d31_60), 0) as d2, coalesce(sum(g.d61_90), 0) as d3, coalesce(sum(g.d90_plus), 0) as d4 into ag
    from erp.aging(p_company, 'sale', v_to) g where g.partner_id = any (v_tos);
  end if;
  select jsonb_build_object('allotted', sum(x.rooms), 'sold', sum(x.sold), 'released', sum(x.released)) into v_al from erp.allotment_days(p_company, v_to, v_from) x;
  select sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)) filter (where s.collect_model = 'virtual_card'), sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)) into v_pn, v_ota
  from erp.stays s where s.company_id = p_company and s.segment = 'online_agency' and s.status not in ('no_show', 'cancelled') and s.check_in <= v_to and s.check_out > v_from;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_days, 'template', 'hotel', 'counted', true,
    'facts', jsonb_build_object('rooms', v_facts.rooms, 'available', v_av, 'occupied', v_occ, 'revenue', v_rev, 'gop', v_gop,
                                'rooms_revenue', v_rooms_rev, 'fb_revenue', v_fb_rev, 'housekeeping_hours', v_facts.housekeeping_hours),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'occupancy', 'unit', 'pct', 'value', case when v_av > 0 then round(v_occ / v_av * 100, 2) end,
        'parts', jsonb_build_object('occupied', v_occ, 'available', v_av)),
      jsonb_build_object('code', 'adr', 'unit', 'eur', 'value', case when v_occ > 0 then round(v_rooms_rev / v_occ, 2) end,
        'parts', jsonb_build_object('rooms_revenue', v_rooms_rev, 'occupied', v_occ)),
      jsonb_build_object('code', 'revpar', 'unit', 'eur', 'value', case when v_av > 0 then round(v_rooms_rev / v_av, 2) end,
        'parts', jsonb_build_object('rooms_revenue', v_rooms_rev, 'available', v_av)),
      jsonb_build_object('code', 'goppar', 'unit', 'eur', 'value', case when v_av > 0 then round(v_gop / v_av, 2) end,
        'parts', jsonb_build_object('gop', v_gop, 'available', v_av)),
      jsonb_build_object('code', 'gop_margin', 'unit', 'pct', 'value', case when v_rev > 0 then round(v_gop / v_rev * 100, 2) end,
        'parts', jsonb_build_object('gop', v_gop, 'revenue', v_rev)),
      jsonb_build_object('code', 'fb_cost', 'unit', 'pct', 'value', case when v_fb_rev > 0 then round(v_fb_cost / v_fb_rev * 100, 2) end,
        'parts', jsonb_build_object('fb_cost', v_fb_cost, 'fb_revenue', v_fb_rev)),
      jsonb_build_object('code', 'staff_cost', 'unit', 'pct', 'value', case when v_rev > 0 then round(v_staff / v_rev * 100, 2) end,
        'parts', jsonb_build_object('staff', v_staff, 'revenue', v_rev)),
      jsonb_build_object('code', 'commissions', 'unit', 'pct', 'value', case when v_rooms_rev > 0 then round(v_comm / v_rooms_rev * 100, 2) end,
        'parts', jsonb_build_object('commissions', v_comm, 'rooms_revenue', v_rooms_rev)),
      jsonb_build_object('code', 'trevpar', 'unit', 'eur', 'value', case when v_av > 0 then round(v_rev / v_av, 2) end,
        'parts', jsonb_build_object('revenue', v_rev, 'available', v_av)),
      jsonb_build_object('code', 'cpor', 'unit', 'eur', 'value', case when v_occ > 0 then round(v_rooms_cost / v_occ, 2) end,
        'parts', jsonb_build_object('rooms_cost', v_rooms_cost, 'occupied', v_occ, 'commissions', v_comm)),
      jsonb_build_object('code', 'full_room_cost', 'unit', 'eur', 'value', case when v_occ > 0 then round((v_rooms_cost + v_undist) / v_occ, 2) end,
        'parts', jsonb_build_object('cpor', case when v_occ > 0 then round(v_rooms_cost / v_occ, 2) end, 'undistributed_room', case when v_occ > 0 then round(v_undist / v_occ, 2) end, 'undistributed', v_undist, 'occupied', v_occ)),
      jsonb_build_object('code', 'guest_cost', 'unit', 'eur', 'value', round(v_rr / v_ru, 2),
        'parts', jsonb_build_object('standard', round(v_rs / v_ru, 2), 'real', v_rr, 'units', v_ru)),
      jsonb_build_object('code', 'drink_cost', 'unit', 'eur', 'value', round(v_dr / v_ru, 2),
        'parts', jsonb_build_object('standard', round(v_ds / v_ru, 2), 'drink', v_dr, 'food', v_rr - v_dr, 'units', v_ru)),
      jsonb_build_object('code', 'rooms_hour', 'unit', 'count', 'value', round(v_occ / v_facts.housekeeping_hours, 2),
        'parts', jsonb_build_object('occupied', v_occ, 'hours', v_facts.housekeeping_hours, 'norm', v_norm, 'norm_hours', round(v_occ / v_norm, 2))),
      jsonb_build_object('code', 'avg_stay', 'unit', 'count', 'value', round(v_an / v_as, 2), 'parts', jsonb_build_object('nights', v_an, 'stays', v_as)),
      jsonb_build_object('code', 'lead_time', 'unit', 'days', 'value', round(v_lead / v_as, 1), 'parts', jsonb_build_object('stays', v_as, 'lead_days', v_lead)),
      jsonb_build_object('code', 'cancel_rate', 'unit', 'pct', 'value', round(100 * v_cn / nullif(v_occ + v_cn, 0), 2), 'parts', jsonb_build_object('cancelled', v_cn, 'occupied', v_occ)),
      jsonb_build_object('code', 'books_occupancy', 'unit', 'pct', 'value', o->'total'->'firm_pct', 'parts', jsonb_build_object('cut', v_cut, 'firm', o->'total'->'firm', 'available', v_av)),
      jsonb_build_object('code', 'forecast_occupancy', 'unit', 'pct', 'value', o->'total'->'forecast_pct', 'parts', jsonb_build_object('cut', v_cut, 'forecast', o->'total'->'forecast', 'available', v_av)))
    || case when v_al->>'allotted' is null then '[]'::jsonb else jsonb_build_array(
      jsonb_build_object('code', 'allotment_use', 'unit', 'pct', 'value', round(100 * (v_al->>'sold')::numeric / nullif((v_al->>'allotted')::numeric, 0), 2), 'parts', jsonb_build_object('sold', v_al->'sold', 'allotted', v_al->'allotted')),
      jsonb_build_object('code', 'released_nights', 'unit', 'count', 'value', v_al->'released', 'parts', jsonb_build_object('allotted', v_al->'allotted', 'sold', v_al->'sold'))) end
    || case when v_tos is null then '[]'::jsonb else jsonb_build_array(
      jsonb_build_object('code', 'operator_dso', 'unit', 'days', 'value', w->'dso', 'parts', jsonb_build_object('pending', w->'pending', 'invoiced', w->'invoiced', 'period_days', w->'days')),
      jsonb_build_object('code', 'operator_overdue', 'unit', 'eur', 'value', ag.overdue, 'parts', jsonb_build_object('d1_30', ag.d1, 'd31_60', ag.d2, 'd61_90', ag.d3, 'd90_plus', ag.d4, 'not_due', ag.not_due))) end
    || case when coalesce(v_ota, 0) = 0 then '[]'::jsonb else jsonb_build_array(
      jsonb_build_object('code', 'prepaid_share', 'unit', 'pct', 'value', round(100 * coalesce(v_pn, 0) / v_ota, 2), 'parts', jsonb_build_object('prepaid', coalesce(v_pn, 0), 'at_hotel', v_ota - coalesce(v_pn, 0), 'agency_nights', v_ota))) end);
end $function$
;
