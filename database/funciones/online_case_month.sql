-- =====================================================================
-- erp.online_case_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.online_case_month(e uuid, m integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  k jsonb := erp.online_case_data(); v_from date := make_date(2026, m, 1); v_to date; d date; o record; r record; v_mk int; f uuid;
  v_peak boolean := m = (k->>'peak_month')::int; v_price numeric := (k->>'price')::numeric; v_rate numeric; v_lines jsonb;
  v_ship numeric; v_card numeric; v_int numeric; v_wret numeric; v_mret numeric; v_half numeric; v_can numeric; v_pm int;
  wc int := 0; wx int := 0; mc int := 0; mx int := 0; v_mkt erp.payment_intermediaries; v_fy uuid; v_gross numeric; v_com numeric; v_ref numeric; v_last date;
  supplier uuid; landlord uuid; carrier uuid; ads uuid; soft uuid; v_ss numeric; v_g numeric; v_irpf numeric; v_ssw numeric; v_due numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_to := (v_from + interval '1 month')::date - 1;
  select id into v_fy from erp.fiscal_years where company_id = e and year = 2026;
  select * into v_mkt from erp.payment_intermediaries where company_id = e and code = 'MKT';
  select id into supplier from erp.business_partners where company_id = e and vat_registration_no = 'B38231007';
  select id into landlord from erp.business_partners where company_id = e and vat_registration_no = 'B38231015';
  select id into carrier  from erp.business_partners where company_id = e and vat_registration_no = 'B38231023';
  select id into ads      from erp.business_partners where company_id = e and vat_registration_no = 'B38231031';
  select id into soft     from erp.business_partners where company_id = e and vat_registration_no = 'B38231049';
  select rate_pct / 100 into v_rate from erp.tax_codes where code = k->>'tax';
  select coalesce(max(entry_no), 0) into v_mk from erp.journal_entries where fiscal_year_id = v_fy;
  -- lo que vuelve este mes: lo que se esperaba el mes anterior (en enero, las cifras del diseño)
  v_pm := m - 1;
  if m = 1 then
    v_wret := (k#>>'{returns,WEB}')::numeric; v_mret := (k#>>'{returns,MKT}')::numeric;
  else
    v_wret := (k->>'web')::numeric * v_price * (k->>'web_rate')::numeric / 100 * case when v_pm = (k->>'peak_month')::int then (k->>'web_peak')::int else 1 end;
    v_mret := (k->>'mkt')::numeric * v_price * case when v_pm = (k->>'peak_month')::int then (k->>'mkt_peak_rate')::numeric / 100 * (k->>'mkt_peak')::int
                                                    else (k->>'mkt_rate')::numeric / 100 end;
  end if;
  if v_peak then   -- 16. En noviembre se espera que vuelva el 20 % del marketplace; en diciembre, otra vez el 12 %
    perform erp.save_return_policy(jsonb_build_object('company_id', e, 'family', 'MKT', 'valid_from', v_from, 'return_rate', k->'mkt_peak_rate', 'resale_pct', k->'resale'));
    perform erp.save_return_policy(jsonb_build_object('company_id', e, 'family', 'MKT', 'valid_from', v_to + 1, 'return_rate', k->'mkt_rate', 'resale_pct', k->'resale'));
  end if;

  for d in select g::date from generate_series(v_from, v_to, interval '1 day') g loop
    -- 12. Lo que vence hoy: el proveedor de productos (30 días)
    for r in select i.id, i.total_amount from erp.invoices i where i.company_id = e and i.partner_id = supplier and i.due_date = d
               and not exists (select 1 from erp.payment_applications a where a.invoice_id = i.id and a.unapplied_on is null) order by i.invoice_no loop
      perform erp.case_payment(e, 'payment', supplier, d, r.id);
      v_mk := erp.retail_case_mark(e, 12, v_mk);
    end loop;
    if d = '2026-01-20' then
      select g.account_no into r from erp.business_partners bp join erp.gl_accounts g on g.id = bp.gl_account_id where bp.company_id = e and bp.vat_registration_no = 'B38231056';
      perform erp.case_entry(e, d, 'Pago a proveedores (saldo de apertura)', jsonb_build_array(jsonb_build_array(r.account_no, 45000, 0), jsonb_build_array('57200001', 0, 45000)));
      v_mk := erp.retail_case_mark(e, 12, v_mk);
    end if;
    -- 9. El alquiler del almacén, el día 1
    if extract(day from d) = 1 then
      f := erp.case_invoice(e, 'purchase', landlord, d, 'ALQ-' || to_char(d, 'MM'), 'Alquiler del almacén',
             jsonb_build_array(jsonb_build_object('account_no', '62100001', 'amount', k->'rent', 'tax_code', 'IGIC7')), 'IRPF19');
      perform erp.case_payment(e, 'payment', landlord, d, f);
      v_mk := erp.retail_case_mark(e, 9, v_mk);
    end if;
    -- 3. La compra del mes: lo que se vende, menos lo devuelto que se puede volver a vender (el almacén no varía)
    if extract(day from d) = 2 then
      perform erp.case_invoice(e, 'purchase', supplier, d, 'PRO-' || to_char(d, 'MM'), 'Compra de productos',
        jsonb_build_array(
          jsonb_build_object('account_no', '60000001', 'tax_code', 'IGIC7', 'amount', (k->>'web')::numeric * case when v_peak then (k->>'web_peak')::int else 1 end * (k->>'cost')::numeric
            - erp.return_goods_cost(v_wret, 100 * (k->>'cost')::numeric / v_price, (k->>'resale')::numeric)),
          jsonb_build_object('account_no', '60000002', 'tax_code', 'IGIC7', 'amount', (k->>'mkt')::numeric * case when v_peak then (k->>'mkt_peak')::int else 1 end * (k->>'cost')::numeric
            - erp.return_goods_cost(v_mret, 100 * (k->>'cost')::numeric / v_price, (k->>'resale')::numeric))));
      v_mk := erp.retail_case_mark(e, 3, v_mk);
    end if;
    -- 4. Los pedidos del día: la web con la pasarela (1,4 % + 0,25 €) y el marketplace, que cobra por la tienda
    select * into o from erp.online_case_orders(d);
    wc := wc + o.web_canary; wx := wx + o.web_out; mc := mc + o.mkt_canary; mx := mx + o.mkt_out;
    v_ship := case when v_peak then 0 else o.web_out * (k->>'shipping')::numeric end;
    v_card := o.web_canary * v_price + round(o.web_canary * v_price * v_rate, 2) + o.web_out * v_price + v_ship;
    v_int := o.mkt_canary * v_price + o.mkt_out * v_price;
    -- el IGIC del día es uno por tipo (sobre la suma de los dos canales): 2,80 por pedido de Canarias, sin redondeos
    v_int := v_int + round((o.web_canary + o.mkt_canary) * v_price * v_rate, 2) - round(o.web_canary * v_price * v_rate, 2);
    select coalesce(jsonb_agg(x.l), '[]'::jsonb) into v_lines from (values
      (o.web_canary, jsonb_build_object('family', 'WEB', 'tax_code', k->'tax', 'base', o.web_canary * v_price, 'orders', o.web_canary)),
      (o.web_out, jsonb_build_object('family', 'WEB', 'tax_code', k->'export_tax', 'base', o.web_out * v_price, 'shipping', v_ship, 'orders', o.web_out)),
      (o.mkt_canary, jsonb_build_object('family', 'MKT', 'tax_code', k->'tax', 'base', o.mkt_canary * v_price, 'orders', o.mkt_canary)),
      (o.mkt_out, jsonb_build_object('family', 'MKT', 'tax_code', k->'export_tax', 'base', o.mkt_out * v_price, 'orders', o.mkt_out))) x(n, l) where x.n > 0;
    perform erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', d, 'lines', v_lines, 'cash', 0, 'card', v_card, 'card_operations', o.web_canary + o.web_out,
      'card_fee_pct', k->'fee_pct', 'card_fee_fixed', k->'fee_fixed', 'intermediaries', jsonb_build_array(jsonb_build_object('code', 'MKT', 'amount', v_int)),
      'cash_account_no', '57000001', 'bank_account_no', '57200001'));
    v_mk := erp.retail_case_mark(e, 4, v_mk);
    -- 5. Las devoluciones, la mitad cada vez: en la web, el 25 % son de Canarias; las del marketplace, todas de fuera
    if extract(day from d) in (10, 25) then
      v_half := v_wret / 2; v_can := v_half * (k->>'web_canary_returns')::numeric / 100;
      perform erp.post_return(jsonb_build_object('company_id', e, 'family', 'WEB', 'date', d, 'parcels', (v_half / v_price)::int, 'bank_account_no', '57200001',
        'lines', jsonb_build_array(jsonb_build_object('tax_code', k->'tax', 'base', v_can), jsonb_build_object('tax_code', k->'export_tax', 'base', v_half - v_can))));
      perform erp.post_return(jsonb_build_object('company_id', e, 'family', 'MKT', 'date', d, 'parcels', (v_mret / 2 / v_price)::int, 'intermediary', 'MKT',
        'lines', jsonb_build_array(jsonb_build_object('tax_code', k->'export_tax', 'base', v_mret / 2))));
      v_mk := erp.retail_case_mark(e, 5, v_mk);
    end if;
    -- 6. El marketplace liquida la quincena
    if extract(day from d) = 15 or d = v_to then
      v_last := case when d = v_to then v_from + 15 else v_from end;
      v_gross := erp.account_balance_in_year(v_mkt.account_id, v_fy, d);
      select round(coalesce(sum(l.base), 0) * (k->>'mkt_fee_pct')::numeric / 100, 2) into v_com from erp.daily_sales_lines l
      join erp.daily_sales s on s.id = l.daily_sales_id join erp.goods_families g on g.id = l.family_id
      where s.company_id = e and g.code = 'MKT' and s.sale_date between v_last and d;
      select coalesce(sum(x.total), 0) into v_ref from erp.sales_returns x where x.intermediary_id = v_mkt.id and x.settlement_id is null;
      perform erp.post_settlement(jsonb_build_object('company_id', e, 'intermediary', 'MKT', 'date', d, 'gross', v_gross, 'commission', v_com, 'refunds', v_ref,
        'net', v_gross - v_com - v_ref, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, 6, v_mk);
    end if;
    -- 15. El 20 del mes siguiente al trimestre: modelos 420 (si sale a ingresar), 111 y 115
    if extract(day from d) = 20 and m in (4, 7, 10) then
      v_due := erp.case_balance(e, '4750', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 420 · ' || (m / 3) || 'T', jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      for r in select g.account_no, erp.case_balance(e, g.account_no, d) as due from erp.gl_accounts g
               where g.company_id = e and g.account_type = 'posting' and g.account_no like '4751%' order by g.account_no loop
        if r.due > 0 then
          perform erp.case_entry(e, d, 'Pago del modelo ' || case when r.account_no = '47510001' then '111' else '115' end || ' · ' || (m / 3) || 'T',
            jsonb_build_array(jsonb_build_array(r.account_no, r.due, 0), jsonb_build_array('57200001', 0, r.due)));
        end if;
      end loop;
      v_mk := erp.retail_case_mark(e, 15, v_mk);
    end if;
  end loop;

  -- 7. Envíos (el de fuera, ligado a la exportación, sin IGIC) y despacho de aduanas
  f := erp.case_invoice(e, 'purchase', carrier, v_to, 'ENV-' || to_char(v_to, 'MM'), 'Envíos, devoluciones y despacho de aduanas',
    jsonb_build_array(
      jsonb_build_object('account_no', '62400001', 'amount', wc * (k->>'ship_canary')::numeric, 'tax_code', 'IGIC7', 'description', 'Envíos en Canarias · web'),
      jsonb_build_object('account_no', '62400002', 'amount', mc * (k->>'ship_canary')::numeric, 'tax_code', 'IGIC7', 'description', 'Envíos en Canarias · marketplace'),
      jsonb_build_object('account_no', '62400001', 'amount', wx * (k->>'ship_out')::numeric, 'tax_code', 'IGIC_E', 'description', 'Envíos fuera de Canarias · web'),
      jsonb_build_object('account_no', '62400002', 'amount', mx * (k->>'ship_out')::numeric, 'tax_code', 'IGIC_E', 'description', 'Envíos fuera de Canarias · marketplace'),
      jsonb_build_object('account_no', '62400001', 'amount', v_wret / v_price * (k->>'ship_out')::numeric, 'tax_code', 'IGIC_E', 'description', 'Portes de las devoluciones · web'),
      jsonb_build_object('account_no', '62400002', 'amount', v_mret / v_price * (k->>'ship_out')::numeric, 'tax_code', 'IGIC_E', 'description', 'Portes de las devoluciones · marketplace'),
      jsonb_build_object('account_no', '62300002', 'amount', wx * (k->>'customs')::numeric, 'tax_code', 'IGIC_E', 'description', 'Despacho de aduanas · web'),
      jsonb_build_object('account_no', '62300003', 'amount', mx * (k->>'customs')::numeric, 'tax_code', 'IGIC_E', 'description', 'Despacho de aduanas · marketplace')));
  perform erp.case_payment(e, 'payment', carrier, v_to, f);
  v_mk := erp.retail_case_mark(e, 7, v_mk);
  -- 8. La publicidad (toda de la web)
  f := erp.case_invoice(e, 'purchase', ads, v_to, 'PUB-' || to_char(v_to, 'MM'), 'Publicidad de la web',
         jsonb_build_array(jsonb_build_object('account_no', '62700001', 'amount', k->'ads', 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', ads, v_to, f);
  v_mk := erp.retail_case_mark(e, 8, v_mk);
  -- 9. El programa de la tienda
  f := erp.case_invoice(e, 'purchase', soft, v_to, 'PRG-' || to_char(v_to, 'MM'), 'Programa de la tienda online',
         jsonb_build_array(jsonb_build_object('account_no', '62900001', 'amount', k->'software', 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', soft, v_to, f);
  v_mk := erp.retail_case_mark(e, 9, v_mk);
  -- 10. La nómina (el coste incluye la Seguridad Social de la empresa: el 24 % del total)
  v_ss := round((k->>'staff')::numeric * 0.24, 2); v_g := (k->>'staff')::numeric - v_ss; v_irpf := round(v_g * 0.15, 2); v_ssw := round(v_g * 0.0635, 2);
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' (asiento resumen)',
    jsonb_build_array(jsonb_build_array('64000001', v_g, 0), jsonb_build_array('64200001', v_ss, 0), jsonb_build_array('4751', 0, v_irpf),
      jsonb_build_array('47600001', 0, v_ss + v_ssw), jsonb_build_array('46500001', 0, v_g - v_irpf - v_ssw)));
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_g - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_g - v_irpf - v_ssw)));
  if m > 1 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_ss + v_ssw, 0), jsonb_build_array('57200001', 0, v_ss + v_ssw)));
  end if;
  v_mk := erp.retail_case_mark(e, 10, v_mk);
  -- 11. La amortización
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'),
    '[["68000001", 500, 0], ["68100001", 300, 0], ["28060001", 0, 500], ["28150001", 0, 300]]');
  v_mk := erp.retail_case_mark(e, 11, v_mk);
  -- 13. El recuento del almacén
  perform erp.post_goods_count(e, 2026, m, '[{"family": "WEB", "final_value": 12000}, {"family": "MKT", "final_value": 6000}]');
  v_mk := erp.retail_case_mark(e, 13, v_mk);
  -- 14. Las devoluciones que se esperan (en «hasta el cierre», las de diciembre las haces tú)
  if m < 12 or p_mode = 'full' then
    perform erp.returns_month_end(e, 2026, m);
    v_mk := erp.retail_case_mark(e, case when m = 12 then 17 when v_peak then 16 else 14 end, v_mk);
  end if;
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- y el IGIC del 4.º trimestre
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $function$
;
