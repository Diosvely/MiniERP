-- =====================================================================
-- erp.construction_case_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.construction_case_month(e uuid, m integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  k jsonb := erp.construction_case_data(); v_from date := make_date(2026, m, 1); v_to date; v_fy uuid; v_mk int; r record; f uuid;
  v_a numeric; v_b numeric; a erp.contracts; b erp.contracts; sup uuid; sub uuid; landlord uuid; v_due numeric; v_lines jsonb;
  s_a numeric; s_b numeric; s_o numeric; v_ss numeric; v_g numeric; v_irpf numeric; v_ssw numeric; v_ss_prev numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_to := (v_from + interval '1 month')::date - 1;
  select id into v_fy from erp.fiscal_years where company_id = e and year = 2026;
  select * into a from erp.contracts where company_id = e and code = 'OBRAA';
  select * into b from erp.contracts where company_id = e and code = 'OBRAB';
  select id into sup      from erp.business_partners where company_id = e and vat_registration_no = 'B38241022';
  select id into sub      from erp.business_partners where company_id = e and vat_registration_no = 'B38241030';
  select id into landlord from erp.business_partners where company_id = e and vat_registration_no = 'B38241048';
  v_a := (k->'cost_a'->>(m - 1))::numeric; v_b := (k->'cost_b'->>(m - 1))::numeric;
  select coalesce(max(entry_no), 0) into v_mk from erp.journal_entries where fiscal_year_id = v_fy;

  -- 6. El alquiler de la oficina, el día 1
  f := erp.case_invoice(e, 'purchase', landlord, v_from, 'ALQ-' || to_char(v_from, 'MM'), 'Alquiler de la oficina',
         jsonb_build_array(jsonb_build_object('account_no', '62100001', 'amount', k->'rent', 'tax_code', 'IGIC7')), 'IRPF19');
  perform erp.case_payment(e, 'payment', landlord, v_from, f);
  v_mk := erp.retail_case_mark(e, 6, v_mk);
  -- 3. Los materiales, el día 5: una factura con una línea por obra
  if v_a > 0 then
    v_lines := jsonb_build_array(jsonb_build_object('account_no', '60100001', 'tax_code', 'IGIC7', 'amount', v_a * (k->>'mat_pct')::numeric / 100, 'description', 'Materiales de la nave'));
    if v_b > 0 then
      v_lines := v_lines || jsonb_build_object('account_no', '60100002', 'tax_code', 'IGIC7', 'amount', v_b * (k->>'mat_pct_b')::numeric / 100, 'description', 'Materiales de la vivienda');
    end if;
    perform erp.case_invoice(e, 'purchase', sup, v_from + 4, 'MAT-' || to_char(v_from, 'MM'), 'Materiales de obra', v_lines);
    v_mk := erp.retail_case_mark(e, 3, v_mk);
  end if;
  -- 13 y 14. Lo que vence este mes: certificaciones (60 días) y proveedores (30 días)
  for r in select i.id, i.invoice_type, i.partner_id, i.due_date from erp.invoices i where i.company_id = e and i.due_date between v_from and v_to
             and i.partner_id in (a.partner_id, b.partner_id, sup, sub)
             and not exists (select 1 from erp.payment_applications x where x.invoice_id = i.id and x.unapplied_on is null) order by i.due_date, i.invoice_no loop
    perform erp.case_payment(e, case r.invoice_type when 'sale' then 'collection' else 'payment' end, r.partner_id, r.due_date, r.id);
    v_mk := erp.retail_case_mark(e, case r.invoice_type when 'sale' then 13 else 14 end, v_mk);
  end loop;
  -- 15. El 20 del mes siguiente al trimestre: modelos 420 (si sale a ingresar), 111 y 115
  if m in (4, 7, 10) then
    v_due := erp.case_balance(e, '4750', v_from + 19);
    if v_due > 0 then
      perform erp.case_entry(e, v_from + 19, 'Pago del modelo 420 · ' || (m / 3) || 'T', jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
    end if;
    for r in select g.account_no, erp.case_balance(e, g.account_no, v_from + 19) as due from erp.gl_accounts g
             where g.company_id = e and g.account_type = 'posting' and g.account_no like '4751%' order by g.account_no loop
      if r.due > 0 then
        perform erp.case_entry(e, v_from + 19, 'Pago del modelo ' || case when r.account_no = '47510001' then '111' else '115' end || ' · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array(r.account_no, r.due, 0), jsonb_build_array('57200001', 0, r.due)));
      end if;
    end loop;
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
  -- 11. El 15 de septiembre, la vivienda va a costar más
  if m = 9 then perform erp.contract_revise(b.id, (k->>'revised_b')::numeric, (k->>'revised_on')::date); end if;

  -- 4. La subcontrata de la nave: sin IGIC en su factura (lo declara la constructora) y con el 5 % retenido
  if v_a > 0 then
    perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice', 'partner_id', sub, 'invoice_date', v_to,
      'external_document_no', 'SUB-' || to_char(v_to, 'MM'), 'description', 'Trabajos de la subcontrata · nave', 'contract_id', a.id, 'retention_pct', k->'retention',
      'lines', jsonb_build_array(jsonb_build_object('account_no', '60700001', 'tax_code', 'IGIC7_ISP', 'amount', v_a * (k->>'sub_pct')::numeric / 100))));
    v_mk := erp.retail_case_mark(e, 4, v_mk);
  end if;
  -- 5. La nómina, por obra (el coste incluye la Seguridad Social de la empresa: el 24 % del total)
  s_a := v_a * (100 - (k->>'sub_pct')::numeric - (k->>'mat_pct')::numeric) / 100; s_b := v_b * (100 - (k->>'mat_pct_b')::numeric) / 100; s_o := (k->>'office')::numeric;
  v_ss := round(s_a * 0.24, 2) + round(s_b * 0.24, 2) + round(s_o * 0.24, 2); v_g := s_a + s_b + s_o - v_ss; v_irpf := round(v_g * 0.15, 2); v_ssw := round(v_g * 0.0635, 2);
  v_ss_prev := erp.case_balance(e, '476', v_to);
  select jsonb_agg(q.l) into v_lines from (values
    (s_a, jsonb_build_array('64000001', s_a - round(s_a * 0.24, 2), 0)), (s_b, jsonb_build_array('64000002', s_b - round(s_b * 0.24, 2), 0)), (s_o, jsonb_build_array('64000003', s_o - round(s_o * 0.24, 2), 0)),
    (s_a, jsonb_build_array('64200001', round(s_a * 0.24, 2), 0)), (s_b, jsonb_build_array('64200002', round(s_b * 0.24, 2), 0)), (s_o, jsonb_build_array('64200003', round(s_o * 0.24, 2), 0))) q(v, l) where q.v > 0;
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' (asiento resumen)', v_lines || jsonb_build_array(jsonb_build_array('4751', 0, v_irpf),
    jsonb_build_array('47600001', 0, v_ss + v_ssw), jsonb_build_array('46500001', 0, v_g - v_irpf - v_ssw)));
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_g - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_g - v_irpf - v_ssw)));
  if v_ss_prev > 0 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_ss_prev, 0), jsonb_build_array('57200001', 0, v_ss_prev)));
  end if;
  v_mk := erp.retail_case_mark(e, 5, v_mk);
  -- 6. La amortización de la maquinaria
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('68100001', k->'depreciation', 0), jsonb_build_array('28130001', 0, k->'depreciation')));
  v_mk := erp.retail_case_mark(e, 6, v_mk);
  -- 7. La comisión del aval: 60.000 al 1 % anual
  if m >= 3 then
    v_due := round((k->>'bond')::numeric * (k->>'bond_pct')::numeric / 100 / 12, 2);
    perform erp.case_entry(e, v_to, 'Comisión del aval de la nave (' || to_char(v_to, 'MM/YYYY') || ')', jsonb_build_array(jsonb_build_array('62600001', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
    v_mk := erp.retail_case_mark(e, 7, v_mk);
  end if;
  -- 8 y 9. Las certificaciones del mes
  if v_a > 0 then
    perform erp.contract_certify(jsonb_build_object('contract_id', a.id, 'date', v_to, 'amount', k->'cert_a'));
    v_mk := erp.retail_case_mark(e, 8, v_mk);
  end if;
  if v_b > 0 then
    perform erp.contract_certify(jsonb_build_object('contract_id', b.id, 'date', v_to, 'amount', k->'cert_b'));
    v_mk := erp.retail_case_mark(e, 9, v_mk);
  end if;
  -- 10, 12 y 16. El ingreso por el avance del mes (en «hasta el cierre», el de diciembre lo haces tú)
  if v_a > 0 and (m < 12 or p_mode = 'full') then
    perform erp.contract_month_end(e, 2026, m);
    v_mk := erp.retail_case_mark(e, case m when 12 then 16 when 9 then 12 else 10 end, v_mk);
  end if;
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- y el IGIC del 4.º trimestre
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $function$
;
