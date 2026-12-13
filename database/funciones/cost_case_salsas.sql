-- =====================================================================
-- erp.cost_case_salsas · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0111_process_costing 0112_process_costing_wip 0113_standard_costing 0115_budget 0116_payroll_agreement   →   la vigente es la de 0116_payroll_agreement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_case_salsas(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  c text; agri uuid; dist uuid; envs uuid; maq uuid; sumi uuid; gest uuid; cli1 uuid; cli2 uuid;
  f uuid; v_jan uuid; v_feb uuid; v_mar uuid;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) or exists (select 1 from erp.cost_months m where m.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '60100001:Compras de materias primas', '60200001:Compras de otros aprovisionamientos',
    '62300001:Gestoría', '62500001:Primas de seguros', '62800001:Suministros', '64000001:Sueldos y salarios',
    '64200001:Seguridad Social a cargo de la empresa', '70100001:Ventas de productos terminados', '21300001:Molino',
    '21300002:Envasadora', '35000001:Productos terminados', '71200001:Variación de existencias de productos terminados',
    '33000001:Productos en curso', '71000001:Variación de existencias de productos en curso'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  select partner_id into agri from erp.create_partner(e, 'vendor',   'Agrícola Ficticia del Valle SL',     'B38101010');
  select partner_id into dist from erp.create_partner(e, 'vendor',   'Distribuciones Ficticias Atlánticas SL', 'B38102026');
  select partner_id into envs from erp.create_partner(e, 'vendor',   'Envases Ficticios Canarios SL',     'B38103032');
  select partner_id into maq  from erp.create_partner(e, 'vendor',   'Maquinaria Industrial Ficticia SL', 'B38104048');
  select partner_id into sumi from erp.create_partner(e, 'creditor', 'Suministros Ficticios del Norte SL', 'B38105052');
  select partner_id into gest from erp.create_partner(e, 'creditor', 'Gestoría Ficticia Rivero',          erp.syn_nif(38201020));
  select partner_id into cli1 from erp.create_partner(e, 'customer', 'Supermercados Ficticios Isleños SL', 'B38106068');
  select partner_id into cli2 from erp.create_partner(e, 'customer', 'Tienda Gourmet Ficticia SL',        'B38107074');

  -- ============================== ENERO ==============================
  -- 1. Constitución
  perform erp.equity_incorporation(jsonb_build_object('company_id', e, 'date', '2026-01-01', 'capital', 60000, 'bank_account_no', '57200001'));
  perform erp.case_mark(e, 1);
  -- 2. Las dos máquinas: factura y ficha de inmovilizado (10 años: 400 € y 500 € al mes)
  f := erp.case_invoice(e, 'purchase', maq, '2026-01-01', 'MQ-1', 'Molino y envasadora',
         '[{"account_no": "21300001", "amount": 48000, "tax_code": "IGIC7", "description": "Molino"},
           {"account_no": "21300002", "amount": 60000, "tax_code": "IGIC7", "description": "Envasadora"}]');
  perform erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Molino', 'asset_account_no', '21300001', 'cost', 48000,
    'useful_life_months', 120, 'start_date', '2026-01-01', 'acquisition_date', '2026-01-01', 'invoice_id', f));
  perform erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Envasadora', 'asset_account_no', '21300002', 'cost', 60000,
    'useful_life_months', 120, 'start_date', '2026-01-01', 'acquisition_date', '2026-01-01', 'invoice_id', f));
  perform erp.case_mark(e, 2);
  -- 3. Compras de materiales (601 y 602). AF-67: la verdura y el aceite, con IGIC 0 %
  perform erp.case_invoice(e, 'purchase', agri, '2026-01-05', 'AG-1', 'Verdura de enero',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1600, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 1200, "tax_code": "IGIC0", "description": "Pimienta picona · 200 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-01-05', 'DA-1', 'Aceite, vinagre y especias de enero',
    '[{"account_no": "60100001", "amount": 6225, "tax_code": "IGIC0", "description": "Aceite · 1.245 kg"},
      {"account_no": "60100001", "amount": 330, "tax_code": "IGIC7", "description": "Vinagre · 330 kg"},
      {"account_no": "60100001", "amount": 1080, "tax_code": "IGIC7", "description": "Sal y especias · 135 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-01-07', 'EN-1', 'Envases de enero',
    '[{"account_no": "60200001", "amount": 3240, "tax_code": "IGIC7", "description": "Frasco y tapa · 10.800 u"},
      {"account_no": "60200001", "amount": 540, "tax_code": "IGIC7", "description": "Etiqueta · 10.800 u"},
      {"account_no": "60200001", "amount": 540, "tax_code": "IGIC7", "description": "Caja de cartón · 900 u"}]');
  perform erp.case_mark(e, 3);
  -- 4. Suministros (628) y gestoría (623, con retención)
  perform erp.case_invoice(e, 'purchase', sumi, '2026-01-31', 'SU-1', 'Suministros de enero',
    '[{"account_no": "62800001", "amount": 200, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 890, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 180, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-01-31', 'GE-1', 'Gestoría de enero',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 4);
  -- 5. Nóminas (simplificado: sueldos y Seguridad Social, pagados en el mes)
  perform erp.case_entry(e, '2026-01-31', 'Nóminas de enero (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 10000, 0], ["64200001", 3100, 0], ["57200001", 0, 13100]]');
  perform erp.case_mark(e, 5);
  -- 6. Seguro de la fábrica, exento
  perform erp.case_entry(e, '2026-01-31', 'Seguro de la fábrica · enero', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 6);
  -- 7. Amortización de enero
  perform erp.post_depreciation(e, '2026-01-31');
  perform erp.case_mark(e, 7);
  -- 8. Ventas de enero (AF-68: el tipo de las ventas de mojo, pendiente de validar)
  perform erp.case_invoice(e, 'sale', cli1, '2026-01-20', null, 'Mojos · enero',
    '[{"account_no": "70100001", "amount": 21000, "tax_code": "IGIC7", "description": "Mojo rojo · 350 cajas"},
      {"account_no": "70100001", "amount": 17360, "tax_code": "IGIC7", "description": "Mojo verde · 280 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-01-25', null, 'Mojo picón · enero',
    '[{"account_no": "70100001", "amount": 10500, "tax_code": "IGIC7", "description": "Mojo picón · 150 cajas"}]');
  perform erp.case_mark(e, 8);

  -- ============================= FEBRERO =============================
  -- 10. Compras de febrero: el pimiento verde, a 4,30 €/kg
  perform erp.case_invoice(e, 'purchase', agri, '2026-02-05', 'AG-2', 'Verdura de febrero',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1720, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 1200, "tax_code": "IGIC0", "description": "Pimienta picona · 200 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-02-05', 'DA-2', 'Aceite, vinagre y especias de febrero',
    '[{"account_no": "60100001", "amount": 6125, "tax_code": "IGIC0", "description": "Aceite · 1.225 kg"},
      {"account_no": "60100001", "amount": 330, "tax_code": "IGIC7", "description": "Vinagre · 330 kg"},
      {"account_no": "60100001", "amount": 1000, "tax_code": "IGIC7", "description": "Sal y especias · 125 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-02-07', 'EN-2', 'Envases de febrero',
    '[{"account_no": "60200001", "amount": 3060, "tax_code": "IGIC7", "description": "Frasco y tapa · 10.200 u"},
      {"account_no": "60200001", "amount": 510, "tax_code": "IGIC7", "description": "Etiqueta · 10.200 u"},
      {"account_no": "60200001", "amount": 510, "tax_code": "IGIC7", "description": "Caja de cartón · 850 u"}]');
  perform erp.case_mark(e, 10);
  -- 11. Suministros y gestoría de febrero
  perform erp.case_invoice(e, 'purchase', sumi, '2026-02-28', 'SU-2', 'Suministros de febrero',
    '[{"account_no": "62800001", "amount": 200, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 760, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 170, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-02-28', 'GE-2', 'Gestoría de febrero',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 11);
  -- 12. Nóminas de febrero
  perform erp.case_entry(e, '2026-02-28', 'Nóminas de febrero (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 9675, 0], ["64200001", 3000, 0], ["57200001", 0, 12675]]');
  perform erp.case_mark(e, 12);
  -- 13. Seguro de la fábrica de febrero
  perform erp.case_entry(e, '2026-02-28', 'Seguro de la fábrica · febrero', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 13);
  -- 14. Amortización de febrero
  perform erp.post_depreciation(e, '2026-02-28');
  perform erp.case_mark(e, 14);
  -- 15. Ventas de febrero
  perform erp.case_invoice(e, 'sale', cli1, '2026-02-20', null, 'Mojos · febrero',
    '[{"account_no": "70100001", "amount": 22800, "tax_code": "IGIC7", "description": "Mojo rojo · 380 cajas"},
      {"account_no": "70100001", "amount": 14880, "tax_code": "IGIC7", "description": "Mojo verde · 240 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-02-25', null, 'Mojo picón · febrero',
    '[{"account_no": "70100001", "amount": 14700, "tax_code": "IGIC7", "description": "Mojo picón · 210 cajas"}]');
  perform erp.case_mark(e, 15);

  -- ============================== MARZO ==============================
  -- v0.74.0 · El aceite sube a 5,20 €/kg, el pimiento verde vuelve a 4,00 €/kg y se fabrica menos (800 cajas)
  -- 17. Compras de marzo
  perform erp.case_invoice(e, 'purchase', agri, '2026-03-05', 'AG-3', 'Verdura de marzo',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1400, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 350 kg"},
      {"account_no": "60100001", "amount": 600, "tax_code": "IGIC0", "description": "Pimienta picona · 100 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-03-05', 'DA-3', 'Aceite, vinagre y especias de marzo',
    '[{"account_no": "60100001", "amount": 5460, "tax_code": "IGIC0", "description": "Aceite · 1.050 kg a 5,20"},
      {"account_no": "60100001", "amount": 280, "tax_code": "IGIC7", "description": "Vinagre · 280 kg"},
      {"account_no": "60100001", "amount": 920, "tax_code": "IGIC7", "description": "Sal y especias · 115 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-03-07', 'EN-3', 'Envases de marzo',
    '[{"account_no": "60200001", "amount": 2880, "tax_code": "IGIC7", "description": "Frasco y tapa · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Etiqueta · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Caja de cartón · 800 u"}]');
  perform erp.case_mark(e, 17);
  -- 18. Suministros y gestoría de marzo
  perform erp.case_invoice(e, 'purchase', sumi, '2026-03-31', 'SU-3', 'Suministros de marzo',
    '[{"account_no": "62800001", "amount": 190, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 566, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 160, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-03-31', 'GE-3', 'Gestoría de marzo',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 18);
  -- 19. Nóminas de marzo
  perform erp.case_entry(e, '2026-03-31', 'Nóminas de marzo (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 9675, 0], ["64200001", 3000, 0], ["57200001", 0, 12675]]');
  perform erp.case_mark(e, 19);
  -- 20. Seguro de la fábrica de marzo
  perform erp.case_entry(e, '2026-03-31', 'Seguro de la fábrica · marzo', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 20);
  -- 21. Amortización de marzo
  perform erp.post_depreciation(e, '2026-03-31');
  perform erp.case_mark(e, 21);
  -- 22. Ventas de marzo
  perform erp.case_invoice(e, 'sale', cli1, '2026-03-20', null, 'Mojos · marzo',
    '[{"account_no": "70100001", "amount": 25200, "tax_code": "IGIC7", "description": "Mojo rojo · 420 cajas"},
      {"account_no": "70100001", "amount": 18600, "tax_code": "IGIC7", "description": "Mojo verde · 300 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-03-25', null, 'Mojo picón · marzo',
    '[{"account_no": "70100001", "amount": 8400, "tax_code": "IGIC7", "description": "Mojo picón · 120 cajas"}]');
  perform erp.case_mark(e, 22);

  -- La analítica: centros y productos
  perform erp.save_cost_setup(jsonb_build_object('company_id', e,
    'centers', '[
      {"code": "01", "name": "Recepción y limpieza", "name_en": "Receiving and cleaning", "kind": "production", "sort": 10, "out_unit": "kg", "base": "in", "normal_scrap_pct": 10, "normal_capacity": 1000,
       "description": "Lava, limpia y pesa la verdura (merma normal del 10 %)", "description_en": "Washes, cleans and weighs the vegetables (10 % normal scrap)"},
      {"code": "02", "name": "Molienda y mezcla", "name_en": "Grinding and mixing", "kind": "production", "sort": 20, "out_unit": "kg", "base": "out", "normal_capacity": 2500,
       "description": "Muele y mezcla con aceite, vinagre y especias; el mojo reposa antes de envasarse", "description_en": "Grinds and mixes with oil, vinegar and spices; the mojo rests before filling"},
      {"code": "03", "name": "Envasado", "name_en": "Filling", "kind": "production", "sort": 30, "out_unit": "jar", "base": "out", "normal_capacity": 10000,
       "description": "Llena y tapa los frascos de 250 g", "description_en": "Fills and caps the 250 g jars"},
      {"code": "04", "name": "Etiquetado y embalado", "name_en": "Labelling and packing", "kind": "production", "sort": 40, "out_unit": "box", "base": "out", "normal_capacity": 850,
       "description": "Dos procesos en un centro: etiqueta y mete 12 frascos en cada caja", "description_en": "Two processes in one centre: labels and packs 12 jars per box"},
      {"code": "05", "name": "Terminado", "name_en": "Finished goods", "kind": "finished", "sort": 50, "out_unit": "box", "base": "in", "normal_capacity": 850,
       "description": "Recibe lo acabado y acumula lo general de fábrica que no se puede asignar", "description_en": "Receives finished goods and collects the general factory costs that cannot be assigned"},
      {"code": "47", "name": "Mermas", "name_en": "Scrap", "kind": "scrap", "sort": 60,
       "description": "Los kilos perdidos y su coste (informativo)", "description_en": "The kilos lost and their cost (for information)"},
      {"code": "90", "name": "Administración (no incorporable)", "name_en": "Administration (not a production cost)", "kind": "outside", "sort": 90,
       "description": "Lo que no es coste de producción: va a la PyG", "description_en": "What is not a production cost: it goes to the P&L"}]'::jsonb,
    'products', '[
      {"code": "R", "name": "Mojo rojo", "name_en": "Red mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 60},
      {"code": "V", "name": "Mojo verde", "name_en": "Green mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 62},
      {"code": "P", "name": "Mojo picón", "name_en": "Hot mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 70}]'::jsonb));

  -- v0.74.0 · La ficha de costo 2026 (§3.2 del diseño v0.74.0)
  perform erp.cost_case_salsas_standards(e);

  -- El parte de enero
  v_jan := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 1,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 400, "unit": "kg", "amount": 1600},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 200, "unit": "kg", "amount": 1200},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 200},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2700},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 405, "unit": "kg", "amount": 2025},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 300, "unit": "kg", "amount": 1500},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 45, "unit": "kg", "amount": 360},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 30, "unit": "kg", "amount": 240},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 3000},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 650},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3600, "unit": "unit", "amount": 1080},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 2400, "unit": "unit", "amount": 720},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2500},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 240},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3600, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 2400, "unit": "unit", "amount": 120},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 300, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 200, "unit": "unit", "amount": 120},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1800},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 180},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1800},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 400, "qty_out": 360, "qty_scrap": 40},
      {"center": "01", "product": "P", "qty_in": 200, "qty_out": 180, "qty_scrap": 20},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 360, "qty_out": 900},
      {"center": "02", "product": "P", "qty_in": 180, "qty_out": 600},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 900, "qty_out": 3600},
      {"center": "03", "product": "P", "qty_in": 600, "qty_out": 2400},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3600, "qty_out": 300},
      {"center": "04", "product": "P", "qty_in": 2400, "qty_out": 200},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 300, "qty_out": 300},
      {"center": "05", "product": "P", "qty_in": 200, "qty_out": 200}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 350}, {"product": "V", "boxes": 280}, {"product": "P", "boxes": 150}]'::jsonb));

  -- El parte de febrero (§4 del diseño v0.73.0): 20 kg de merma anormal en el verde (CC 01) y 100 kg de mojo verde en
  -- reposo al 50 % de la conversión (CC 02)
  v_feb := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 2,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 400, "unit": "kg", "amount": 1720},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 200, "unit": "kg", "amount": 1200},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 200},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2700},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 385, "unit": "kg", "amount": 1925},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 300, "unit": "kg", "amount": 1500},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 35, "unit": "kg", "amount": 280},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 30, "unit": "kg", "amount": 240},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2900},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 600},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3000, "unit": "unit", "amount": 900},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 2400, "unit": "unit", "amount": 720},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2400},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 160},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3000, "unit": "unit", "amount": 150},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 2400, "unit": "unit", "amount": 120},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 250, "unit": "unit", "amount": 150},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 200, "unit": "unit", "amount": 120},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1700},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 170},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1675},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 400, "qty_out": 340, "qty_scrap": 60},
      {"center": "01", "product": "P", "qty_in": 200, "qty_out": 180, "qty_scrap": 20},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 340, "qty_out": 750, "wip_qty": 100, "wip_pct": 50},
      {"center": "02", "product": "P", "qty_in": 180, "qty_out": 600},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 750, "qty_out": 3000},
      {"center": "03", "product": "P", "qty_in": 600, "qty_out": 2400},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3000, "qty_out": 250},
      {"center": "04", "product": "P", "qty_in": 2400, "qty_out": 200},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 250, "qty_out": 250},
      {"center": "05", "product": "P", "qty_in": 200, "qty_out": 200}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 380}, {"product": "V", "boxes": 240}, {"product": "P", "boxes": 210}]'::jsonb));

  -- v0.74.0 · El parte de marzo (§3.3 del diseño v0.74.0): aceite a 5,20 €/kg; 800 cajas, por debajo de la capacidad
  -- normal; los 100 kg de mojo verde en curso de febrero se terminan. Mano de obra, amortización, jefe de planta y
  -- seguro, fijos; agua, energía y otros, variables (la regla de siempre de erp.cost_default_behavior)
  v_mar := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 3,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 350, "unit": "kg", "amount": 1400},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 100, "unit": "kg", "amount": 600},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000, "behavior": "fixed"},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 190, "behavior": "variable"},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2808},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 360, "unit": "kg", "amount": 1872},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 150, "unit": "kg", "amount": 780},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 85, "unit": "kg", "amount": 85},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 45, "unit": "kg", "amount": 45},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 40, "unit": "kg", "amount": 320},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 15, "unit": "kg", "amount": 120},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2900, "behavior": "fixed"},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 470, "behavior": "variable"},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400, "behavior": "fixed"},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3600, "unit": "unit", "amount": 1080},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 1200, "unit": "unit", "amount": 360},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2400, "behavior": "fixed"},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 96, "behavior": "variable"},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500, "behavior": "fixed"},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3600, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 1200, "unit": "unit", "amount": 60},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 300, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 100, "unit": "unit", "amount": 60},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1700, "behavior": "fixed"},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 160, "behavior": "variable"},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1675, "behavior": "fixed"},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450, "behavior": "fixed"},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 350, "qty_out": 315, "qty_scrap": 35},
      {"center": "01", "product": "P", "qty_in": 100, "qty_out": 90, "qty_scrap": 10},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 315, "qty_out": 900},
      {"center": "02", "product": "P", "qty_in": 90, "qty_out": 300},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 900, "qty_out": 3600},
      {"center": "03", "product": "P", "qty_in": 300, "qty_out": 1200},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3600, "qty_out": 300},
      {"center": "04", "product": "P", "qty_in": 1200, "qty_out": 100},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 300, "qty_out": 300},
      {"center": "05", "product": "P", "qty_in": 100, "qty_out": 100}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 420}, {"product": "V", "boxes": 300}, {"product": "P", "boxes": 120}]'::jsonb));

  -- 9 y 16. Cerrar enero y luego febrero (en «hasta el cierre», los dos quedan en borrador: los cierra quien estudia)
  if p_mode = 'full' then
    perform erp.close_cost_month(v_jan);
    perform erp.close_cost_month(v_feb);
  end if;
  -- 23. Marzo queda en borrador en los dos modos: se cierra después de febrero (v0.74.0)

  -- v0.76.0 · El presupuesto 2026 (§3.1 del diseño v0.76.0), aprobado, en los dos modos
  perform erp.cost_case_salsas_budget(e);

  -- v0.77.0 · 24. La nómina de abril (§3 del diseño v0.77.0), en los dos modos
  perform erp.cost_case_salsas_payroll(e);
end $function$
;
