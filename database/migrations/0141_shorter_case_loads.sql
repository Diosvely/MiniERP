-- =====================================================================
-- 0141 · v1.0.2 · CARGAR LOS CASOS EN TANDAS MÁS CORTAS: «La consulta ha tardado demasiado»
-- ---------------------------------------------------------------------
-- Cada llamada de la web a la base de datos tiene un tope de unos segundos, y Asesores Mareta Alta lo pasaba.
--   · erp.post_payment: para escribir el concepto de un cobro leía TODAS las facturas de todas las empresas. Ahora va por el
--     índice: no se hace más lento al crecer la base. Vale para cualquier cobro o pago, no solo para los casos;
--   · erp.advisory_case_mareta: crear la asesoría ya no carga enero en la misma llamada (faltan 12 meses, no 11);
--   · erp.case_continue: con p_months = 0 hace la tanda más corta: un mes y, en la asesoría, medio.
-- No cambia ninguna cifra, ningún asiento ni ningún permiso. Una carga a medias sigue por donde iba.
-- Pruebas: fase 125. Se puede ejecutar dos veces.
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_payment(p jsonb)
 RETURNS TABLE(payment_id uuid, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_type    text := p->>'payment_type';
  v_date    date := (p->>'payment_date')::date;
  v_partner erp.business_partners;
  v_cash    erp.gl_accounts;
  v_fy      uuid;
  v_sum     numeric;
  v_entry   uuid;
  v_no      int;
  v_pay     uuid;
  v_docs    text;
  v_desc    text;
begin
  -- 0130 · v0.91.0: en divisa, con su diferencia de cambio (erp.post_payment_fx). En euros, como siempre (tipo 1).
  if upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR')) <> 'EUR' then
    return query select f.payment_id, f.entry_no from erp.post_payment_fx(p) f;
    return;
  end if;
  if coalesce(nullif(btrim(p->>'fx_rate'), '')::numeric, 1) <> 1 then
    raise exception 'A payment in euros has exchange rate 1';
  end if;
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_type is null or v_type not in ('payment', 'collection') then raise exception 'Invalid payment type: %', v_type; end if;
  if v_date is null then raise exception 'The payment date is required'; end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found then raise exception 'Choose the partner of the payment'; end if;
  if v_partner.gl_account_id is null then raise exception 'Partner % has no posting account', v_partner.name; end if;
  if v_partner.partner_type <> all ((case v_type when 'payment' then array['vendor', 'creditor'] else array['customer', 'debtor'] end)) then
    raise exception 'A % needs a %', case v_type when 'payment' then 'payment' else 'collection' end,
      case v_type when 'payment' then 'vendor or creditor' else 'customer or debtor' end;
  end if;

  select * into v_cash from erp.gl_accounts
  where company_id = v_company and account_no = p->>'cash_account_no' and account_type = 'posting';
  if not found or left(v_cash.account_no, 2) <> '57' then
    raise exception 'Choose a cash or bank account (57)';
  end if;
  if v_cash.blocked then raise exception 'Account % is blocked', v_cash.account_no; end if;
  -- 0103 · Tesorería I: una cuenta de tesorería dada de baja no admite movimientos. (La caja en negativo ya la impide,
  -- en los dos modos, el bloqueo de saldos al revés de la 570 desde la v0.13.0: erp.tg_entry_check_inverse.)
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v_cash.id and not ca.active) then
    raise exception 'Cash account % is closed', v_cash.account_no;
  end if;

  v_sum := erp.check_payment_applications(v_company, v_partner.id, v_type, p->'applications');

  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;

  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id = any (array(select (x->>'invoice_id')::uuid from jsonb_array_elements(p->'applications') x));   -- v1.0.2: por su índice, sin leer todas las facturas
  v_desc := coalesce(nullif(btrim(p->>'description'), ''),
                     case v_type when 'payment' then 'Pago ' else 'Cobro ' end || 'factura ' || v_docs || ' · ' || v_partner.name);

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy, v_date, left(v_desc, 250), left(v_docs, 60))
  returning id into v_entry;
  -- Pago: el acreedor al Debe (se le debe menos) y el banco al Haber · Cobro: al revés
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  values
    (v_entry, v_company, 1, case v_type when 'payment' then v_partner.gl_account_id else v_cash.id end, v_sum, 0,
     case v_type when 'payment' then v_partner.id end),
    (v_entry, v_company, 2, case v_type when 'payment' then v_cash.id else v_partner.gl_account_id end, 0, v_sum,
     case v_type when 'collection' then v_partner.id end);
  v_no := erp.post_entry(v_entry);

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
  values (v_company, v_type, v_partner.id, v_date, v_cash.id, v_sum, v_desc, v_entry)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount)
  select v_pay, (x->>'invoice_id')::uuid, v_company, round((x->>'amount')::numeric, 2)
  from jsonb_array_elements(p->'applications') x;

  payment_id := v_pay; entry_no := v_no;
  return next;
end $function$
;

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

CREATE OR REPLACE FUNCTION erp.case_continue(p_company uuid, p_months integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare l erp.case_loads; i int := 0; v_mk int; v_fy uuid;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  select * into l from erp.case_loads where company_id = p_company;
  if not found then raise exception 'This company has no case being loaded'; end if;
  -- v1.0.2 · con p_months = 0, la tanda más corta: un mes; en la asesoría, medio (primero las 80 igualas y, en otra llamada, el resto)
  if p_months = 0 and l.case_key = 'mareta_alta' and l.next_month <= l.last_month
     and not exists (select 1 from erp.recurring_runs x where x.company_id = p_company and x.year = 2026 and x.month = l.next_month) then
    select id into v_fy from erp.fiscal_years where company_id = p_company and year = 2026;
    select coalesce(max(entry_no), 0) into v_mk from erp.journal_entries where fiscal_year_id = v_fy;
    perform erp.run_recurring(p_company, 2026, l.next_month);
    perform erp.retail_case_mark(p_company, 2, v_mk);
    return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
      'left', l.last_month - l.next_month + 1, 'done', false,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
  end if;
  while l.next_month <= l.last_month and i < greatest(coalesce(p_months, 1), 1) loop
    if l.case_key = 'tajinaste_rojo' then perform erp.retail_case_month(p_company, l.next_month, l.mode);
    elsif l.case_key = 'cardon_azul' then perform erp.hotel_case_month(p_company, l.next_month, l.mode);   -- v0.93.0
    elsif l.case_key = 'malpais_cosmetica' then perform erp.online_case_month(p_company, l.next_month, l.mode);   -- v0.94.0
    elsif l.case_key = 'jable_oscuro' then perform erp.construction_case_month(p_company, l.next_month, l.mode);   -- v0.95.0
    elsif l.case_key = 'mareta_alta' then perform erp.advisory_case_month(p_company, l.next_month, l.mode);   -- v0.96.0
    elsif l.case_key = 'salsas_laurisilva' then perform erp.fin4_case_stage(p_company, l.next_month, l.mode);   -- v0.98.0: por tandas
    else raise exception 'Case % does not load by months', l.case_key; end if;
    l.next_month := l.next_month + 1; i := i + 1;
  end loop;
  if l.next_month > l.last_month and i > 0 then perform erp.budget_case_model(p_company); end if;   -- v0.97.0 · con el año entero, su presupuesto del siguiente
  update erp.case_loads set next_month = l.next_month, updated_at = now() where company_id = p_company;
  return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
    'left', greatest(l.last_month - l.next_month + 1, 0), 'done', l.next_month > l.last_month,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
end $function$
;
