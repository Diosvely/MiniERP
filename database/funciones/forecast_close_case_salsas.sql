-- =====================================================================
-- erp.forecast_close_case_salsas · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0126_forecast_accuracy   →   la vigente es la de 0126_forecast_accuracy
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_close_case_salsas(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare cli1 uuid; cli2 uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if not exists (select 1 from erp.customer_orders where company_id = e and order_no = 'PED-0518') then return; end if;
  if exists (select 1 from erp.invoices where company_id = e and invoice_type = 'sale' and description = 'Mojos · mayo (3) · pedido PED-0518') then return; end if;
  select id into cli1 from erp.business_partners where company_id = e and name = 'Supermercados Ficticios Isleños SL';
  select id into cli2 from erp.business_partners where company_id = e and name = 'Tienda Gourmet Ficticia SL';
  if not exists (select 1 from erp.forecast_runs where company_id = e and cutoff_date = date '2026-05-15') then
    perform erp.save_forecast(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15'));
  end if;
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-22', null, 'Mojos · mayo (3) · pedido PED-0518',
    '[{"account_no": "70100001", "amount": 7200, "tax_code": "IGIC7", "description": "Mojo rojo · 120 cajas", "product": "R", "quantity": 120},
      {"account_no": "70100001", "amount": 5580, "tax_code": "IGIC7", "description": "Mojo verde · 90 cajas", "product": "V", "quantity": 90}]');
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-26', null, 'Mojos · mayo (4)',
    '[{"account_no": "70100001", "amount": 6600, "tax_code": "IGIC7", "description": "Mojo rojo · 110 cajas", "product": "R", "quantity": 110},
      {"account_no": "70100001", "amount": 2790, "tax_code": "IGIC7", "description": "Mojo verde · 45 cajas", "product": "V", "quantity": 45}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-05-27', null, 'Mojo picón · pedido PED-0521',
    '[{"account_no": "70100001", "amount": 2800, "tax_code": "IGIC7", "description": "Mojo picón · 40 cajas", "product": "P", "quantity": 40}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-05-29', null, 'Mojo picón · mayo (2)',
    '[{"account_no": "70100001", "amount": 350, "tax_code": "IGIC7", "description": "Mojo picón · 5 cajas", "product": "P", "quantity": 5}]');
  perform erp.case_mark(e, 36);
  if not exists (select 1 from erp.payroll_runs where company_id = e and period = date '2026-05-31' and kind = 'monthly') then
    perform erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-05-31'));
  end if;
  perform erp.case_mark(e, 37);
end $function$
;
