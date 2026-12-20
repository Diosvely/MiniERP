-- =====================================================================
-- erp.forecast_case_salsas · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast 0126_forecast_accuracy 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_case_salsas(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare cli1 uuid; cli2 uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.customer_orders where company_id = e) then return; end if;
  if not exists (select 1 from erp.cost_products where company_id = e and code = 'R') then return; end if;
  select id into cli1 from erp.business_partners where company_id = e and name = 'Supermercados Ficticios Isleños SL';
  select id into cli2 from erp.business_partners where company_id = e and name = 'Tienda Gourmet Ficticia SL';
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-06', null, 'Mojos · mayo (1)',
    '[{"account_no": "70100001", "amount": 7200, "tax_code": "IGIC7", "description": "Mojo rojo · 120 cajas", "product": "R", "quantity": 120},
      {"account_no": "70100001", "amount": 4960, "tax_code": "IGIC7", "description": "Mojo verde · 80 cajas", "product": "V", "quantity": 80}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-05-08', null, 'Mojo picón · mayo (1)',
    '[{"account_no": "70100001", "amount": 3150, "tax_code": "IGIC7", "description": "Mojo picón · 45 cajas", "product": "P", "quantity": 45}]');
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-13', null, 'Mojos · mayo (2)',
    '[{"account_no": "70100001", "amount": 5400, "tax_code": "IGIC7", "description": "Mojo rojo · 90 cajas", "product": "R", "quantity": 90},
      {"account_no": "70100001", "amount": 3410, "tax_code": "IGIC7", "description": "Mojo verde · 55 cajas", "product": "V", "quantity": 55}]');
  perform erp.case_mark(e, 34);
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-0518', 'partner_id', cli1, 'product', 'R',
    'boxes', 120, 'price', 60, 'delivery_date', '2026-05-22', 'note', 'Confirmado por correo (ficticio)'));
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-0518', 'partner_id', cli1, 'product', 'V',
    'boxes', 90, 'price', 62, 'delivery_date', '2026-05-22', 'note', 'Confirmado por correo (ficticio)'));
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-0521', 'partner_id', cli2, 'product', 'P',
    'boxes', 40, 'price', 70, 'delivery_date', '2026-05-27', 'note', 'Confirmado por teléfono (ficticio)'));
  perform erp.save_fixed_contract(jsonb_build_object('company_id', e, 'concept', 'Seguro de la fábrica', 'concept_en', 'Factory insurance',
    'scope', 'factory', 'account', '625', 'amount', 450, 'start_date', '2026-01-01'));
  perform erp.save_fixed_contract(jsonb_build_object('company_id', e, 'concept', 'Gestoría', 'concept_en', 'Accounting advisory',
    'scope', 'admin', 'account', '623', 'amount', 300, 'start_date', '2026-01-01'));
  -- Las horas de mayo: las mismas que abril (la nómina en borrador las usa)
  insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours, overtime_kind)
  select h.company_id, h.employee_id, date '2026-05-31', h.center_id, h.normal_hours, h.extra_hours, h.overtime_kind
  from erp.payroll_hours h where h.company_id = e and h.period = date '2026-04-30'
    and not exists (select 1 from erp.payroll_hours x where x.company_id = e and x.period = date '2026-05-31');
  insert into erp.forecast_settings (company_id, cutoff_date) values (e, date '2026-05-15') on conflict (company_id) do nothing;
  perform erp.case_mark(e, 35);
  -- v0.87.0 · 36 y 37. La foto del 15 de mayo y el cierre real de mayo (§3.1 del diseño v0.87.0)
  perform erp.forecast_close_case_salsas(e);
  -- v0.89.0 · 38 a 41. Las inversiones financieras de junio a octubre (§3.1 del diseño v0.89.0)
  perform erp.fa_case_salsas(e);
end $function$
;
