-- =====================================================================
-- erp.advisory_case_mareta · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case 0141_shorter_case_loads   →   la vigente es la de 0141_shorter_case_loads
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.advisory_case_mareta(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare k jsonb := erp.advisory_case_data(); c text; v_entry uuid; v uuid; v_pyme uuid; v_self uuid; v_bad uuid; n int; v_inc text; v_wh text := k->>'withholding';
  kinds text[] := array['Panadería', 'Ferretería', 'Librería', 'Peluquería', 'Carpintería', 'Frutería', 'Floristería', 'Cafetería', 'Lavandería', 'Papelería'];
  zones text[] := array['del Norte', 'del Sur', 'del Puerto', 'del Valle', 'de la Costa', 'del Mirador'];
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  -- La nómina va como asiento resumen y la amortización como asiento del mes: modo guiado
  update erp.companies set control_mode = 'guided' where id = e;
  perform erp.create_fiscal_year(e, y) from generate_series(2025, 2026) y where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = y);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '21700001:Equipos informáticos y mobiliario', '28170001:Amortización acumulada de equipos', '10000001:Capital social', '11300001:Reservas voluntarias',
    '64000001:Sueldos y salarios · Socio', '64000002:Sueldos y salarios · Sénior', '64000003:Sueldos y salarios · Júnior', '64000004:Sueldos y salarios · Administración',
    '64200001:Seguridad Social a cargo de la empresa · Socio', '64200002:Seguridad Social a cargo de la empresa · Sénior', '64200003:Seguridad Social a cargo de la empresa · Júnior',
    '64200004:Seguridad Social a cargo de la empresa · Administración', '62100001:Alquiler del despacho', '62500001:Seguro de responsabilidad civil', '62900001:Programa de gestión',
    '62900002:Otros gastos del despacho', '68100001:Amortización del inmovilizado material', '46500001:Remuneraciones pendientes de pago', '47600001:Organismos de la Seguridad Social, acreedores'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;

  -- Los terceros (todos ficticios, con NIF inventados)
  perform erp.create_partner(e, 'creditor', 'Locales Ficticios del Centro SL', erp.syn_cif('B', 3861001));
  perform erp.create_partner(e, 'creditor', 'Programas Ficticios de Gestión SL', erp.syn_cif('B', 3861002));
  perform erp.create_partner(e, 'creditor', 'Seguros Ficticios de la Isla SL', erp.syn_cif('B', 3861003));
  perform erp.create_partner(e, 'creditor', 'Suministros Ficticios de Oficina SL', erp.syn_cif('B', 3861004));
  perform erp.create_partner(e, 'customer', kinds[(x - 1) % 10 + 1] || ' Ficticia ' || zones[(x - 1) / 10 + 1] || ' SL', erp.syn_cif('B', 3860000 + x)) from generate_series(1, 60) x;
  perform erp.create_partner(e, 'customer', 'Autónomo ' || lpad(x::text, 2, '0') || ' (ficticio)', erp.syn_nif(100 + x)) from generate_series(1, 20) x;
  perform erp.create_partner(e, 'customer', 'Particular ' || lpad(x::text, 2, '0') || ' (ficticio)', erp.syn_nif(200 + x)) from generate_series(1, 2 * (k->>'returns')::int) x;
  perform erp.create_partner(e, 'customer', 'Bodegas Ficticias del Barranco SL', erp.syn_cif('B', 3860101));
  perform erp.create_partner(e, 'customer', 'Empresa Nueva Ficticia SL', erp.syn_cif('B', 3860102));
  perform erp.create_partner(e, 'customer', 'Transportes Ficticios del Teno SL', erp.syn_cif('B', 3860103));
  update erp.business_partners set payment_days = 14 where company_id = e and partner_type = 'customer' and name not like 'Particular %';

  -- P1 · los puestos, con su coste y su tarifa, y las personas
  perform erp.save_rate_card(jsonb_build_object('company_id', e, 'code', q.c, 'name', q.n, 'name_en', q.en, 'valid_from', '2025-01-01', 'monthly_cost', q.cost, 'monthly_hours', 160, 'standard_rate', q.rate, 'sort', q.s))
  from (values ('SOCIO', 'Socio', 'Partner', 6000, 90, 10), ('SENIOR', 'Técnico sénior', 'Senior', 3520, 60, 20), ('JUNIOR', 'Técnico júnior', 'Junior', 2400, 40, 30)) q(c, n, en, cost, rate, s);
  perform erp.save_service_staff(jsonb_build_object('company_id', e, 'code', q.c, 'name', q.n, 'grade', q.g, 'start_date', '2025-01-01'))
  from (values ('S1', 'Socio 1 (ficticio)', 'SOCIO'), ('T1', 'Sénior 1 (ficticio)', 'SENIOR'), ('T2', 'Sénior 2 (ficticio)', 'SENIOR'),
               ('J1', 'Júnior 1 (ficticio)', 'JUNIOR'), ('J2', 'Júnior 2 (ficticio)', 'JUNIOR'), ('J3', 'Júnior 3 (ficticio)', 'JUNIOR')) q(c, n, g);

  -- los trabajos, cada uno con su cuenta de ingresos
  v_pyme := (erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'IGPYME', 'name', 'Igualas de pymes', 'name_en', 'Retainers · small companies', 'kind', 'retainer', 'tax_code', 'IGIC7', 'sort', 10))->>'id')::uuid;
  v_self := (erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'IGAUTO', 'name', 'Igualas de autónomos', 'name_en', 'Retainers · self-employed', 'kind', 'retainer', 'tax_code', 'IGIC7', 'sort', 20))->>'id')::uuid;
  perform erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'REVIS', 'name', 'Revisión contable por horas', 'name_en', 'Accounting review by the hour', 'kind', 'hourly', 'tax_code', 'IGIC7', 'sort', 30,
    'partner_id', (select id from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860101))));
  perform erp.save_contract(jsonb_build_object('company_id', e, 'code', 'CONST', 'name', 'Constitución de una empresa', 'name_en', 'Setting up a company', 'sort', 40, 'measure', 'hours', 'price', k->'setup_price',
    'estimated_hours', k->'setup_hours', 'start_date', '2026-01-01', 'end_date', '2026-02-28', 'tax_code', 'IGIC7', 'customer_promoter', false, 'building_work', false, 'warranty_months', 0,
    'partner_id', (select id from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860102))));
  perform erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'HORAS', 'name', 'Apoyo contable por horas', 'name_en', 'Accounting support by the hour', 'kind', 'hourly', 'tax_code', 'IGIC7', 'sort', 50,
    'partner_id', (select id from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860103))));
  perform erp.save_service_job(jsonb_build_object('company_id', e, 'code', 'RENTA', 'name', 'Declaraciones de la renta', 'name_en', 'Income tax returns', 'kind', 'other', 'tax_code', 'IGIC7', 'sort', 60));

  -- P2 · las 80 igualas
  perform erp.save_recurring(jsonb_build_object('company_id', e, 'partner_id', b.id, 'job_id', case when b.vat_registration_no like 'B%' then v_pyme else v_self end, 'description', 'Iguala mensual',
    'amount', case when b.vat_registration_no like 'B%' then k->'fee_company' else k->'fee_self' end, 'tax_code', 'IGIC7', 'withholding_code', v_wh, 'day', 1, 'start_date', '2026-01-01'))
  from erp.business_partners b where b.company_id = e and (b.name like 'Autónomo %' or b.vat_registration_no in (select erp.syn_cif('B', 3860000 + x) from generate_series(1, 60) x));

  -- 2025: el balance de partida y las dos cuotas sin cobrar del cliente que entrará en concurso
  select id into v_bad from erp.business_partners where company_id = e and vat_registration_no = erp.syn_cif('B', 3860060);
  select g.account_no into v_inc from erp.service_jobs s join erp.gl_accounts g on g.id = s.income_account_id where s.id = v_pyme;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and year = 2025), '2025-01-01', 'Asiento de apertura') returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
  select v_entry, e, x.n, (select g.id from erp.gl_accounts g where g.company_id = e and g.account_no = x.acc), x.d, x.c
  from (values (1, '21700001', 24000::numeric, 0::numeric), (2, '28170001', 0, 4800), (3, '57200001', 60000, 0), (4, '10000001', 0, 30000), (5, '11300001', 0, 49200)) x(n, acc, d, c);
  perform erp.set_entry_opening(v_entry);
  perform erp.post_entry(v_entry);
  for n in 11..12 loop
    perform erp.case_invoice(e, 'sale', v_bad, make_date(2025, n, 1), null, 'Iguala mensual · ' || n || '/2025', jsonb_build_array(jsonb_build_object('account_no', v_inc, 'amount', k->'fee_company', 'tax_code', 'IGIC7')), v_wh);
  end loop;
  perform erp.post_tax_settlement(e, 'IGIC', 2025, 4);
  perform erp.close_fiscal_year(e, 2025, true);   -- genera la apertura de 2026
  perform erp.retail_case_mark(e, 1, 0);
  perform erp.save_business_facts(jsonb_build_object('company_id', e, 'year', 2026, 'template', 'advisory'));

  -- v1.0.2: el año entero, enero incluido, por tandas (erp.case_continue); aquí, solo la preparación
  insert into erp.case_loads (company_id, case_key, mode, next_month) values (e, 'mareta_alta', p_mode, 1)
  on conflict (company_id) do update set case_key = excluded.case_key, next_month = 1, mode = excluded.mode, updated_at = now();
end $function$
;
