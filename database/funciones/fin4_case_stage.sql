-- =====================================================================
-- erp.fin4_case_stage · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related 0139_workforce_capacity 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fin4_case_stage(e uuid, p_stage integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f erp.invoices; v uuid; q int;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if p_stage = 1 then
    -- 56. Se cobra una factura que estaba pendiente (si no, el banco no llega) y se paga el seguro de 2027, entero a gasto: el error
    select i.* into f from erp.invoices i where i.company_id = e and i.invoice_no = 'F-2026-0002';
    perform erp.case_payment(e, 'collection', f.partner_id, '2026-12-15', f.id);
    perform erp.case_entry(e, '2026-12-28', 'Seguro de la fábrica de 2027 · cargado entero a gasto de 2026', '[["62500001", 2400, 0], ["57200001", 0, 2400]]');
    perform erp.case_mark(e, 56);
  elsif p_stage = 2 then
    -- Los pasos de cierre que quedaban: 42, 48, 49 y 55
    perform erp.post_depreciation(e, '2026-12-31');                                       perform erp.case_mark(e, 49);
    perform erp.loan_year_end(e, '2026-12-31');                                           perform erp.case_mark(e, 48);
    perform erp.fa_year_end(jsonb_build_object('company_id', e, 'date', '2026-12-31', 'values', jsonb_build_array(
      jsonb_build_object('asset_id', (select x.id from erp.financial_assets x where x.company_id = e and x.code = 'ACC-01'), 'unit_price', 10.80),
      jsonb_build_object('asset_id', (select x.id from erp.financial_assets x where x.company_id = e and x.code = 'PART-01'), 'recoverable', 2600))));
    perform erp.case_mark(e, 42);
    perform erp.fx_year_end(e, '2026-12-31', '{"USD": 1.08}');                            perform erp.case_mark(e, 55);
    -- 57. Lo que ajusta: el concurso de un cliente mediano: el que debe lo más cercano a 15.000 € (v1.0.0; antes, el que más debía) · 58. Lo que solo se cuenta: el incendio
    select i.partner_id into v from erp.open_items(e, '2026-12-31') i where i.invoice_type = 'sale' group by i.partner_id order by abs(sum(i.pending) - 15000), sum(i.pending) limit 1;
    perform erp.register_subsequent_event(jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-02-15', 'kind', 'adjusts',
      'description', 'Un cliente entra en concurso de acreedores', 'partner_id', v,
      'notes', 'Ya no podía pagar en diciembre: la deuda existía el 31-12.'));
    perform erp.case_mark(e, 57);
    perform erp.register_subsequent_event(jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-03-10', 'kind', 'disclosure',
      'description', 'Incendio en el almacén de envases', 'estimated_effect', 15000, 'notes', 'Cubierto en parte por el seguro.'));
  elsif p_stage = 3 then
    -- 59. El impuesto y el cierre de 2026 · 60. La formulación
    for q in 1..4 loop perform erp.post_tax_settlement(e, 'IGIC', 2026, q); end loop;
    perform erp.corporate_tax_post(e, 2026);
    perform erp.close_fiscal_year(e, 2026, true);
    perform erp.case_mark(e, 59);
    perform erp.formulate_accounts(e, 2026, '2027-03-31');
  elsif p_stage = 4 then
    -- 61. El molino durará 6 años y no 10 (y la amortización de enero, ya con la cuota nueva)
    select a.id into v from erp.fixed_assets a where a.company_id = e and a.name = 'Molino';
    perform erp.estimate_change(jsonb_build_object('asset_id', v, 'date', '2027-01-01', 'new_life_months', 72,
      'reason', 'Se desgasta más de lo previsto: durará 6 años en total, y no 10'));
    perform erp.post_depreciation(e, '2027-01-31');
    perform erp.case_mark(e, 61);
    -- 62. El aceite, de precio medio a FIFO
    perform erp.inventory_method_change(e, '2027-01-01', 'fifo', 'Materias primas · de precio medio a FIFO');
    perform erp.case_mark(e, 62);
    -- 63. Pimienta comprada a la empresa del socio por 6.000: vale 5.000
    select partner_id into v from erp.create_partner(e, 'vendor', 'Finca El Socio, S.L. (ficticia)', 'B38211090');
    perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'PIMIENTA', 'name', 'Pimienta', 'name_en', 'Pepper', 'unit', 'kg',   -- 0166
      'stock_account', '310', 'purchase_account', '601', 'sort', 30));
    perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice', 'partner_id', v,
      'invoice_date', '2027-02-05', 'external_document_no', 'FES-2027-001', 'description', 'Pimienta · 1.000 kg a la empresa del socio',
      'related_party', true, 'relation', 'shareholder_company', 'fair_value', 5000,
      'lines', '[{"account_no": "60100001", "amount": 6000, "tax_code": "IGIC7", "description": "Pimienta · 1.000 kg", "material": "PIMIENTA", "quantity": 1000}]'::jsonb));
    perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'PIMIENTA', 'kind', 'issue', 'date', '2027-02-05', 'qty', 1000,
      'center', '02', 'note', 'Pimienta a la molienda'));
    perform erp.case_mark(e, 63);
    -- 64. El error del seguro, descubierto en abril, y los cuatro meses ya pasados
    v := (erp.prior_period_adjustment(jsonb_build_object('company_id', e, 'kind', 'error', 'affected_year', 2026, 'date', '2027-04-20',
      'description', 'El seguro de 2027 se cargó entero a gasto de 2026', 'account_no', '480', 'amount', 2400, 'tax_rate', 25,
      'release_account_no', '62500001', 'release_start', '2027-01-01', 'release_months', 12))->>'id')::uuid;
    perform erp.prior_period_release(v, '2027-04-30');
    perform erp.case_mark(e, 64);
  end if;
end $function$
;
