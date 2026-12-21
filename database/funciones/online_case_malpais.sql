-- =====================================================================
-- erp.online_case_malpais · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.online_case_malpais(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare k jsonb := erp.online_case_data(); c text; v uuid; v_entry uuid; v_sup uuid; v_sup_acc text; x record;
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
  foreach c in array array['57000001:Caja', '57200001:Banco', '20600001:Tienda online (aplicación)', '28060001:Amortización acumulada de aplicaciones informáticas',
    '21500001:Instalaciones del almacén', '28150001:Amortización acumulada de otras instalaciones', '10000001:Capital social', '11300001:Reservas voluntarias',
    '62600001:Comisiones de la pasarela de pago', '62400001:Transportes de ventas · Web', '62400002:Transportes de ventas · Marketplace',
    '62300001:Comisiones del marketplace', '62300002:Despacho de aduanas · Web', '62300003:Despacho de aduanas · Marketplace',
    '62700001:Publicidad de la web', '62100001:Alquiler del almacén', '62900001:Programa de la tienda online',
    '64000001:Sueldos y salarios', '64200001:Seguridad Social a cargo de la empresa', '46500001:Remuneraciones pendientes de pago',
    '47600001:Organismos de la Seguridad Social, acreedores', '68000001:Amortización del inmovilizado intangible',
    '68100001:Amortización del inmovilizado material', '70500001:Envío cobrado · Web'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;

  -- 2. Los dos canales: familia (ventas, coste y almacén), departamento, política de devoluciones e intermediario de cobro
  for x in select * from (values ('WEB', 'Web propia', 'Own website', 1), ('MKT', 'Marketplace', 'Marketplace', 2)) t(code, name, name_en, i) loop
    perform erp.save_goods_family(jsonb_build_object('company_id', e, 'code', x.code, 'name', x.name, 'name_en', x.name_en, 'target_margin', 60,
      'tax_code', k->'tax', 'payment_days', 30, 'sort', x.i * 10, 'stock_account_no', '3000000' || x.i, 'purchase_account_no', '6000000' || x.i,
      'sales_account_no', '7000000' || x.i, 'variation_account_no', '6100000' || x.i));
    perform erp.save_department(jsonb_build_object('company_id', e, 'code', x.code, 'name', x.name, 'name_en', x.name_en, 'kind', 'operating', 'sort', x.i * 10));
  end loop;
  update erp.goods_families set shipping_account_id = (select id from erp.gl_accounts where company_id = e and account_no = '70500001')
  where company_id = e and code = 'WEB';
  perform erp.save_department(jsonb_build_object('company_id', e, 'code', 'COMUN', 'name', 'Comunes', 'name_en', 'Common', 'kind', 'undistributed', 'sort', 30));
  for x in select * from (values ('70000001', 'WEB'), ('70500001', 'WEB'), ('60000001', 'WEB'), ('61000001', 'WEB'), ('62600001', 'WEB'),
      ('62400001', 'WEB'), ('62300002', 'WEB'), ('62700001', 'WEB'),
      ('70000002', 'MKT'), ('60000002', 'MKT'), ('61000002', 'MKT'), ('62300001', 'MKT'), ('62400002', 'MKT'), ('62300003', 'MKT'),
      ('62100001', 'COMUN'), ('62900001', 'COMUN'), ('64000001', 'COMUN'), ('64200001', 'COMUN'), ('68000001', 'COMUN'), ('68100001', 'COMUN')) t(acc, dept) loop
    perform erp.assign_account_department(jsonb_build_object('company_id', e, 'account_no', x.acc, 'department', x.dept));
  end loop;
  perform erp.save_return_policy(jsonb_build_object('company_id', e, 'family', 'WEB', 'valid_from', '2026-01-01', 'return_rate', k->'web_rate', 'resale_pct', k->'resale',
    'liability_account_no', '49990001', 'returns_account_no', '70800001', 'right_account_no', '30000003'));
  perform erp.save_return_policy(jsonb_build_object('company_id', e, 'family', 'MKT', 'valid_from', '2026-01-01', 'return_rate', k->'mkt_rate', 'resale_pct', k->'resale',
    'liability_account_no', '49990002', 'returns_account_no', '70800002', 'right_account_no', '30000004'));
  perform erp.save_intermediary(jsonb_build_object('company_id', e, 'code', 'MKT', 'name', 'Marketplace (ficticio)', 'kind', 'marketplace',
    'commission_pct', k->'mkt_fee_pct', 'commission_account_no', '62300001'));
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'template', 'online'));

  -- Los terceros (todos ficticios)
  select partner_id into v from erp.create_partner(e, 'vendor', 'Laboratorio Ficticio del Aloe SL', 'B38231007');
  update erp.business_partners set payment_days = 30 where id = v;
  perform erp.create_partner(e, 'creditor', 'Naves Ficticias del Sur SL', 'B38231015');
  perform erp.create_partner(e, 'creditor', 'Transportes Ficticios Entre Islas SL', 'B38231023');
  perform erp.create_partner(e, 'creditor', 'Publicidad Ficticia Alisios SL', 'B38231031');
  perform erp.create_partner(e, 'creditor', 'Programas Ficticios Teide SL', 'B38231049');
  select partner_id, account_no into v_sup, v_sup_acc from erp.create_partner(e, 'vendor', 'Proveedores varios (saldo de apertura)', 'B38231056');

  -- 1. El balance de apertura (01-01-2026): con el pasivo por las devoluciones que se esperan de diciembre
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  select v_entry, e, x2.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x2.acc), x2.d, x2.c,
         case when x2.acc = v_sup_acc then v_sup end
  from (values (1, '20600001', 24000::numeric, 0::numeric), (2, '21500001', 36000, 0), (3, '28060001', 0, 6000), (4, '28150001', 0, 3600),
               (5, '30000001', 12000, 0), (6, '30000002', 6000, 0), (7, '30000003', 1620, 0), (8, '30000004', 1080, 0), (9, '57200001', 60000, 0),
               (10, v_sup_acc, 0, 45000), (11, '49990001', 0, (k#>>'{opening,WEB}')::numeric), (12, '49990002', 0, (k#>>'{opening,MKT}')::numeric),
               (13, '10000001', 0, 60000), (14, '11300001', 0, 17100)) x2(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  perform erp.retail_case_mark(e, 1, 0);

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.online_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'malpais_cosmetica', p_mode, 2)
  on conflict (company_id) do update set case_key = excluded.case_key, next_month = 2, mode = excluded.mode, updated_at = now();
end $function$
;
