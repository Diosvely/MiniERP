-- =====================================================================
-- erp.retail_case_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.retail_case_month(e uuid, m integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  k jsonb := erp.retail_case_data();
  v_code text[]; v_name text[]; v_tax text[]; v_reason text[]; v_vat text[];
  v_margin numeric[]; v_sales numeric[]; v_known numeric[]; v_unk numeric[]; v_open numeric[]; v_stock numeric[]; v_pdays int[];
  v_idx numeric; v_vendor uuid[] := array[]::uuid[];
  i int; d date; v_from date; v_to date; v_n int; v_day int := 0;
  v_ms numeric[] := array[]::numeric[]; v_daily numeric[] := array[]::numeric[]; v_purch numeric[] := array[]::numeric[];
  v_base numeric[]; v_th numeric; v_k numeric; v_u numeric; v_total numeric; v_cash numeric; v_lines jsonb; v_counts jsonb;
  landlord uuid; power uuid; services uuid; v_sup_acc text; f uuid; v_rappel uuid; v_due numeric; v_mk int; r record;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  select array_agg(x order by o) into v_code from jsonb_array_elements_text(k->'code') with ordinality t(x, o);
  select array_agg(x order by o) into v_name from jsonb_array_elements_text(k->'name') with ordinality t(x, o);
  select array_agg(x order by o) into v_tax from jsonb_array_elements_text(k->'tax') with ordinality t(x, o);
  select array_agg(x order by o) into v_reason from jsonb_array_elements_text(k->'reason') with ordinality t(x, o);
  select array_agg(x order by o) into v_vat from jsonb_array_elements_text(k->'vendor_vat') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_margin from jsonb_array_elements_text(k->'margin') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_sales from jsonb_array_elements_text(k->'sales') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_known from jsonb_array_elements_text(k->'known') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_unk from jsonb_array_elements_text(k->'unknown') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_open from jsonb_array_elements_text(k->'open') with ordinality t(x, o);
  select array_agg(x::numeric order by o) into v_stock from jsonb_array_elements_text(k->'stock') with ordinality t(x, o);
  select array_agg(x::int order by o) into v_pdays from jsonb_array_elements_text(k->'pdays') with ordinality t(x, o);
  v_idx := (k->'index'->>(m - 1))::numeric;
  for i in 1..5 loop
    v_vendor := v_vendor || (select id from erp.business_partners where company_id = e and vat_registration_no = v_vat[i]);
  end loop;
  select id into landlord from erp.business_partners where company_id = e and vat_registration_no = 'B38211058';
  select id into power    from erp.business_partners where company_id = e and vat_registration_no = 'B38211066';
  select id into services from erp.business_partners where company_id = e and vat_registration_no = 'B38211074';
  select g.account_no into v_sup_acc from erp.business_partners bp join erp.gl_accounts g on g.id = bp.gl_account_id
  where bp.company_id = e and bp.vat_registration_no = 'B38211082';
  select coalesce(max(j.entry_no), 0) into v_mk from erp.journal_entries j join erp.fiscal_years fy on fy.id = j.fiscal_year_id
  where fy.company_id = e and fy.year = 2026;

  v_from := make_date(2026, m, 1); v_to := (v_from + interval '1 month')::date - 1;
  select count(*) into v_n from generate_series(v_from, v_to, interval '1 day') g where to_char(g, 'MM-DD') not in ('01-01', '12-25');
  for i in 1..5 loop
    v_ms := v_ms || round(v_sales[i] * v_idx, 2);
    v_daily := v_daily || round(round(v_sales[i] * v_idx, 2) / v_n, 2);
    v_th := erp.goods_theoretical_cost(round(v_sales[i] * v_idx, 2), v_margin[i]);
    v_k := round(v_known[i] * v_idx, 2) + case when m = 8 and i = 1 then 6000 else 0 end;
    v_u := round(v_unk[i] * v_idx, 2);
    -- compras = coste teórico + mermas + lo que suben las existencias (solo en enero: luego se quedan iguales)
    v_purch := v_purch || (v_th + v_k + v_u + case when m = 1 then v_stock[i] - v_open[i] else 0 end);
  end loop;

  for d in select g::date from generate_series(v_from, v_to, interval '1 day') g loop
    -- lo que vence hoy: las facturas de compra de mercaderías (lo pendiente, después del rappel) y la apertura
    for r in select i2.id, i2.partner_id, i2.total_amount - i2.withholding_amount
                    + coalesce((select sum(cm.total_amount - cm.withholding_amount) from erp.invoices cm where cm.corrected_invoice_id = i2.id), 0) as amount
             from erp.invoices i2 where i2.company_id = e and i2.invoice_type = 'purchase' and i2.document_kind = 'invoice'
               and i2.due_date = d and i2.partner_id = any (v_vendor)
               and not exists (select 1 from erp.payment_applications a where a.invoice_id = i2.id)
             order by i2.invoice_no loop
      perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', r.partner_id,
        'payment_date', d, 'cash_account_no', '57200001',
        'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount', r.amount))));
    end loop;
    if d in ('2026-01-31', '2026-02-28') then
      v_due := case when d = '2026-01-31' then 195000 else 105000 end;
      perform erp.case_entry(e, d, 'Pago a proveedores (saldo de apertura)', jsonb_build_array(jsonb_build_array(v_sup_acc, v_due, 0),
        jsonb_build_array('57200001', 0, v_due)));
    end if;
    v_mk := erp.retail_case_mark(e, 7, v_mk);
    -- el efectivo contado ayer (o el 24-12, porque el 25 cierra), al banco
    select ds.cash_counted, ds.sale_date into r from erp.daily_sales ds
    where ds.company_id = e and ds.sale_date = d - case when to_char(d, 'MM-DD') = '12-26' then 2 else 1 end;
    if found and r.cash_counted > 0 and to_char(d, 'MM-DD') <> '12-25' then
      perform erp.case_entry(e, d, 'Ingreso del efectivo de la caja del ' || to_char(r.sale_date, 'DD/MM/YYYY'),
        jsonb_build_array(jsonb_build_array('57200001', r.cash_counted, 0), jsonb_build_array('57000001', 0, r.cash_counted)));
      v_mk := erp.retail_case_mark(e, 6, v_mk);
    end if;
    -- las compras de los días 1 y 16 (dos facturas iguales por familia; la segunda se lleva el céntimo)
    if extract(day from d) in (1, 16) then
      for i in 1..5 loop
        perform erp.case_invoice(e, 'purchase', v_vendor[i], d, v_code[i] || '-' || to_char(d, 'MMDD'), 'Compra de ' || lower(v_name[i]),
          jsonb_build_array(jsonb_build_object('account_no', '6000000' || i,
            'amount', case when extract(day from d) = 1 then round(v_purch[i] / 2, 2) else v_purch[i] - round(v_purch[i] / 2, 2) end,
            'tax_code', v_tax[i])));
      end loop;
      v_mk := erp.retail_case_mark(e, 3, v_mk);
    end if;
    -- el alquiler, el día 1, pagado en el acto
    if extract(day from d) = 1 then
      f := erp.case_invoice(e, 'purchase', landlord, d, 'ALQ-' || to_char(d, 'MM'), 'Alquiler del local',
             '[{"account_no": "62100001", "amount": 7500, "tax_code": "IGIC7"}]', 'IRPF19');
      perform erp.case_payment(e, 'payment', landlord, d, f);
      v_mk := erp.retail_case_mark(e, 8, v_mk);
    end if;
    -- la merma conocida del mes (el día 15) y la avería de agosto
    if extract(day from d) = 15 then
      for i in 1..5 loop
        perform erp.record_shrinkage(jsonb_build_object('company_id', e, 'family', v_code[i], 'date', d,
          'amount', round(v_known[i] * v_idx, 2), 'reason', v_reason[i]));
      end loop;
    end if;
    if d = '2026-08-08' then
      perform erp.record_shrinkage(jsonb_build_object('company_id', e, 'family', 'FRE', 'date', d, 'amount', 6000,
        'reason', 'breakdown', 'note', 'Avería de la cámara frigorífica'));
    end if;
    -- la caja del día (cierra el 1 de enero y el 25 de diciembre); el último día abierto se lleva el redondeo
    if to_char(d, 'MM-DD') not in ('01-01', '12-25') then
      v_day := v_day + 1;
      v_base := array[]::numeric[];
      for i in 1..5 loop
        v_base := v_base || case when v_day = v_n then v_ms[i] - v_daily[i] * (v_n - 1) else v_daily[i] end;
      end loop;
      v_lines := '[]'::jsonb;
      for i in 1..5 loop v_lines := v_lines || jsonb_build_object('family', v_code[i], 'base', v_base[i]); end loop;
      v_total := v_base[1] + v_base[2] + v_base[3] + round(v_base[3] * 0.03, 2) + v_base[4] + v_base[5] + round((v_base[4] + v_base[5]) * 0.07, 2);
      v_cash := round(v_total * 0.35, 2);
      perform erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', d, 'tickets', round(400 * v_idx)::int,
        'lines', v_lines, 'cash', v_cash, 'card', v_total - v_cash, 'card_fee_pct', 0.4,
        'cash_counted', v_cash - case when d = '2026-01-20' then 10 else 0 end,
        'cash_account_no', '57000001', 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, case when d = '2026-01-20' then 5 else 4 end, v_mk);
    end if;
    -- el 20 del mes siguiente al trimestre: modelos 420 y 111
    if extract(day from d) = 20 and m in (4, 7, 10) then
      v_due := erp.case_balance(e, '4750', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 420 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      -- cada subcuenta de retenciones (la de la nómina y la del alquiler), por su saldo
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

  -- El último día del mes: luz, servicios, nómina, amortización, (rappel), recuento e IGIC
  f := erp.case_invoice(e, 'purchase', power, v_to, 'LUZ-' || to_char(v_to, 'MM'), 'Luz de la tienda',
         jsonb_build_array(jsonb_build_object('account_no', '62800001', 'amount', 4500, 'tax_code', k->>'power_tax')));
  perform erp.case_payment(e, 'payment', power, v_to, f);
  f := erp.case_invoice(e, 'purchase', services, v_to, 'SER-' || to_char(v_to, 'MM'), 'Limpieza, seguridad, mantenimiento y publicidad',
         '[{"account_no": "62900001", "amount": 13000, "tax_code": "IGIC7"}, {"account_no": "62200001", "amount": 4000, "tax_code": "IGIC7"},
           {"account_no": "62700001", "amount": 3000, "tax_code": "IGIC7"}]');
  perform erp.case_payment(e, 'payment', services, v_to, f);
  v_mk := erp.retail_case_mark(e, 8, v_mk);
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' (asiento resumen)',
    '[["64000001", 25000, 0], ["64200001", 8000, 0], ["4751", 0, 3000], ["47600001", 0, 9625], ["46500001", 0, 20375]]');
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'), '[["46500001", 20375, 0], ["57200001", 0, 20375]]');
  if m > 1 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'), '[["47600001", 9625, 0], ["57200001", 0, 9625]]');
  end if;
  v_mk := erp.retail_case_mark(e, 9, v_mk);
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'), '[["68100001", 3000, 0], ["28150001", 0, 3000]]');
  v_mk := erp.retail_case_mark(e, 10, v_mk);
  if m = 3 then   -- 13. El rappel de bebidas: 1 % de las compras del trimestre, a la 609, con su IGIC
    select i2.id into v_rappel from erp.invoices i2 where i2.company_id = e and i2.partner_id = v_vendor[4] and i2.invoice_type = 'purchase'
      and i2.document_kind = 'invoice' and i2.invoice_date = '2026-03-16';
    perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'credit_memo',
      'partner_id', v_vendor[4], 'invoice_date', v_to, 'external_document_no', 'RAP-1T', 'corrected_invoice_id', v_rappel,
      'description', 'Rappel del primer trimestre: 1 % de las compras de bebidas',
      'lines', jsonb_build_array(jsonb_build_object('account_no', '60900001',
        'amount', round((select sum(l.debit - l.credit) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
                         join erp.gl_accounts g on g.id = l.gl_account_id
                         where j.company_id = e and j.status = 'posted' and g.account_no = '60000004'
                           and j.posting_date between '2026-01-01' and '2026-03-31') * 0.01, 2), 'tax_code', 'IGIC7'))));
    v_mk := erp.retail_case_mark(e, 13, v_mk);
  end if;
  if m < 12 or p_mode = 'full' then
    v_counts := '[]'::jsonb;
    for i in 1..5 loop v_counts := v_counts || jsonb_build_object('family', v_code[i], 'final_value', v_stock[i]); end loop;
    perform erp.post_goods_count(e, 2026, m, v_counts);
    v_mk := erp.retail_case_mark(e, case when m = 12 then 16 else 12 end, v_mk);
  end if;
  if m in (3, 6, 9, 12) then
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $function$
;
