-- =====================================================================
-- erp.save_service_job · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_service_job(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_code text := upper(btrim(p->>'code')); v_name text := nullif(btrim(p->>'name'), ''); v_kind text := p->>'kind';
  v_partner uuid := nullif(btrim(p->>'partner_id'), '')::uuid; v_tax text := nullif(btrim(p->>'tax_code'), ''); v uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Job code: up to 8 letters or digits'; end if;
  if v_name is null then raise exception 'Name the job'; end if;
  if v_kind is null or v_kind not in ('retainer', 'hourly', 'other') then raise exception 'Choose the kind of job: retainer, by hours or other'; end if;
  if exists (select 1 from erp.service_jobs where company_id = v_company and code = v_code) then raise exception 'Code % is already used by another job', v_code; end if;
  if v_partner is not null and not exists (select 1 from erp.business_partners where id = v_partner and company_id = v_company and partner_type in ('customer', 'debtor')) then
    raise exception 'Choose the customer of the job';
  end if;
  if v_kind = 'hourly' and v_partner is null then raise exception 'Choose the customer of the job'; end if;
  if v_tax is not null and not exists (select 1 from erp.tax_setup where company_id = v_company and tax_code = v_tax and not blocked) then
    raise exception 'Tax code % is not set up for this company (Taxes tab)', v_tax;
  end if;
  insert into erp.service_jobs (company_id, code, name, name_en, kind, partner_id, tax_code, sort, income_account_id, asset_account_id)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''), v_kind, v_partner, v_tax, coalesce(nullif(p->>'sort', '')::int, 0),
    erp.retail_account(v_company, null, '705', left('Servicios · ' || v_name, 80)),
    case when v_kind = 'hourly' then erp.retail_account(v_company, null, '4309', left('Trabajo hecho y sin facturar · ' || v_name, 80)) end)
  returning id into v;
  return jsonb_build_object('id', v, 'code', v_code, 'account_no', (select g.account_no from erp.service_jobs j join erp.gl_accounts g on g.id = j.income_account_id where j.id = v));
end $function$
;
