-- =====================================================================
-- erp.stay_cancel_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stay_cancel_preview(p_stay uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare s erp.stays; k jsonb; v_left int; v_kind text; v_tax numeric := 0; v_taxed boolean; v_dep numeric;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_read(s.company_id) then raise exception 'Unknown stay'; end if;
  if s.status = 'cancelled' then raise exception 'Stay % is already cancelled', s.code; end if;
  if s.status = 'invoiced' then raise exception 'Stay % is already invoiced: it cannot be cancelled', s.code; end if;
  if s.status = 'no_show' then raise exception 'Stay % is already a no-show', s.code; end if;
  if s.status <> 'reserved' then raise exception 'Only a reservation can be cancelled (stay % is %)', s.code, s.status; end if;
  if p_date is null then raise exception 'Choose the date of the cancellation'; end if;
  if p_date < coalesce(s.booked_on, p_date) then raise exception 'The cancellation cannot be earlier than the booking (%)', to_char(s.booked_on, 'DD/MM/YYYY'); end if;
  if p_date < s.deposit_date then raise exception 'The cancellation cannot be earlier than the deposit (%)', to_char(s.deposit_date, 'DD/MM/YYYY'); end if;
  if p_date > s.check_in then raise exception 'From the check-in date on it is a no-show, not a cancellation (%)', to_char(s.check_in, 'DD/MM/YYYY'); end if;
  k := erp.stay_policy_of(s.company_id); v_left := s.check_in - p_date; v_dep := s.deposit;
  -- el depósito cobrado antes de la v0.94.0 entró sin impuesto: no hay nada que rectificar
  v_taxed := s.deposit_invoice_id is not null or s.deposit_entry_id is null;
  if v_dep > 0 and v_taxed then select round(v_dep * c.rate_pct / 100, 2) into v_tax from erp.tax_codes c where c.code = s.tax_code; end if;
  v_kind := case when v_dep = 0 then 'free' when v_left > (k->>'refund_days')::int then 'refunded' else 'retained' end;
  return jsonb_build_object('stay_id', s.id, 'code', s.code, 'segment', s.segment, 'date', p_date, 'check_in', s.check_in, 'days_left', v_left, 'refund_days', (k->>'refund_days')::int,
    'nights', s.rooms * (s.check_out - s.check_in), 'cancellation', v_kind, 'deposit', v_dep, 'tax', v_tax, 'taxed', v_taxed,
    'retained', case when v_kind = 'retained' then v_dep else 0 end, 'refund', case v_kind when 'refunded' then v_dep + v_tax when 'retained' then v_tax else 0 end);
end $function$
;
