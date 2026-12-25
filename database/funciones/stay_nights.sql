-- =====================================================================
-- erp.stay_nights · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case 0143_hotel_bookings_daily_close 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stay_nights(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date; v_facts erp.business_facts;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select * into v_facts from erp.business_facts where company_id = p_company and year = p_year and month = p_month;
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', v_to - v_from + 1, 'rooms', v_facts.rooms,
    'available', coalesce(v_facts.available_nights, v_facts.rooms * (v_to - v_from + 1)),
    'stays', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'segment', s.segment, 'bundle', b.code,
                 'bundle_name', b.name, 'bundle_name_en', b.name_en, 'partner', bp.name, 'check_in', s.check_in, 'check_out', s.check_out,
                 'rooms', s.rooms, 'price', s.price, 'nights', s.rooms * (s.check_out - s.check_in),
                 'nights_month', s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to),
                 'amount', s.rooms * (s.check_out - s.check_in) * s.price, 'deposit', s.deposit, 'status', s.status,
                 'booked_on', s.booked_on, 'cancelled_on', s.cancelled_on, 'cancellation', s.cancellation,   -- v1.7.0
                 'collect_model', s.collect_model, 'public_price', s.public_price, 'commission_pct', s.commission_pct,   -- v1.8.0
                 'invoice_no', i.invoice_no, 'invoice_date', i.invoice_date,
                 'accrued', (select a.amount from erp.stay_accruals a where a.stay_id = s.id and a.year = p_year and a.month = p_month),
                 'accrual_reversed', (select a.reversal_entry_id is not null from erp.stay_accruals a where a.stay_id = s.id and a.year = p_year and a.month = p_month))
                 order by s.check_in, s.code)
               from erp.stays s join erp.bundles b on b.id = s.bundle_id join erp.business_partners bp on bp.id = s.partner_id
               left join erp.invoices i on i.id = s.invoice_id
               where s.company_id = p_company and s.check_in <= v_to and (s.check_out > v_from
                 or (s.invoice_id is not null and i.invoice_date between v_from and v_to))), '[]'::jsonb),
    'by_segment', coalesce((select jsonb_agg(jsonb_build_object('segment', x.segment, 'nights', x.nights, 'amount', x.amount) order by x.segment)
               from (select s.segment, sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)) as nights,
                            sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to) * s.price) as amount
                     from erp.stays s where s.company_id = p_company and s.status not in ('no_show', 'cancelled')
                       and erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to) > 0 group by s.segment) x), '[]'::jsonb),
    'occupied', (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0) from erp.stays s
                 where s.company_id = p_company and s.status not in ('no_show', 'cancelled')),
    'no_shows', (select jsonb_build_object('count', count(*), 'retained', coalesce(sum(s.deposit), 0)) from erp.stays s
                 where s.company_id = p_company and s.status = 'no_show' and s.check_in between v_from and v_to),
    'cancelled', (select jsonb_build_object('count', count(*), 'nights', coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, v_from, v_to)), 0),   -- v1.7.0
                   'retained', coalesce(sum(s.deposit) filter (where s.cancellation = 'retained'), 0), 'refunded', coalesce(sum(s.deposit) filter (where s.cancellation = 'refunded'), 0)) from erp.stays s
                 where s.company_id = p_company and s.status = 'cancelled' and s.check_in <= v_to and s.check_out > v_from),
    -- v1.7.0: las reservas que aún no han llegado, sea cual sea el mes: desde aquí se anulan
    'upcoming', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'segment', s.segment, 'partner', bp.name, 'check_in', s.check_in, 'check_out', s.check_out, 'rooms', s.rooms,
                   'nights', s.rooms * (s.check_out - s.check_in), 'amount', s.rooms * (s.check_out - s.check_in) * s.price, 'deposit', s.deposit, 'booked_on', s.booked_on, 'collect_model', s.collect_model) order by s.check_in, s.code)
                 from erp.stays s join erp.business_partners bp on bp.id = s.partner_id where s.company_id = p_company and s.status = 'reserved'), '[]'::jsonb),
    'deposits_balance', (select coalesce(sum(l.credit - l.debit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                 join erp.gl_accounts g on g.id = l.gl_account_id
                 where j.company_id = p_company and j.status = 'posted' and j.posting_date <= v_to and j.entry_type in ('normal', 'opening')
                   and g.account_no like '438%' and j.fiscal_year_id = (select id from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date)),
    'accrued_balance', (select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                 join erp.gl_accounts g on g.id = l.gl_account_id
                 where j.company_id = p_company and j.status = 'posted' and j.posting_date <= v_to and j.entry_type in ('normal', 'opening')
                   and g.account_no like '4309%' and j.fiscal_year_id = (select id from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date)),
    'month_end_done', exists (select 1 from erp.stay_accruals a where a.company_id = p_company and a.year = p_year and a.month = p_month));
end $function$
;
