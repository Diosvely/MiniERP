-- =====================================================================
-- erp.hotel_case_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case 0143_hotel_bookings_daily_close 0144_hotel_allotments_virtual_card 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_case_month(e uuid, m integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  k jsonb := erp.hotel_case_data(); nn jsonb; nx jsonb; v_from date; v_to date; v_days int; v_next date;
  n_to int; n_ota int; n_dir int; n_tot int; v_dir_next int;
  to_p uuid; dir_p uuid; ota_p uuid; agency uuid; food uuid; services uuid; power uuid; insurer uuid;
  d date; v_mk int; r record; v_bar numeric; v_bar_day numeric; v_day int := 0; v_fb numeric; v_cons numeric;
  v_lines jsonb; v_cons_lines jsonb; v_pct numeric; f uuid; i int; v_gross numeric; v_ss numeric; v_gt numeric := 0; v_st numeric := 0;
  v_irpf numeric; v_ssw numeric; v_due numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_from := make_date(2026, m, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1; v_next := v_to + 1;
  nn := erp.hotel_case_nights(2026, m);
  n_to := (nn->>'tour_operator')::int; n_ota := (nn->>'online_agency')::int; n_dir := (nn->>'direct')::int; n_tot := (nn->>'total')::int;
  nx := erp.hotel_case_nights(extract(year from v_next)::int, extract(month from v_next)::int);
  v_dir_next := (nx->>'direct')::int - case when m = 1 then 2 else 0 end;   -- en febrero, 2 noches son de la estancia que cruza el mes
  select id into to_p     from erp.business_partners where company_id = e and vat_registration_no = 'B38221008';
  select id into agency   from erp.business_partners where company_id = e and vat_registration_no = 'B38221016';
  select id into food     from erp.business_partners where company_id = e and vat_registration_no = 'B38221024';
  select id into services from erp.business_partners where company_id = e and vat_registration_no = 'B38221032';
  select id into power    from erp.business_partners where company_id = e and vat_registration_no = 'B38221040';
  select id into insurer  from erp.business_partners where company_id = e and vat_registration_no = 'A38221057';
  select id into dir_p    from erp.business_partners where company_id = e and name = 'Clientes directos (ficticios)';
  select id into ota_p    from erp.business_partners where company_id = e and name = 'Clientes de la agencia online (ficticios)';
  select coalesce(max(j.entry_no), 0) into v_mk from erp.journal_entries j join erp.fiscal_years fy on fy.id = j.fiscal_year_id
  where fy.company_id = e and fy.year = 2026;

  -- Las estancias del mes (bloques de habitaciones). Las directas que ocupan todo el mes se reservaron el mes anterior.
  if m = 1 then
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'TO-2601-1', 'segment', 'tour_operator', 'bundle', 'TI',
      'partner_id', to_p, 'check_in', '2026-01-01', 'check_out', '2026-02-01', 'rooms', 40, 'price', 180));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'OTA-2601-1', 'segment', 'online_agency', 'bundle', 'SA',
      'partner_id', ota_p, 'check_in', '2026-01-01', 'check_out', '2026-02-01', 'rooms', 15, 'price', 130));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-1', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-01', 'check_out', '2026-01-29', 'rooms', 30, 'price', 140, 'deposit', 15000));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-2', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-29', 'check_out', '2026-02-01', 'rooms', 29, 'price', 140, 'deposit', 4748));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-3', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-29', 'check_out', '2026-02-03', 'rooms', 1, 'price', 140,
      'note', 'Estancia que cruza el mes: 3 noches en enero y 2 en febrero'));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NS-2601-1', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-10', 'check_out', '2026-01-13', 'rooms', 1, 'price', 140, 'deposit', 126));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NS-2601-2', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-20', 'check_out', '2026-01-23', 'rooms', 1, 'price', 140, 'deposit', 126));
  else
    perform erp.hotel_case_blocks(e, v_from, v_days, 'tour_operator', 'TO', to_p, 'TI', (k->>'price_to')::numeric, n_to, true);
    perform erp.hotel_case_blocks(e, v_from, v_days, 'online_agency', 'OTA', ota_p, 'SA', (k->>'price_ota')::numeric, n_ota, true);
    perform erp.hotel_case_blocks(e, v_from, v_days, 'direct', 'DIR', dir_p, 'AD', (k->>'price_direct')::numeric,
      n_dir - case when m = 2 then 2 else 0 end, false);
  end if;

  for d in select g::date from generate_series(v_from, v_to, interval '1 day') g loop
    -- lo que vence hoy: el cobro del turoperador (60 días) y el pago de la cocina (30 días)
    for r in select i2.id, i2.partner_id, i2.invoice_type, i2.total_amount from erp.invoices i2
             where i2.company_id = e and i2.document_kind = 'invoice' and i2.due_date = d and i2.partner_id in (to_p, food)
               and not exists (select 1 from erp.payment_applications a where a.invoice_id = i2.id and a.unapplied_on is null)
             order by i2.invoice_no loop
      perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', case r.invoice_type when 'sale' then 'collection' else 'payment' end,
        'partner_id', r.partner_id, 'payment_date', d, 'cash_account_no', '57200001',
        'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount',
          case when r.partner_id = to_p and d = date '2026-09-29' then least(200000, r.total_amount) else r.total_amount end))));   -- v1.8.0
      v_mk := erp.retail_case_mark(e, case r.invoice_type when 'sale' then 4 else 13 end, v_mk);
    end loop;
    -- v1.8.0: el turoperador paga julio corto (200.000 el 29-09). Se le reclama y el resto llega el 15-10
    if d = date '2026-10-15' then
      for r in select o.invoice_id as id, o.pending from erp.open_items(e, d) o where o.partner_id = to_p and o.invoice_type = 'sale' and o.pending > 0 and o.due_date < d order by o.invoice_no loop
        perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'collection', 'partner_id', to_p, 'payment_date', d, 'cash_account_no', '57200001',
          'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount', r.pending))));
        v_mk := erp.retail_case_mark(e, 4, v_mk);
      end loop;
    end if;
    -- 7. Enero: dos clientes no se presentan
    for r in select s.id from erp.stays s where s.company_id = e and s.code like 'NS-%' and s.check_in = d and s.status = 'reserved' loop
      perform erp.stay_no_show(r.id, d);
      v_mk := erp.retail_case_mark(e, 7, v_mk);
    end loop;
    -- 3. El día 15 entran los depósitos de las reservas directas del mes siguiente
    if extract(day from d) = 15 then
      perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-' || to_char(v_next, 'YYMM') || '-1', 'segment', 'direct',
        'bundle', 'AD', 'partner_id', dir_p, 'check_in', v_next, 'check_out', (v_next + interval '1 month')::date,
        'rooms', v_dir_next / (nx->>'days')::int, 'price', (k->>'price_direct')::numeric,
        'deposit', (k->>'deposits_next')::numeric, 'deposit_date', d, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, 3, v_mk);
    end if;
    -- 5 y 6. Las salidas de los clientes directos y de la agencia online (pagan al salir); las que salen el día 1 del mes
    -- siguiente se facturan el último día
    for r in select s.id, s.segment from erp.stays s where s.company_id = e and s.partner_id in (dir_p, ota_p) and s.status in ('reserved', 'in_house')
               and (s.check_out = d or (d = v_to and s.check_out = v_next)) order by s.code loop
      perform erp.stay_checkout(jsonb_build_object('stay_id', r.id, 'date', d, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, case when r.segment = 'direct' then 5 else 6 end, v_mk);
    end loop;
    -- 9. La caja del bar y del restaurante (con tarjeta; el último día se lleva el redondeo)
    v_day := v_day + 1;
    v_bar := round((k->>'bar')::numeric * n_tot / (k->>'base_nights')::numeric, 2);
    v_bar_day := case when v_day = v_days then v_bar - round(v_bar / v_days, 2) * (v_days - 1) else round(v_bar / v_days, 2) end;
    -- v1.7.0: en julio, el día 14 cobra 1.250,00 y el 15, 663,40 (con IGIC). Lo vendido hasta el 14 y el total del mes no cambian
    if m = 7 then v_bar_day := case when v_day <= 12 then 513.30 when v_day = 13 then 514.28 when v_day = 14 then 1168.22 when v_day = 15 then 620 when v_day <= 30 then 556.44 else 556.01 end; end if;
    perform erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', d, 'tickets', 60,
      'lines', jsonb_build_array(jsonb_build_object('family', 'COC', 'base', v_bar_day)),
      'cash', 0, 'card', v_bar_day + round(v_bar_day * 0.07, 2), 'card_fee_pct', 0, 'bank_account_no', '57200001', 'cash_account_no', '57000001'));
    v_mk := erp.retail_case_mark(e, 9, v_mk);
    -- 15. El 20 del mes siguiente al trimestre: modelos 420 y 111
    if extract(day from d) = 20 and m in (4, 7, 10) then
      v_due := erp.case_balance(e, '4750', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 420 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      v_due := erp.case_balance(e, '4751', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 111 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4751', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      v_mk := erp.retail_case_mark(e, 15, v_mk);
    end if;
  end loop;

  -- 4. El turoperador: una factura al mes con todas sus estancias (cobra a 60 días)
  if exists (select 1 from erp.stays s where s.company_id = e and s.partner_id = to_p and s.status in ('reserved', 'in_house') and s.check_out <= v_next) then
    perform erp.monthly_settlement(e, to_p, v_from);   -- v1.8.0
    v_mk := erp.retail_case_mark(e, 4, v_mk);
  end if;
  -- 8. Lo dormido y no facturado (la estancia que cruza enero)
  perform erp.stay_month_end(e, 2026, m);
  v_mk := erp.retail_case_mark(e, 8, v_mk);
  -- 6. La comisión de la agencia online (18 % de lo vendido por ella en el mes)
  f := erp.case_invoice(e, 'purchase', agency, v_to, 'COM-' || to_char(v_to, 'MM'), 'Comisión de la agencia online',
         jsonb_build_array(jsonb_build_object('account_no', '62300001',
           'amount', round(n_ota * (k->>'price_ota')::numeric * (k->>'ota_fee_pct')::numeric / 100, 2), 'tax_code', coalesce(erp.proposed_tax_code(e, agency, 'purchase'), 'IGIC7'))));   -- v1.8.0: la agencia es de fuera, IGIC7_ISP
  perform erp.case_payment(e, 'payment', agency, v_to, f);
  v_mk := erp.retail_case_mark(e, 6, v_mk);
  -- 10. Servicios, energía, seguros y tributos
  f := erp.case_invoice(e, 'purchase', services, v_to, 'SER-' || to_char(v_to, 'MM'), 'Lavandería, amenities, menaje, administración, publicidad y materiales',
         jsonb_build_array(jsonb_build_object('account_no', '62900001', 'amount', 6000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '60200001', 'amount', n_tot, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62900002', 'amount', 2000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62900003', 'amount', 4000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62700002', 'amount', 6000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62200001', 'amount', 5000, 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', services, v_to, f);
  f := erp.case_invoice(e, 'purchase', power, v_to, 'ENE-' || to_char(v_to, 'MM'), 'Energía del hotel',
         '[{"account_no": "62800001", "amount": 22000, "tax_code": "IGIC3"}]');
  perform erp.case_payment(e, 'payment', power, v_to, f);
  f := erp.case_invoice(e, 'purchase', insurer, v_to, 'SEG-' || to_char(v_to, 'MM'), 'Seguro del hotel',
         '[{"account_no": "62500001", "amount": 2000, "tax_code": "IGIC_E"}]');
  perform erp.case_payment(e, 'payment', insurer, v_to, f);
  perform erp.case_entry(e, v_to, 'Tributos locales de ' || to_char(v_to, 'MM/YYYY'), '[["63100001", 1000, 0], ["57200001", 0, 1000]]');
  v_mk := erp.retail_case_mark(e, 10, v_mk);
  -- 11. La nómina, por departamentos (el coste de personal incluye la Seguridad Social de la empresa: el 24 %)
  v_lines := '[]'::jsonb;
  for i in 1..5 loop
    v_ss := round((k->'personal'->>(i - 1))::numeric * 0.24, 2); v_gross := (k->'personal'->>(i - 1))::numeric - v_ss;
    v_gt := v_gt + v_gross; v_st := v_st + v_ss;
    v_lines := v_lines || jsonb_build_array(jsonb_build_array('6400000' || i, v_gross, 0), jsonb_build_array('6420000' || i, v_ss, 0));
  end loop;
  v_irpf := round(v_gt * 0.15, 2); v_ssw := round(v_gt * 0.0635, 2);
  v_lines := v_lines || jsonb_build_array(jsonb_build_array('4751', 0, v_irpf), jsonb_build_array('47600001', 0, v_st + v_ssw),
                                          jsonb_build_array('46500001', 0, v_gt - v_irpf - v_ssw));
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' por departamentos (asiento resumen)', v_lines);
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_gt - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_gt - v_irpf - v_ssw)));
  if m > 1 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_st + v_ssw, 0), jsonb_build_array('57200001', 0, v_st + v_ssw)));
  end if;
  v_mk := erp.retail_case_mark(e, 11, v_mk);
  -- 12. El consumo interno de cocina (en «hasta el cierre», el de diciembre lo haces tú)
  v_cons_lines := '[]'::jsonb; v_cons := 0;
  for i in 1..5 loop
    v_cons_lines := v_cons_lines || jsonb_build_object('department', k->'dept'->>(i - 1), 'kind', 'staff_meals',
      'amount', (k->>'meal')::numeric * (k->'staff'->>(i - 1))::int * v_days);
    v_cons := v_cons + (k->>'meal')::numeric * (k->'staff'->>(i - 1))::int * v_days;
  end loop;
  v_cons_lines := v_cons_lines || jsonb_build_object('department', 'COM', 'kind', 'invitations', 'amount', (k->>'invitations')::numeric);
  v_cons := v_cons + (k->>'invitations')::numeric;
  if m < 12 or p_mode = 'full' then
    perform erp.post_internal_consumption(jsonb_build_object('company_id', e, 'date', v_to, 'source_account_no', '60000001', 'lines', v_cons_lines));
    v_mk := erp.retail_case_mark(e, case when m = 12 then 17 else 12 end, v_mk);
  end if;
  -- 13. La compra de cocina del mes: el coste de lo vendido (30 %; 36 % en julio) + el consumo interno (las existencias
  -- no varían). Se paga a 30 días.
  select coalesce(sum(l.credit - l.debit), 0) into v_fb from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to and g.account_no = '70500002';
  v_pct := (k->'fb_cost_pct'->>(m - 1))::numeric;
  f := erp.case_invoice(e, 'purchase', food, v_to, 'COC-' || to_char(v_to, 'MM'), 'Compras de cocina y bar',
         jsonb_build_array(jsonb_build_object('account_no', '60000001', 'amount', round(v_fb * v_pct / 100, 2) + v_cons, 'tax_code', 'IGIC3')));
  perform erp.post_goods_count(e, 2026, m, '[{"family": "COC", "final_value": 8000}]');
  v_mk := erp.retail_case_mark(e, case when m = 7 then 16 else 13 end, v_mk);
  -- 14. Amortización e intereses (por debajo del GOP)
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'), '[["68100001", 40000, 0], ["28110001", 0, 10000], ["28150001", 0, 30000]]');
  perform erp.case_entry(e, v_to, 'Intereses del préstamo de ' || to_char(v_to, 'MM/YYYY') || ' (el principal se devuelve entero al vencimiento)', '[["66230001", 8000, 0], ["57200001", 0, 8000]]');
  v_mk := erp.retail_case_mark(e, 14, v_mk);
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- en «hasta el cierre», el IGIC del 4.º trimestre también es tuyo
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $function$
;
