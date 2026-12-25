-- =====================================================================
-- erp.save_booking_curve · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_booking_curve(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_days int := nullif(btrim(p->>'days_before'), '')::int; x record; n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the booking proportions of this company'; end if;
  if v_days is null or v_days not between 0 and 730 then raise exception 'Write how many days before the month (from 0 to 730)'; end if;
  if jsonb_typeof(p->'segments') is distinct from 'array' or jsonb_array_length(p->'segments') = 0 then raise exception 'Write the proportion of each segment'; end if;
  for x in select y->>'segment' as segment, round(nullif(btrim(y->>'pct'), '')::numeric, 2) as pct from jsonb_array_elements(p->'segments') y loop
    if x.segment is null or x.segment not in ('tour_operator', 'direct', 'online_agency', 'other') then raise exception 'Invalid segment: %', x.segment; end if;
    if x.pct is null or x.pct <= 0 or x.pct > 100 then raise exception 'The proportion goes from more than 0 to 100'; end if;
    insert into erp.booking_curves (company_id, segment, days_before, pct) values (v_company, x.segment, v_days, x.pct)
    on conflict (company_id, segment, days_before) do update set pct = excluded.pct;
    n := n + 1;
  end loop;
  return jsonb_build_object('saved', n);
end $function$
;
