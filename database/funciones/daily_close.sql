-- =====================================================================
-- erp.daily_close · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.daily_close(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_stays jsonb; v_till jsonb; v_bank jsonb; d erp.daily_sales; b erp.daily_sales; z erp.daily_closes; v_expected numeric; v_received numeric; v_source text; r record; v_light text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  p_date := coalesce(p_date, erp.flash_default_date(p_company));
  select * into z from erp.daily_closes where company_id = p_company and close_date = p_date;
  -- 1. Las estancias: las noches dormidas hoy, frente a las que la contabilidad ya reconoce (facturadas o devengadas)
  if exists (select 1 from erp.stays where company_id = p_company) then
    select coalesce(sum(s.rooms), 0) as nights, coalesce(sum(s.rooms * s.price), 0) as amount, coalesce(sum(s.rooms) filter (where q.ok), 0) as posted, coalesce(sum(s.rooms * s.price) filter (where q.ok), 0) as posted_amount into r
    from erp.stays s cross join lateral (select s.status = 'invoiced' or exists (select 1 from erp.stay_accruals a where a.stay_id = s.id and a.reversal_entry_id is null and a.year = extract(year from p_date) and a.month = extract(month from p_date)) as ok) q
    where s.company_id = p_company and s.status not in ('no_show', 'cancelled') and s.check_in <= p_date and s.check_out > p_date;
    v_stays := jsonb_build_object('light', case when r.nights = r.posted then 'green' else 'amber' end, 'nights', r.nights, 'amount', r.amount, 'posted', r.posted, 'posted_amount', r.posted_amount, 'difference', r.nights - r.posted);
  else v_stays := jsonb_build_object('light', 'none', 'reason', 'no_stays'); end if;
  -- 2. La caja: lo vendido, frente a lo contado, la tarjeta y los intermediarios
  select * into d from erp.daily_sales where company_id = p_company and sale_date = p_date;
  if d.id is null then v_till := jsonb_build_object('light', 'none', 'reason', 'no_sales');
  else v_till := jsonb_build_object('light', case when d.cash_difference = 0 then 'green' else 'red' end, 'base', d.total_base, 'tax', d.total_tax, 'total', d.total, 'cash', d.cash, 'counted', d.cash_counted, 'card', d.card,
      'card_fee', d.card_fee, 'intermediary', d.intermediary, 'collected', d.cash_counted + d.card + d.intermediary, 'difference', d.cash_difference, 'account', case when d.cash_difference < 0 then '678' when d.cash_difference > 0 then '778' end); end if;
  -- 3. El banco: la tarjeta del día anterior con ventas, menos la comisión, es lo que entra hoy
  select * into b from erp.daily_sales where company_id = p_company and sale_date < p_date and sale_date >= p_date - 4 order by sale_date desc limit 1;
  if b.id is null or b.card = 0 then v_bank := jsonb_build_object('light', 'none', 'reason', 'no_card');
  else
    v_expected := b.card - b.card_fee; v_received := z.bank_received; v_source := 'typed';
    if v_received is null then
      select l.amount into v_received from erp.bank_statement_lines l where l.company_id = p_company and l.booking_date = p_date and l.amount = v_expected limit 1;
      v_source := 'statement';
    end if;
    v_bank := jsonb_build_object('light', case when v_received is null then 'none' when v_received = v_expected then 'green' else 'red' end, 'reason', case when v_received is null then 'not_written' end,
      'date', b.sale_date, 'card', b.card, 'fee', b.card_fee, 'expected', v_expected, 'received', v_received, 'difference', v_received - v_expected, 'source', case when v_received is not null then v_source end);
  end if;
  select x.k into v_light from unnest(array['red', 'amber', 'green', 'none']) with ordinality x(k, o) where x.k in (v_stays->>'light', v_till->>'light', v_bank->>'light') order by x.o limit 1;
  return jsonb_build_object('date', p_date, 'light', v_light, 'stays', v_stays, 'till', v_till, 'bank', v_bank, 'saved', z.close_date is not null, 'note', z.note,
    'last_date', (select max(sale_date) from erp.daily_sales where company_id = p_company), 'case', erp.hotel_front_state(p_company));
end $function$
;
