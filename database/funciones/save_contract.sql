-- =====================================================================
-- erp.save_contract · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_contract(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_id uuid := nullif(btrim(p->>'id'), '')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_name text := btrim(p->>'name');
  v_price numeric := nullif(btrim(p->>'price'), '')::numeric;
  v_cost numeric := nullif(btrim(p->>'estimated_cost'), '')::numeric;
  v_start date := nullif(btrim(p->>'start_date'), '')::date;
  v_end date := nullif(btrim(p->>'end_date'), '')::date;
  v_ret numeric := coalesce(nullif(btrim(p->>'retention_pct'), '')::numeric, 0);
  v_war int := coalesce(nullif(btrim(p->>'warranty_months'), '')::int, 12);
  v_cert numeric := nullif(btrim(p->>'certification_amount'), '')::numeric;
  v_partner erp.business_partners; tc erp.tax_codes; v erp.contracts; v_dept uuid; c text; v_acc uuid; v_label text; v_n int := 0;
  v_measure text := coalesce(nullif(btrim(p->>'measure'), ''), 'cost'); v_tax text := nullif(btrim(p->>'tax_code'), '');   -- 0135
  v_promoter boolean := coalesce((p->>'customer_promoter')::boolean, false); v_building boolean := coalesce((p->>'building_work')::boolean, false);
  a_income uuid; a_asset uuid; a_liab uuid; a_prov uuid; a_exp uuid; a_rev uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the contract'; end if;
  if v_ret < 0 or v_ret >= 100 then raise exception 'The guarantee retention is a percentage from 0 to 99.99'; end if;
  if v_war not between 0 and 240 then raise exception 'The warranty lasts from 0 to 240 months'; end if;
  if v_cert is not null and v_cert <= 0 then raise exception 'The certification amount must be greater than zero'; end if;
  if v_start is null or v_end is null or v_end < v_start then raise exception 'Write the start and the end of the contract (the end cannot be earlier)'; end if;
  if v_id is not null then
    select * into v from erp.contracts where id = v_id and company_id = v_company for update;
    if not found then raise exception 'Contract not found (or no permission)'; end if;
    if v.status = 'closed' then raise exception 'Contract % is closed', v.code; end if;
    update erp.contracts set name = v_name, name_en = coalesce(nullif(btrim(p->>'name_en'), ''), name_en), end_date = greatest(v_end, v.start_date),
      retention_pct = v_ret, warranty_months = v_war, certification_amount = v_cert where id = v_id;
    return jsonb_build_object('id', v_id, 'code', v.code);
  end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Contract code: up to 8 letters or digits'; end if;
  if exists (select 1 from erp.contracts where company_id = v_company and code = v_code)
     or exists (select 1 from erp.departments where company_id = v_company and code = v_code) then
    raise exception 'Code % is already used by a contract or a department', v_code;
  end if;
  if v_price is null or v_price <= 0 then raise exception 'The price of the contract must be greater than zero'; end if;
  if v_measure not in ('cost', 'hours') then raise exception 'Progress is measured in cost or in hours'; end if;   -- 0135
  if v_measure = 'hours' then v_cost := coalesce(nullif(btrim(p->>'estimated_hours'), '')::numeric, v_cost); end if;
  if v_measure = 'hours' and (v_cost is null or v_cost <= 0) then raise exception 'The estimated hours must be greater than zero'; end if;
  if v_measure = 'hours' and exists (select 1 from erp.service_jobs where company_id = v_company and code = v_code) then raise exception 'Code % is already used by another job', v_code; end if;
  if v_cost is null or v_cost <= 0 then raise exception 'The estimated cost must be greater than zero'; end if;
  select * into v_partner from erp.business_partners where id = nullif(btrim(p->>'partner_id'), '')::uuid and company_id = v_company;
  if v_partner.id is null or v_partner.partner_type not in ('customer', 'debtor') then raise exception 'Choose the customer of the contract'; end if;
  -- 0135 · AF-142: la inversión del sujeto pasivo pide las dos cosas: cliente promotor o contratista y obra de edificación
  --   (Ley 20/1991, art. 19.1.2.º h). Con dos síes es obligatoria; si falta una, el IGIC normal.
  if v_promoter and v_building and (select tax_territory from erp.companies where id = v_company) = 'canary_islands' then
    v_tax := 'IGIC_ISP_V';
  elsif v_tax = 'IGIC_ISP_V' then
    raise exception 'The reverse charge needs a customer who is the developer or main contractor and building work: use the normal IGIC';
  end if;
  select * into tc from erp.tax_codes where code = v_tax;
  if tc.code is null then raise exception 'Choose the tax code of the contract'; end if;
  if tc.rate_category = 'reverse_charge_sale' then perform erp.enable_reverse_charge_sale(v_company); end if;
  if not exists (select 1 from erp.tax_setup where company_id = v_company and tax_code = tc.code and not blocked) then
    raise exception 'Tax code % is not set up for this company (Taxes tab)', tc.code;
  end if;

  v_dept := (erp.save_department(jsonb_build_object('company_id', v_company, 'code', v_code, 'name', left(v_name, 60), 'name_en', p->>'name_en',
    'kind', 'operating', 'sort', (select coalesce(max(sort), 0) + 10 from erp.departments where company_id = v_company and kind = 'operating')))->>'id')::uuid;
  a_income := erp.retail_account(v_company, null, '705', left(case v_measure when 'hours' then 'Servicios · ' else 'Obra ejecutada · ' end || v_name, 80));
  a_asset  := erp.retail_account(v_company, null, '4309', left(case v_measure when 'hours' then 'Trabajo hecho y sin facturar · ' else 'Pendiente de certificar · ' end || v_name, 80));
  a_liab   := erp.retail_account(v_company, null, '4999', left('Facturado de más · ' || v_name, 80));
  a_prov   := erp.retail_account(v_company, null, erp.onerous_prefix('provision'), left('Provisión por contrato con pérdidas · ' || v_name, 80));
  a_exp    := erp.retail_account(v_company, null, erp.onerous_prefix('expense'), left('Dotación por contrato con pérdidas · ' || v_name, 80));
  a_rev    := erp.retail_account(v_company, null, erp.onerous_prefix('reversal'), left('Exceso de provisión por contrato con pérdidas · ' || v_name, 80));
  insert into erp.account_departments (company_id, gl_account_id, department_id)
  select v_company, x, v_dept from unnest(array[a_income, a_exp, a_rev]) x
  on conflict (company_id, gl_account_id) do update set department_id = excluded.department_id;

  insert into erp.contracts (company_id, code, name, name_en, partner_id, department_id, price, start_date, end_date, tax_code, retention_pct,
    measure, customer_promoter, building_work,   -- 0135
    warranty_months, certification_amount, income_account_id, asset_account_id, liability_account_id, provision_account_id, expense_account_id, reversal_account_id)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''), v_partner.id, v_dept, v_price, v_start, v_end, tc.code, v_ret,
    v_measure, v_promoter, v_building,
    v_war, v_cert, a_income, a_asset, a_liab, a_prov, a_exp, a_rev) returning * into v;
  insert into erp.contract_revisions (company_id, contract_id, revision_date, estimated_cost) values (v_company, v.id, v_start, v_cost);

  -- 0135 · medido en horas: su trabajo, para apuntar los partes
  if v_measure = 'hours' then
    insert into erp.service_jobs (company_id, code, name, name_en, kind, partner_id, contract_id, tax_code, sort, income_account_id, asset_account_id)
    values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''), 'contract', v_partner.id, v.id, tc.code, coalesce(nullif(p->>'sort', '')::int, 0), a_income, a_asset);
  end if;

  -- una subcuenta de gasto por obra y por clase de coste, ya asignada a su departamento
  for c in select distinct btrim(x) from jsonb_array_elements_text(coalesce(p->'cost_accounts', '[]'::jsonb)) x order by 1 loop
    if c !~ '^6[0-9]{2}$' or c like '69%' then raise exception 'Cost accounts are 3-digit groups of expenses (601, 607, 640…): %', c; end if;
    v_label := coalesce((select g.name from erp.gl_accounts g where g.company_id = v_company and g.account_no = c), 'Gasto ' || c);
    v_acc := erp.retail_account(v_company, null, c, left(v_label || ' · ' || v_name, 80));
    insert into erp.account_departments (company_id, gl_account_id, department_id) values (v_company, v_acc, v_dept)
    on conflict (company_id, gl_account_id) do update set department_id = excluded.department_id;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('id', v.id, 'code', v.code, 'cost_accounts', v_n);
end $function$
;
