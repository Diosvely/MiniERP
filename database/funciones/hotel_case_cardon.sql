-- =====================================================================
-- erp.hotel_case_cardon · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_case_cardon(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare c text; v uuid; v_entry uuid; dir_p uuid; x record;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  -- La nómina va como asiento resumen y la amortización como asiento del mes: modo guiado
  update erp.companies set control_mode = 'guided' where id = e;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57000001:Caja', '57200001:Banco', '21100001:Construcciones (edificio del hotel)',
    '21500001:Instalaciones y mobiliario del hotel', '28110001:Amortización acumulada de construcciones',
    '28150001:Amortización acumulada de instalaciones y mobiliario', '17000001:Préstamo a largo plazo',
    '10000001:Capital social', '11300001:Reservas voluntarias', '70500001:Prestación de servicios · alojamiento',
    '70500002:Prestación de servicios · restauración', '62300001:Comisiones de agencias online',
    '62900001:Lavandería', '60200001:Amenities de habitaciones', '62900002:Menaje y lencería de restauración',
    '62900003:Asesoría y gastos de oficina', '62700001:Invitaciones a clientes', '62700002:Publicidad',
    '62200001:Materiales de mantenimiento', '62800001:Energía', '62500001:Primas de seguros', '63100001:Tributos locales',
    '64000001:Sueldos · Habitaciones', '64000002:Sueldos · Alimentos y bebidas', '64000003:Sueldos · Administración',
    '64000004:Sueldos · Comercial', '64000005:Sueldos · Mantenimiento',
    '64200001:Seguridad Social · Habitaciones', '64200002:Seguridad Social · Alimentos y bebidas',
    '64200003:Seguridad Social · Administración', '64200004:Seguridad Social · Comercial', '64200005:Seguridad Social · Mantenimiento',
    '64900001:Comidas de personal · Habitaciones', '64900002:Comidas de personal · Alimentos y bebidas',
    '64900003:Comidas de personal · Administración', '64900004:Comidas de personal · Comercial',
    '64900005:Comidas de personal · Mantenimiento', '46500001:Remuneraciones pendientes de pago',
    '47600001:Organismos de la Seguridad Social, acreedores', '68100001:Amortización del inmovilizado material',
    '66230001:Intereses de deudas con entidades de crédito'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;

  -- 2. Departamentos (y cada subcuenta al suyo), paquetes y la cocina como familia de mercancía
  perform erp.setup_hotel_departments(e);
  perform erp.adjust_account(e, '759', 'Ingresos por servicios diversos (no-show)');
  perform erp.adjust_account(e, '438', 'Anticipos de clientes');
  perform erp.save_goods_family(jsonb_build_object('company_id', e, 'code', 'COC', 'name', 'Cocina y bar', 'name_en', 'Kitchen and bar',
    'target_margin', 70, 'tax_code', 'IGIC7', 'payment_days', 30, 'sort', 10, 'stock_account_no', '30000001',
    'purchase_account_no', '60000001', 'sales_account_no', '70500002', 'variation_account_no', '61000001'));
  for x in select * from (values ('70500001', 'HAB'), ('62300001', 'HAB'), ('62900001', 'HAB'), ('60200001', 'HAB'),
      ('64000001', 'HAB'), ('64200001', 'HAB'), ('64900001', 'HAB'),
      ('70500002', 'AYB'), ('60000001', 'AYB'), ('61000001', 'AYB'), ('62900002', 'AYB'), ('64000002', 'AYB'), ('64200002', 'AYB'), ('64900002', 'AYB'),
      ('62900003', 'ADM'), ('64000003', 'ADM'), ('64200003', 'ADM'), ('64900003', 'ADM'),
      ('62700001', 'COM'), ('62700002', 'COM'), ('64000004', 'COM'), ('64200004', 'COM'), ('64900004', 'COM'),
      ('62200001', 'MAN'), ('64000005', 'MAN'), ('64200005', 'MAN'), ('64900005', 'MAN'),
      ('62800001', 'ENE'),
      ('68100001', 'BAJ'), ('62500001', 'BAJ'), ('63100001', 'BAJ'), ('66230001', 'BAJ'), ('75900001', 'BAJ')) t(acc, dept) loop
    perform erp.assign_account_department(jsonb_build_object('company_id', e, 'account_no', x.acc, 'department', x.dept));
  end loop;
  perform erp.save_bundle(jsonb_build_object('company_id', e, 'code', 'TI', 'name', 'Todo incluido', 'name_en', 'All inclusive',
    'parts', '[{"name": "Alojamiento", "name_en": "Room", "account_no": "70500001", "price": 130},
               {"name": "Comida y bebida (2 × 50)", "name_en": "Food and drink (2 × 50)", "account_no": "70500002", "price": 100}]'::jsonb));
  perform erp.save_bundle(jsonb_build_object('company_id', e, 'code', 'AD', 'name', 'Alojamiento y desayuno', 'name_en', 'Bed and breakfast',
    'parts', '[{"name": "Alojamiento", "name_en": "Room", "account_no": "70500001", "price": 130},
               {"name": "Desayuno (2 × 15)", "name_en": "Breakfast (2 × 15)", "account_no": "70500002", "price": 30}]'::jsonb));
  perform erp.save_bundle(jsonb_build_object('company_id', e, 'code', 'SA', 'name', 'Solo alojamiento', 'name_en', 'Room only',
    'parts', '[{"name": "Alojamiento", "name_en": "Room", "account_no": "70500001", "price": 130}]'::jsonb));
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'template', 'hotel', 'rooms', 100));

  -- Los terceros (todos ficticios)
  select partner_id into v from erp.create_partner(e, 'customer', 'Turoperador Ficticio Europa Sur SL', 'B38221008');
  update erp.business_partners set payment_days = 60 where id = v;
  select partner_id into dir_p from erp.create_partner(e, 'customer', 'Clientes directos (ficticios)');
  perform erp.create_partner(e, 'customer', 'Clientes de la agencia online (ficticios)');
  perform erp.create_partner(e, 'creditor', 'Agencia Online Ficticia de Reservas SL', 'B38221016', 'mainland');   -- v1.8.0: es de fuera de Canarias, así que su comisión va con inversión del sujeto pasivo
  select partner_id into v from erp.create_partner(e, 'vendor', 'Alimentación Ficticia del Sur SL', 'B38221024');
  update erp.business_partners set payment_days = 30 where id = v;
  perform erp.create_partner(e, 'creditor', 'Servicios Hoteleros Ficticios SL', 'B38221032');
  perform erp.create_partner(e, 'creditor', 'Energía Ficticia del Sur SL', 'B38221040');
  perform erp.create_partner(e, 'creditor', 'Seguros Ficticios Canarios SA', 'A38221057');

  -- 1. El balance de apertura (01-01-2026): los depósitos de enero ya cobrados están en la 438
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  select v_entry, e, x2.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x2.acc), x2.d, x2.c,
         case when x2.acc = '43800001' then dir_p end
  from (values (1, '21100001', 4000000::numeric, 0::numeric), (2, '21500001', 1800000, 0), (3, '28110001', 0, 600000),
               (4, '28150001', 0, 720000), (5, '30000001', 8000, 0), (6, '57200001', 300000, 0), (7, '43800001', 0, 20000),
               (8, '17000001', 0, 1600000), (9, '10000001', 0, 1500000), (10, '11300001', 0, 1668000)) x2(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  perform erp.retail_case_mark(e, 1, 0);

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.hotel_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'cardon_azul', p_mode, 2)
  on conflict (company_id) do update set case_key = excluded.case_key, next_month = 2, mode = excluded.mode, updated_at = now();
end $function$
;
