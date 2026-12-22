-- =====================================================================
-- erp.construction_case_jable · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.construction_case_jable(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare k jsonb := erp.construction_case_data(); c text; v_entry uuid; v_a uuid; v_b uuid; v uuid;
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

  -- Los terceros (todos ficticios)
  select partner_id into v_a from erp.create_partner(e, 'customer', 'Almacenes Ficticios del Sureste SL', 'B38241014');
  select partner_id into v_b from erp.create_partner(e, 'customer', 'Particular de la vivienda (ficticio)', '87654321X');
  update erp.business_partners set payment_days = 60 where id in (v_a, v_b);
  select partner_id into v from erp.create_partner(e, 'vendor', 'Materiales Ficticios de Obra SL', 'B38241022');
  update erp.business_partners set payment_days = 30 where id = v;
  select partner_id into v from erp.create_partner(e, 'vendor', 'Estructuras Ficticias del Norte SL', 'B38241030');
  update erp.business_partners set payment_days = 30 where id = v;
  perform erp.create_partner(e, 'creditor', 'Oficinas Ficticias del Puerto SL', 'B38241048');

  -- 2. Los dos contratos, con su departamento y sus cuentas de gasto
  perform erp.save_contract(jsonb_build_object('company_id', e, 'code', 'OBRAA', 'name', 'Nave industrial', 'name_en', 'Industrial warehouse', 'partner_id', v_a,
    'price', 1200000, 'estimated_cost', 1000000, 'start_date', '2026-03-01', 'end_date', '2027-06-30', 'tax_code', 'IGIC7', 'customer_promoter', true, 'building_work', true, 'retention_pct', k->'retention',
    'warranty_months', 12, 'certification_amount', k->'cert_a', 'cost_accounts', '["601", "607", "640", "642"]'::jsonb));
  perform erp.save_contract(jsonb_build_object('company_id', e, 'code', 'OBRAB', 'name', 'Vivienda unifamiliar', 'name_en', 'Single-family house', 'partner_id', v_b,
    'price', 300000, 'estimated_cost', 270000, 'start_date', '2026-06-01', 'end_date', '2027-03-31', 'tax_code', 'IGIC7', 'customer_promoter', false, 'building_work', true, 'retention_pct', k->'retention',
    'warranty_months', 12, 'certification_amount', k->'cert_b', 'cost_accounts', '["601", "640", "642"]'::jsonb));

  foreach c in array array['57200001:Banco', '21300001:Maquinaria de obra', '28130001:Amortización acumulada de maquinaria', '10000001:Capital social', '11300001:Reservas voluntarias',
    '64000003:Sueldos y salarios · Oficina', '64200003:Seguridad Social a cargo de la empresa · Oficina', '62100001:Alquiler de la oficina', '62600001:Comisión del aval',
    '68100001:Amortización del inmovilizado material', '46500001:Remuneraciones pendientes de pago', '47600001:Organismos de la Seguridad Social, acreedores'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  perform erp.save_department(jsonb_build_object('company_id', e, 'code', 'ESTR', 'name', 'Estructura', 'name_en', 'Overhead', 'kind', 'undistributed', 'sort', 90));
  foreach c in array array['64000003', '64200003', '62100001', '62600001', '68100001'] loop
    perform erp.assign_account_department(jsonb_build_object('company_id', e, 'account_no', c, 'department', 'ESTR'));
  end loop;
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'template', 'construction'));

  -- 1. El balance de apertura (01-01-2026)
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2026), '2026-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select v_entry, e, x.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x.acc), x.d, x.c
  from (values (1, '21300001', 240000::numeric, 0::numeric), (2, '28130001', 0, 48000), (3, '57200001', 260000, 0),
               (4, '10000001', 0, 150000), (5, '11300001', 0, 302000)) x(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  perform erp.retail_case_mark(e, 1, 0);

  -- Enero, ahora; el resto, por meses (erp.case_continue)
  perform erp.construction_case_month(e, 1, p_mode);
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'jable_oscuro', p_mode, 2)
  on conflict (company_id) do update set case_key = excluded.case_key, next_month = 2, mode = excluded.mode, updated_at = now();
end $function$
;
