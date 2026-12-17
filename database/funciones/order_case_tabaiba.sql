-- =====================================================================
-- erp.order_case_tabaiba · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing 0122_activity_based_costing   →   la vigente es la de 0122_activity_based_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_case_tabaiba(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare c text; papel uuid; rent uuid; sumi uuid; gest uuid; cli1 uuid; cli2 uuid; cli3 uuid; f1 uuid; f2 uuid; v jsonb;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '60100001:Compras de materias primas', '62100001:Renting de la impresora',
    '62200001:Mantenimiento de la maquinaria', '62300001:Gestoría', '62500001:Primas de seguros', '62800001:Energía',
    '64000001:Sueldos del taller (mano de obra directa)', '64000002:Sueldo del encargado del taller',
    '70100001:Ventas de trabajos de imprenta', '33000001:Productos en curso', '71000001:Variación de existencias de productos en curso'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  select partner_id into papel from erp.create_partner(e, 'vendor',   'Papelera Ficticia del Atlántico SL',  'B38201018');
  select partner_id into rent  from erp.create_partner(e, 'vendor',   'Renting Ficticio de Maquinaria SL',   'B38202024');
  select partner_id into sumi  from erp.create_partner(e, 'creditor', 'Servicios Ficticios del Polígono SL', 'B38203030');
  select partner_id into gest  from erp.create_partner(e, 'creditor', 'Gestoría Ficticia Dorta',             erp.syn_nif(38204040));
  select partner_id into cli1  from erp.create_partner(e, 'customer', 'Editorial Ficticia Drago SL',         'B38205050');
  select partner_id into cli2  from erp.create_partner(e, 'customer', 'Eventos Ficticios Insulares SL',      'B38206066');
  select partner_id into cli3  from erp.create_partner(e, 'customer', 'Viajes Ficticios Teide SL',           'B38207072');

  -- 1. Constitución
  perform erp.equity_incorporation(jsonb_build_object('company_id', e, 'date', '2026-01-02', 'capital', 40000, 'bank_account_no', '57200001'));
  perform erp.case_mark(e, 1);
  -- 2. La tasa predeterminada de 2026 (fijada antes de empezar el año)
  perform erp.save_overhead_rate(jsonb_build_object('company_id', e, 'year', 2026, 'budget_fixed', 72000, 'budget_variable', 24000, 'normal_hours', 4800));
  -- El taller (centro de producción), el almacén y los materiales
  insert into erp.cost_centers (company_id, code, name, name_en, description, description_en, kind, sort)
  values (e, '01', 'Taller de impresión', 'Print workshop', 'Imprime, corta y encuaderna los pedidos', 'Prints, cuts and binds the orders', 'production', 10)
  on conflict (company_id, code) do nothing;
  perform erp.save_stock_settings(jsonb_build_object('company_id', e, 'start_date', '2026-05-01', 'year', 2026, 'method', 'average'));
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'PAPEL', 'name', 'Papel', 'name_en', 'Paper', 'unit', 'kg',
    'stock_account', '310', 'purchase_account', '601', 'sort', 10));
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'TINTA', 'name', 'Tinta', 'name_en', 'Ink', 'unit', 'kg',
    'stock_account', '310', 'purchase_account', '601', 'sort', 20));
  -- Los tres pedidos de mayo: el cliente paga a la entrega (sin derecho de cobro por lo hecho antes, NRV 14.ª)
  perform erp.save_work_order(jsonb_build_object('company_id', e, 'code', 'P-101', 'description', 'Catálogos', 'description_en', 'Catalogues',
    'partner', cli1, 'center', '01', 'price', 9500, 'start_date', '2026-05-04'));
  perform erp.save_work_order(jsonb_build_object('company_id', e, 'code', 'P-102', 'description', 'Carteles', 'description_en', 'Posters',
    'partner', cli2, 'center', '01', 'price', 4800, 'start_date', '2026-05-04'));
  perform erp.save_work_order(jsonb_build_object('company_id', e, 'code', 'P-103', 'description', 'Folletos', 'description_en', 'Leaflets',
    'partner', cli3, 'center', '01', 'price', 12000, 'start_date', '2026-05-11'));
  -- 3. Compra de papel y tinta (la factura con material crea las entradas del kárdex)
  perform erp.case_invoice(e, 'purchase', papel, '2026-05-04', 'PA-51', 'Papel y tinta de mayo',
    '[{"account_no": "60100001", "amount": 4800, "tax_code": "IGIC7", "description": "Papel · 3.200 kg a 1,50", "material": "PAPEL", "quantity": 3200},
      {"account_no": "60100001", "amount": 900, "tax_code": "IGIC7", "description": "Tinta · 36 kg a 25,00", "material": "TINTA", "quantity": 36}]');
  perform erp.case_mark(e, 3);
  -- 4. Vales a los pedidos y una devolución (el almacén se queda a cero)
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'PAPEL', 'kind', 'issue', 'date', '2026-05-05', 'qty', 1200, 'order', 'P-101', 'note', 'Catálogos'));
  v := erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'TINTA', 'kind', 'issue', 'date', '2026-05-05', 'qty', 12, 'order', 'P-101', 'note', 'Catálogos'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'PAPEL', 'kind', 'issue', 'date', '2026-05-08', 'qty', 500, 'order', 'P-102', 'note', 'Carteles'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'TINTA', 'kind', 'issue', 'date', '2026-05-08', 'qty', 12, 'order', 'P-102', 'note', 'Carteles'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'TINTA', 'kind', 'return', 'date', '2026-05-12', 'qty', 4, 'return_of', v->>'id', 'note', 'Sobra de los catálogos'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'PAPEL', 'kind', 'issue', 'date', '2026-05-18', 'qty', 1500, 'order', 'P-103', 'note', 'Folletos'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'TINTA', 'kind', 'issue', 'date', '2026-05-18', 'qty', 16, 'order', 'P-103', 'note', 'Folletos'));
  -- 5. Horas de mano de obra y de máquina (partes de trabajo)
  perform erp.post_order_hours(jsonb_build_object('company_id', e, 'order', h.o, 'date', h.d, 'labour_hours', h.l, 'machine_hours', h.m, 'note', 'Parte de trabajo'))
  from (values ('P-101', '2026-05-08', 80, 75), ('P-101', '2026-05-15', 70, 65), ('P-102', '2026-05-22', 90, 60),
               ('P-103', '2026-05-22', 100, 90), ('P-103', '2026-05-29', 80, 70)) as h(o, d, l, m);
  -- 6. Entrega y factura de catálogos y carteles
  f1 := erp.case_invoice(e, 'sale', cli1, '2026-05-20', null, 'Pedido P-101 · catálogos',
    '[{"account_no": "70100001", "amount": 9500, "tax_code": "IGIC7", "description": "Catálogos (pedido P-101)"}]');
  perform erp.set_order_status(jsonb_build_object('company_id', e, 'order', 'P-101', 'status', 'delivered', 'date', '2026-05-20', 'invoice_id', f1));
  f2 := erp.case_invoice(e, 'sale', cli2, '2026-05-27', null, 'Pedido P-102 · carteles',
    '[{"account_no": "70100001", "amount": 4800, "tax_code": "IGIC7", "description": "Carteles (pedido P-102)"}]');
  perform erp.set_order_status(jsonb_build_object('company_id', e, 'order', 'P-102', 'status', 'delivered', 'date', '2026-05-27', 'invoice_id', f2));
  perform erp.case_mark(e, 6);
  -- 7. Gastos generales de fábrica
  perform erp.case_invoice(e, 'purchase', rent, '2026-05-31', 'RM-5', 'Renting de la impresora · mayo',
    '[{"account_no": "62100001", "amount": 3500, "tax_code": "IGIC7"}]');
  perform erp.case_invoice(e, 'purchase', sumi, '2026-05-31', 'SP-5', 'Energía y mantenimiento · mayo',
    '[{"account_no": "62800001", "amount": 1250, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62200001", "amount": 600, "tax_code": "IGIC7", "description": "Mantenimiento de la impresora"}]');
  perform erp.case_entry(e, '2026-05-31', 'Seguro del taller · mayo', '[["62500001", 600, 0], ["57200001", 0, 600]]');
  perform erp.case_mark(e, 7);
  -- 8. Nóminas (simplificado: sin recibos, pagadas en el mes)
  perform erp.case_entry(e, '2026-05-31', 'Nóminas de mayo (simplificado: mano de obra directa y encargado)',
    '[["64000001", 6300, 0], ["64000002", 2000, 0], ["57200001", 0, 8300]]');
  perform erp.case_mark(e, 8);
  -- 9. Gestoría (administración, con retención)
  perform erp.case_invoice(e, 'purchase', gest, '2026-05-31', 'GD-5', 'Gestoría de mayo',
    '[{"account_no": "62300001", "amount": 1500, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 9);
  -- Los costes reales del mes (sin el material): MO directa, indirectos fijos y variables, administración
  perform erp.save_order_month_costs(jsonb_build_object('company_id', e, 'year', 2026, 'month', 5, 'lines', '[
    {"concept": "labour", "account": "64000001", "description": "Mano de obra directa (420 h)", "amount": 6300},
    {"concept": "overhead_fixed", "account": "62100001", "description": "Renting de la impresora", "amount": 3500},
    {"concept": "overhead_fixed", "account": "64000002", "description": "Encargado del taller", "amount": 2000},
    {"concept": "overhead_fixed", "account": "62500001", "description": "Seguro del taller", "amount": 600},
    {"concept": "overhead_variable", "account": "62800001", "description": "Energía", "amount": 1250},
    {"concept": "overhead_variable", "account": "62200001", "description": "Mantenimiento", "amount": 600},
    {"concept": "admin", "account": "62300001", "description": "Gestoría", "amount": 1500}]'::jsonb));
  -- 10. Cierre del mes (en «hasta el cierre», lo hace quien estudia)
  if p_mode = 'full' then
    perform erp.order_month_close(e, 2026, 5);
  end if;
  -- 11. v0.83.0 · Costes ABC: las actividades y los consumos de mayo (solo análisis, sin asientos)
  perform erp.abc_case_tabaiba(e);
end $function$
;
