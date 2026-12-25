-- =====================================================================
-- erp.monthly_settlement_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.monthly_settlement_preview(p_company uuid, p_partner uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date := date_trunc('month', p_month)::date; t date; b erp.business_partners; v_st jsonb; v_rec jsonb; v_later jsonb; v_base numeric; v_tax numeric; v_rb numeric; v_rt numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'Choose the month to invoice'; end if;
  select * into b from erp.business_partners x where x.id = p_partner and x.company_id = p_company and x.partner_type = 'customer';
  if b.id is null then raise exception 'Choose the customer to invoice'; end if;
  t := (f + interval '1 month')::date - 1;
  -- las que acaban en el mes (la que sale el día 1 del siguiente ha dormido su última noche en este); las de tarjeta virtual van aparte
  select jsonb_build_object('stays', count(*), 'nights', coalesce(sum(s.rooms * (s.check_out - s.check_in)), 0), 'base', coalesce(sum(s.rooms * (s.check_out - s.check_in) * s.price), 0),
           'off_contract', count(*) filter (where l.price is not null and l.price <> s.price)), coalesce(sum(s.rooms * (s.check_out - s.check_in) * s.price), 0)
    into v_st, v_base
  from erp.stays s left join erp.allotment_contracts c on c.company_id = p_company and c.partner_id = p_partner and s.check_in between c.start_date and c.end_date
  left join erp.allotment_lines l on l.contract_id = c.id and l.bundle_id = s.bundle_id
  where s.company_id = p_company and s.partner_id = p_partner and s.status in ('reserved', 'in_house') and s.collect_model = 'hotel' and s.check_out - 1 between f and t;
  select coalesce(sum(q.tax), 0) into v_tax from (select round(sum(s.rooms * (s.check_out - s.check_in) * s.price) * c.rate_pct / 100, 2) as tax from erp.stays s join erp.tax_codes c on c.code = s.tax_code
    where s.company_id = p_company and s.partner_id = p_partner and s.status in ('reserved', 'in_house') and s.collect_model = 'hotel' and s.check_out - 1 between f and t group by c.code, c.rate_pct) q;
  select jsonb_build_object('stays', count(*), 'nights', coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, f, t)), 0)) into v_later
  from erp.stays s where s.company_id = p_company and s.partner_id = p_partner and s.status in ('reserved', 'in_house') and s.collect_model = 'hotel' and s.check_in <= t and s.check_out - 1 > t;
  select coalesce(jsonb_agg(jsonb_build_object('description', r.description, 'amount', r.amount, 'date', d.invoice_date) order by d.invoice_date, r.description), '[]'), coalesce(sum(r.amount), 0), coalesce(sum(round(r.amount * c.rate_pct / 100, 2)), 0)
    into v_rec, v_rb, v_rt
  from erp.recurring_due(p_company, extract(year from f)::int, extract(month from f)::int) d join erp.recurring_invoices r on r.id = d.recurring_id join erp.tax_codes c on c.code = r.tax_code
  where r.partner_id = p_partner and d.invoice_id is null;
  return jsonb_build_object('partner', b.name, 'month', f, 'date', t, 'due_date', t + b.payment_days, 'payment_days', b.payment_days, 'stays', v_st, 'later', v_later, 'recurring', v_rec,
    'base', v_base + v_rb, 'tax', v_tax + v_rt, 'total', v_base + v_rb + v_tax + v_rt,
    'nothing', (v_st->>'stays')::int = 0 and jsonb_array_length(v_rec) = 0,
    'issued', (select coalesce(jsonb_agg(jsonb_build_object('invoice_no', i.invoice_no, 'date', i.invoice_date, 'total', i.total_amount) order by i.invoice_date, i.invoice_no), '[]') from erp.invoices i
               where i.company_id = p_company and i.partner_id = p_partner and i.invoice_type = 'sale' and i.invoice_date between f and t));
end $function$
;
