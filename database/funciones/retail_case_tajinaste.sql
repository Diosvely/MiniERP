-- =====================================================================
-- erp.retail_case_tajinaste · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.retail_case_tajinaste(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  k jsonb := erp.retail_case_data(); c text; i int; v uuid; opening uuid; v_sup_acc text; v_entry uuid;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  -- La nómina va como asiento resumen y la apertura de proveedores se paga con asientos: modo guiado
  update erp.companies set control_mode = 'guided' where id = e;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57000001:Caja', '57200001:Banco', '21500001:Instalaciones y mobiliario de la tienda',
    '28150001:Amortización acumulada de instalaciones y mobiliario', '10000001:Capital social', '11300001:Reservas voluntarias',
    '62100001:Alquiler del local', '62800001:Luz', '62900001:Limpieza y seguridad', '62200001:Mantenimiento',
    '62700001:Publicidad', '64000001:Sueldos y salarios', '64200001:Seguridad Social a cargo de la empresa',
    '46500001:Remuneraciones pendientes de pago', '47600001:Organismos de la Seguridad Social, acreedores',
    '68100001:Amortización del inmovilizado material'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;

  -- 2. Las familias, con sus cuentas, su margen objetivo, su IGIC y su plazo de pago (y un proveedor para cada una)
  for i in 1..5 loop
    perform erp.save_goods_family(jsonb_build_object('company_id', e, 'code', k->'code'->>(i - 1), 'name', k->'name'->>(i - 1),
      'name_en', k->'name_en'->>(i - 1), 'target_margin', k->'margin'->>(i - 1), 'tax_code', k->'tax'->>(i - 1),
      'payment_days', k->'pdays'->>(i - 1), 'sort', i * 10,
      'stock_account_no', '3000000' || i, 'purchase_account_no', '6000000' || i, 'sales_account_no', '7000000' || i,
      'variation_account_no', '6100000' || i, 'rebate_account_no', case when i = 4 then '60900001' end));
    select partner_id into v from erp.create_partner(e, 'vendor', k->'vendor'->>(i - 1), k->'vendor_vat'->>(i - 1));
    update erp.business_partners set payment_days = (k->'pdays'->>(i - 1))::int where id = v;
  end loop;
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'surface_m2', 600));
  perform erp.create_partner(e, 'creditor', 'Inmuebles Ficticios del Puerto SL', 'B38211058');
  perform erp.create_partner(e, 'creditor', 'Energía Ficticia Canaria SL',       'B38211066');
  perform erp.create_partner(e, 'creditor', 'Servicios Ficticios Teide SL',      'B38211074');
  select partner_id, account_no into opening, v_sup_acc from erp.create_partner(e, 'vendor', 'Proveedores varios (saldo de apertura)', 'B38211082');

  -- 1. El balance de apertura (01-01-2026)
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  select v_entry, e, x.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x.acc), x.d, x.c,
         case when x.acc = v_sup_acc then opening end
  from (values (1, '21500001', 360000::numeric, 0::numeric), (2, '28150001', 0, 72000),
               (3, '30000001', (k->'open'->>0)::numeric, 0), (4, '30000002', (k->'open'->>1)::numeric, 0),
               (5, '30000003', (k->'open'->>2)::numeric, 0), (6, '30000004', (k->'open'->>3)::numeric, 0),
               (7, '30000005', (k->'open'->>4)::numeric, 0), (8, '57200001', 60000, 0),
               (9, v_sup_acc, 0, 300000), (10, '10000001', 0, 100000), (11, '11300001', 0, 69500)) x(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  perform erp.retail_case_mark(e, 1, 0);

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.retail_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'tajinaste_rojo', p_mode, 2)
  on conflict (company_id) do update set next_month = 2, mode = excluded.mode, updated_at = now();
end $function$
;
