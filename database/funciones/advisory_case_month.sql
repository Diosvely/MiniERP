-- =====================================================================
-- erp.advisory_case_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.advisory_case_month(e uuid, m integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  k jsonb := erp.advisory_case_data(); v_from date := make_date(2026, m, 1); v_to date; v_fy uuid; v_mk int; r record; f uuid; v_wh text; v_rows jsonb; v_lines jsonb; v_due numeric;
  j_pyme uuid; j_self uuid; j_rev uuid; j_set uuid; j_hour uuid; j_tax uuid; c_rev uuid; c_set uuid; c_hour uuid; c_bad uuid; ct uuid; v_set numeric[];
  landlord uuid; soft uuid; insurer uuid; office uuid; v_ss numeric; v_g numeric; v_irpf numeric; v_ssw numeric; v_ss_prev numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_to := (v_from + interval '1 month')::date - 1; v_wh := k->>'withholding';
  select id into v_fy from erp.fiscal_years where company_id = e and year = 2026;
  select id into j_pyme from erp.service_jobs where company_id = e and code = 'IGPYME';
  select id into j_self from erp.service_jobs where company_id = e and code = 'IGAUTO';
  select id, partner_id into j_rev, c_rev from erp.service_jobs where company_id = e and code = 'REVIS';
  select id, partner_id, contract_id into j_set, c_set, ct from erp.service_jobs where company_id = e and code = 'CONST';
  select id, partner_id into j_hour, c_hour from erp.service_jobs where company_id = e and code = 'HORAS';
  select id into j_tax from erp.service_jobs where company_id = e and code = 'RENTA';
  select id into c_bad    from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860060);
  select id into landlord from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3861001);
  select id into soft     from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3861002);
  select id into insurer  from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3861003);
  select id into office   from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3861004);
  select coalesce(max(entry_no), 0) into v_mk from erp.journal_entries where fiscal_year_id = v_fy;

  -- 2. Las igualas, el día 1
  perform erp.run_recurring(e, 2026, m);
  v_mk := erp.retail_case_mark(e, 2, v_mk);

  -- 3. Las horas del mes. Una pyme: media hora del socio, hora y media sénior y cuatro júnior. Un autónomo: una hora júnior
  select jsonb_agg(q.v order by q.v->>0, (q.v->>3)::numeric desc) into v_rows from (   -- v1.0.0 · en orden: el reparto por días sale igual en todas las cargas
    select jsonb_build_array(h.person, fee.job_id, fee.partner_id, h.hours) as v
    from (select x.job_id, x.partner_id, row_number() over (partition by x.job_id order by b.vat_registration_no) as n from erp.recurring_invoices x join erp.business_partners b on b.id = x.partner_id
          where x.company_id = e) fee
    cross join lateral (
      select * from (values ('S1', 0.5), ('T' || (fee.n - 1) % 2 + 1, 1.5), ('J' || (fee.n - 1) % 3 + 1, 4.0)) p(person, hours) where fee.job_id = j_pyme
      union all select 'J' || (fee.n - 1) % 3 + 1, 1.0 where fee.job_id = j_self) h
    union all select jsonb_build_array(p.person, j_rev, c_rev, p.hours) from (values ('S1', 30), ('T1', 40), ('T2', 40), ('J1', 20), ('J2', 20), ('J3', 20)) p(person, hours) where m = 1
    union all select jsonb_build_array(p.person, j_set, c_set, p.hours) from (values ('T1', 10), ('J1', 20)) p(person, hours) where m in (1, 2)
    union all select jsonb_build_array(p.person, j_hour, c_hour, p.hours) from (values ('S1', 20), ('T1', 30), ('T2', 30), ('J2', 20), ('J3', 20)) p(person, hours) where m >= 3
    union all select jsonb_build_array('J' || (b.n - 1) % 3 + 1, j_tax, b.id, 1.5)
      from (select id, row_number() over (order by name) as n from erp.business_partners where company_id = e and name like 'Particular %') b
      where m in (5, 6) and (b.n - 1) / (k->>'returns')::int = m - 5) q;
  perform erp.advisory_case_hours(e, m, v_rows);

  -- 8. El local, el día 1, y lo demás de la estructura
  f := erp.case_invoice(e, 'purchase', landlord, v_from, 'ALQ-' || to_char(v_from, 'MM'), 'Alquiler del despacho',
         jsonb_build_array(jsonb_build_object('account_no', '62100001', 'amount', k->'rent', 'tax_code', 'IGIC7')), 'IRPF19');
  perform erp.case_payment(e, 'payment', landlord, v_from, f);
  f := erp.case_invoice(e, 'purchase', soft, v_from + 4, 'PRO-' || to_char(v_from, 'MM'), 'Cuota del programa de gestión',
         jsonb_build_array(jsonb_build_object('account_no', '62900001', 'amount', k->'software', 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', soft, v_from + 4, f);
  f := erp.case_invoice(e, 'purchase', office, v_from + 9, 'OTR-' || to_char(v_from, 'MM'), 'Suministros, material y limpieza',
         jsonb_build_array(jsonb_build_object('account_no', '62900002', 'amount', k->'other', 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', office, v_from + 9, f);
  perform erp.case_entry(e, v_from + 4, 'Seguro de responsabilidad civil de ' || to_char(v_from, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('62500001', k->'insurance', 0), jsonb_build_array('57200001', 0, k->'insurance')));
  v_mk := erp.retail_case_mark(e, 8, v_mk);

  -- 14. La campaña de la renta: particulares, con IGIC, cobradas en el momento
  if m in (5, 6) then
    for r in select q.id, q.n from (select id, row_number() over (order by name) as n from erp.business_partners where company_id = e and name like 'Particular %') q
             where (q.n - 1) / (k->>'returns')::int = m - 5 order by q.n loop
      f := erp.case_invoice(e, 'sale', r.id, v_from + 10 + ((r.n - 1) % (k->>'returns')::int / 4)::int, null, 'Declaración de la renta',
             jsonb_build_array(jsonb_build_object('account_no', (select g.account_no from erp.service_jobs s join erp.gl_accounts g on g.id = s.income_account_id where s.id = j_tax),
               'amount', k->'return_fee', 'tax_code', 'IGIC7')));
      perform erp.case_payment(e, 'collection', r.id, v_from + 10 + ((r.n - 1) % (k->>'returns')::int / 4)::int, f);
    end loop;
    v_mk := erp.retail_case_mark(e, 14, v_mk);
  end if;

  -- 9. Lo que vence este mes. El cliente del concurso no paga ninguna cuota hasta febrero
  for r in select i.id, i.partner_id, i.due_date from erp.invoices i
           where i.company_id = e and i.invoice_type = 'sale' and i.due_date between v_from and v_to and i.partner_id not in (c_set)
             and not (i.partner_id = c_bad and i.invoice_date < '2026-02-01')
             and not exists (select 1 from erp.payment_applications x where x.invoice_id = i.id and x.unapplied_on is null) order by i.due_date, i.invoice_no loop
    perform erp.case_payment(e, 'collection', r.partner_id, r.due_date, r.id);
  end loop;
  -- la empresa nueva paga su primera factura, con los suplidos, el 14 de febrero; y la última, en marzo
  if m in (2, 3) then
    select id into f from erp.invoices where company_id = e and partner_id = c_set and invoice_type = 'sale' order by invoice_date desc limit 1;
    perform erp.case_payment(e, 'collection', c_set, v_from + 13, f);
  end if;
  v_mk := erp.retail_case_mark(e, 9, v_mk);

  -- 15. El 20 del mes siguiente al trimestre: modelos 420, 111 y 115
  if m in (1, 4, 7, 10) then
    v_due := erp.case_balance(e, '4750', v_from + 19);
    if v_due > 0 then
      perform erp.case_entry(e, v_from + 19, 'Pago del modelo 420 · ' || case m when 1 then '4T de 2025' else (m / 3) || 'T' end, jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
    end if;
    for r in select g.account_no, erp.case_balance(e, g.account_no, v_from + 19) as due from erp.gl_accounts g
             where m > 1 and g.company_id = e and g.account_type = 'posting' and g.account_no like '4751%' order by g.account_no loop
      if r.due > 0 then
        perform erp.case_entry(e, v_from + 19, 'Pago del modelo ' || case when r.account_no = '47510001' then '111' else '115' end || ' · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array(r.account_no, r.due, 0), jsonb_build_array('57200001', 0, r.due)));
      end if;
    end loop;
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;

  -- 4. Los suplidos de la empresa nueva: la notaría y el registro, a nombre del cliente
  if m = 1 then
    perform erp.post_outlay(jsonb_build_object('company_id', e, 'partner_id', c_set, 'date', '2026-01-20', 'amount', 380, 'description', 'Notaría: escritura de constitución', 'document_no', 'NOT-114', 'client_named', true));
    perform erp.post_outlay(jsonb_build_object('company_id', e, 'partner_id', c_set, 'date', '2026-01-20', 'amount', (k->>'outlays')::numeric - 380, 'description', 'Registro Mercantil: inscripción', 'document_no', 'REG-207', 'client_named', true));
    v_mk := erp.retail_case_mark(e, 4, v_mk);
  end if;

  -- 7. La nómina (asiento resumen): el coste incluye la Seguridad Social de la empresa, el 24 % del total
  select sum(round((x->>1)::numeric * 0.24, 2)), sum((x->>1)::numeric) into v_ss, v_g from jsonb_array_elements(k->'wages') x;
  v_g := v_g - v_ss; v_irpf := round(v_g * 0.15, 2); v_ssw := round(v_g * 0.0635, 2); v_ss_prev := erp.case_balance(e, '476', v_to);
  select jsonb_agg(jsonb_build_array(q.acc, q.v, 0) order by q.acc) into v_lines from (
    select x->>0 as acc, (x->>1)::numeric - round((x->>1)::numeric * 0.24, 2) as v from jsonb_array_elements(k->'wages') x
    union all select '642' || right(x->>0, 5), round((x->>1)::numeric * 0.24, 2) from jsonb_array_elements(k->'wages') x) q;
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' (asiento resumen)', v_lines || jsonb_build_array(jsonb_build_array('4751', 0, v_irpf),
    jsonb_build_array('47600001', 0, v_ss + v_ssw), jsonb_build_array('46500001', 0, v_g - v_irpf - v_ssw)));
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_g - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_g - v_irpf - v_ssw)));
  if v_ss_prev > 0 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_ss_prev, 0), jsonb_build_array('57200001', 0, v_ss_prev)));
  end if;
  v_mk := erp.retail_case_mark(e, 7, v_mk);
  -- 8. La amortización
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('68100001', k->'depreciation', 0), jsonb_build_array('28170001', 0, k->'depreciation')));
  v_mk := erp.retail_case_mark(e, 8, v_mk);

  -- 5 y 11. La constitución: 1.000 con los suplidos en enero y el resto en febrero
  if m in (1, 2) then
    perform erp.contract_certify(jsonb_build_object('contract_id', ct, 'date', v_to, 'withholding_code', v_wh,
      'amount', case m when 1 then (k->>'setup_first')::numeric else (k->>'setup_price')::numeric - (k->>'setup_first')::numeric end) || case m when 1 then jsonb_build_object('outlay', k->'outlays') else '{}'::jsonb end);
    perform erp.contract_month_end(e, 2026, m);
    if m = 2 then perform erp.contract_close(ct, v_to); end if;
    v_mk := erp.retail_case_mark(e, case m when 1 then 5 else 11 end, v_mk);
  end if;
  -- 6. En enero, la revisión queda hecha y sin facturar
  if m = 1 then
    perform erp.wip_month_end(e, 2026, 1);
    v_mk := erp.retail_case_mark(e, 6, v_mk);
  end if;
  -- 10 y 12. En febrero se factura con descuento, y un cliente entra en concurso
  if m = 2 then
    perform erp.bill_hours(jsonb_build_object('job_id', j_rev, 'date', v_to, 'amount', k->'review', 'withholding_code', v_wh));
    v_mk := erp.retail_case_mark(e, 10, v_mk);
    for r in select i.id from erp.invoices i where i.company_id = e and i.partner_id = c_bad and i.invoice_date < '2026-02-01' order by i.invoice_date loop
      perform erp.impair_receivable(jsonb_build_object('invoice_id', r.id, 'impair_date', v_to));
    end loop;
    v_mk := erp.retail_case_mark(e, 12, v_mk);
  end if;
  -- 13 y 16. Desde marzo, el trabajo por horas se factura el último día (en «hasta el cierre», el de diciembre lo haces tú)
  if m >= 3 and (m < 12 or p_mode = 'full') then
    perform erp.bill_hours(jsonb_build_object('job_id', j_hour, 'date', v_to, 'withholding_code', v_wh,
      'amount', round((select w.standard from erp.wip_figures(e, v_to) w where w.job_id = j_hour) * (k->>'hourly_pct')::numeric / 100, 2)));
    v_mk := erp.retail_case_mark(e, case m when 12 then 16 else 13 end, v_mk);
  end if;
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- y el IGIC del 4.º trimestre
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $function$
;
