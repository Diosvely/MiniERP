-- =====================================================================
-- erp.booking_screen · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.booking_screen(p_company uuid, p_cut date DEFAULT NULL::date, p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  f := date_trunc('month', coalesce(p_month, erp.flash_default_date(p_company)))::date; p_month := f; p_cut := coalesce(p_cut, (f - interval '1 month')::date + 14);
  return erp.on_the_books(p_company, p_cut, p_month) || jsonb_build_object(
    'operations', erp.forecast_to_operations(p_company, p_cut, p_month), 'policy', erp.stay_policy_of(p_company),
    'curves', (select coalesce(jsonb_agg(jsonb_build_object('segment', c.segment, 'days_before', c.days_before, 'pct', c.pct) order by c.segment, c.days_before desc), '[]') from erp.booking_curves c where c.company_id = p_company),
    'saved', (select jsonb_build_object('cut', o.cut_date, 'nights', o.nights, 'use_in_plan', o.use_in_plan) from erp.operation_forecasts o where o.company_id = p_company and o.month = f),
    'cancelled', (select jsonb_build_object('nights', coalesce(sum(q.n) filter (where q.status = 'cancelled'), 0), 'rate', coalesce(round(100.0 * sum(q.n) filter (where q.status = 'cancelled') / nullif(sum(q.n), 0), 2), 0))
      from (select s.status, s.rooms * erp.stay_nights_in(s.check_in, s.check_out, f, (f + interval '1 month')::date - 1) as n from erp.stays s where s.company_id = p_company and s.status <> 'no_show') q),
    'case', erp.hotel_front_state(p_company));
end $function$
;
