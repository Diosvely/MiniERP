-- =====================================================================
-- erp.daily_sales_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.daily_sales_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  return jsonb_build_object('year', p_year, 'month', p_month,
    'families', coalesce((select jsonb_agg(jsonb_build_object('code', f.code, 'name', f.name, 'name_en', f.name_en,
                  'tax_code', f.tax_code, 'target_margin', f.target_margin, 'payment_days', f.payment_days) order by f.sort, f.code)
                  from erp.goods_families f where f.company_id = p_company), '[]'::jsonb),
    'days', coalesce((select jsonb_agg(jsonb_build_object('date', d.sale_date, 'tickets', d.tickets, 'base', d.total_base,
                  'tax', d.total_tax, 'total', d.total, 'cash', d.cash, 'card', d.card, 'card_fee', d.card_fee,
                  'card_net', d.card - d.card_fee, 'intermediary', d.intermediary, 'cash_counted', d.cash_counted, 'cash_difference', d.cash_difference,
                  'entry_no', j.entry_no) order by d.sale_date)
                  from erp.daily_sales d join erp.journal_entries j on j.id = d.entry_id
                  where d.company_id = p_company and d.sale_date between v_from and v_to), '[]'::jsonb),
    'intermediaries', coalesce((select jsonb_agg(jsonb_build_object('code', i.code, 'name', i.name) order by i.code)   -- 0133
                  from erp.payment_intermediaries i where i.company_id = p_company), '[]'::jsonb),
    'totals', (select jsonb_build_object('days', count(*), 'tickets', coalesce(sum(d.tickets), 0), 'base', coalesce(sum(d.total_base), 0),
                  'tax', coalesce(sum(d.total_tax), 0), 'total', coalesce(sum(d.total), 0), 'cash', coalesce(sum(d.cash), 0),
                  'card', coalesce(sum(d.card), 0), 'card_fee', coalesce(sum(d.card_fee), 0),
                  'card_net', coalesce(sum(d.card - d.card_fee), 0), 'intermediary', coalesce(sum(d.intermediary), 0), 'cash_counted', coalesce(sum(d.cash_counted), 0),
                  'shortage', coalesce(-sum(d.cash_difference) filter (where d.cash_difference < 0), 0),
                  'surplus', coalesce(sum(d.cash_difference) filter (where d.cash_difference > 0), 0),
                  'avg_ticket', case when sum(d.tickets) > 0 then round(sum(d.total) / sum(d.tickets), 2) end)
               from erp.daily_sales d where d.company_id = p_company and d.sale_date between v_from and v_to),
    'by_family', coalesce((select jsonb_agg(jsonb_build_object('code', f.code, 'name', f.name, 'name_en', f.name_en, 'base', s.base,
                  'shipping', s.shipping, 'orders', s.orders)
                  order by f.sort, f.code)
                  from (select l.family_id, sum(l.base) as base, sum(l.shipping) as shipping, sum(l.orders) as orders from erp.daily_sales_lines l join erp.daily_sales d on d.id = l.daily_sales_id
                        where d.company_id = p_company and d.sale_date between v_from and v_to group by l.family_id) s
                  join erp.goods_families f on f.id = s.family_id), '[]'::jsonb),
    'by_tax', coalesce((select jsonb_agg(jsonb_build_object('tax_code', t.tax_code, 'rate', c.rate_pct, 'base', t.base, 'tax', t.tax)
                  order by c.rate_pct)
                  from (select x.tax_code, sum(x.tax_base) as base, sum(x.tax_amount) as tax from erp.invoice_tax_lines x
                        join erp.daily_sales d on d.invoice_id = x.invoice_id
                        where d.company_id = p_company and d.sale_date between v_from and v_to group by x.tax_code) t
                  join erp.tax_codes c on c.code = t.tax_code), '[]'::jsonb));
end $function$
;
