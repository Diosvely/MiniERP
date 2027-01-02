-- =====================================================================
-- erp.fx_case_salsas · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_case_salsas(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  cust uuid; spice uuid; chili uuid; f uuid; v_407 uuid; v_adv text;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.invoices where company_id = e and currency_code <> 'EUR') then return; end if;
  if not exists (select 1 from erp.loans where company_id = e and kind = 'leasing') then return; end if;
  v_407 := erp.adjust_account(e, '407', 'Anticipos a proveedores');
  v_adv := (select account_no from erp.gl_accounts where id = v_407);
  select partner_id into cust  from erp.create_partner(e, 'customer', 'Hot Sauce Imports (ficticio)', null, 'non_eu');
  select partner_id into spice from erp.create_partner(e, 'vendor',   'Spice Traders (ficticio)', null, 'non_eu');
  select partner_id into chili from erp.create_partner(e, 'vendor',   'Chili Growers Co. (ficticio)', null, 'non_eu');

  -- 50. La venta de exportación en dólares
  select invoice_id into f from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'document_kind', 'invoice',
    'partner_id', cust, 'invoice_date', '2026-09-15', 'description', 'Exportación de salsas · 10.000 USD a 1,10 (tipo ficticio)',
    'currency_code', 'USD', 'fx_rate', 1.10,
    'lines', jsonb_build_array(jsonb_build_object('account_no', '70100001', 'amount', 10000, 'tax_code', 'IGIC_EXP',
                                                  'description', 'Salsas para exportación'))));
  perform erp.case_mark(e, 50);
  -- 51. El cobro parcial: 6.000 USD
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'collection', 'partner_id', cust,
    'payment_date', '2026-10-15', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.05,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount_fc', 6000))));
  perform erp.case_mark(e, 51);
  -- 52. La compra de especias en dólares (0166: con su material, que entra en el almacén y sale entero a la molienda)
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'ESPECIAS', 'name', 'Especias', 'name_en', 'Spices', 'unit', 'kg',
    'stock_account', '310', 'purchase_account', '601', 'sort', 20));
  select invoice_id into f from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice',
    'partner_id', spice, 'invoice_date', '2026-11-15', 'external_document_no', 'ST-2026-1115',
    'description', 'Especias · 5.000 USD a 1,06 (tipo ficticio)', 'currency_code', 'USD', 'fx_rate', 1.06,
    'lines', jsonb_build_array(jsonb_build_object('account_no', '60100001', 'amount', 5000, 'tax_code', 'IGIC_NS',
                                                  'description', 'Especias · 500 kg', 'material', 'ESPECIAS', 'quantity', 500))));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ESPECIAS', 'kind', 'issue', 'date', '2026-11-15', 'qty', 500,
    'center', '02', 'note', 'Especias a la molienda'));
  perform erp.case_mark(e, 52);
  -- 53. El anticipo de 2.000 USD a otro proveedor: factura de anticipo y su pago el mismo día (sin diferencia)
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', chili,
    'payment_date', '2026-12-01', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.07,
    'applications', jsonb_build_array(jsonb_build_object('amount_fc', 2000, 'invoice_id',
      (select invoice_id from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice',
         'partner_id', chili, 'invoice_date', '2026-12-01', 'external_document_no', 'CG-2026-1201', 'is_advance', true,
         'description', 'Anticipo de chiles para 2027 · 2.000 USD a 1,07 (tipo ficticio)', 'currency_code', 'USD', 'fx_rate', 1.07,
         'lines', jsonb_build_array(jsonb_build_object('account_no', v_adv, 'amount', 2000, 'tax_code', 'IGIC_NS',
                                                       'description', 'Anticipo de chiles')))))))));
  perform erp.case_mark(e, 53);
  -- 54. El pago de los 5.000 USD de las especias
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', spice,
    'payment_date', '2026-12-20', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.04,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount_fc', 5000))));
  perform erp.case_mark(e, 54);
end $function$
;
