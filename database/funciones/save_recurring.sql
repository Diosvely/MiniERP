-- =====================================================================
-- erp.save_recurring · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_recurring(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_id uuid := nullif(btrim(p->>'id'), '')::uuid; v_desc text := nullif(btrim(p->>'description'), '');
  v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2); v_day int := coalesce(nullif(btrim(p->>'day'), '')::int, 1);
  v_from date := nullif(btrim(p->>'start_date'), '')::date; v_to date := nullif(btrim(p->>'end_date'), '')::date;
  v_tax text := nullif(btrim(p->>'tax_code'), ''); v_wh text := nullif(btrim(p->>'withholding_code'), ''); j erp.service_jobs; g erp.gl_accounts; v erp.recurring_invoices;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_desc is null then raise exception 'Write what is invoiced every month'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The monthly amount must be greater than zero'; end if;
  if v_day not between 1 and 31 then raise exception 'The day goes from 1 to 31 (31 is the last day of the month)'; end if;
  if v_from is null or v_to < v_from then raise exception 'Write the first day of the recurring invoice (the last one cannot be earlier)'; end if;
  if v_tax is null or not exists (select 1 from erp.tax_setup where company_id = v_company and tax_code = v_tax and not blocked) then
    raise exception 'Tax code % is not set up for this company (Taxes tab)', coalesce(v_tax, '');
  end if;
  if v_wh is not null and not exists (select 1 from erp.withholding_setup where company_id = v_company and withholding_code = v_wh and not blocked) then
    raise exception 'Withholding % is not set up for this company (Taxes tab)', v_wh;
  end if;
  if v_id is not null then
    update erp.recurring_invoices set description = v_desc, amount = v_amount, tax_code = v_tax, withholding_code = v_wh, day = v_day, end_date = v_to
    where id = v_id and company_id = v_company and coalesce(v_to, start_date) >= start_date returning * into v;
    if v.id is null then raise exception 'Recurring invoice not found (or no permission)'; end if;
    return jsonb_build_object('id', v.id, 'amount', v.amount);
  end if;
  if not exists (select 1 from erp.business_partners where id = nullif(btrim(p->>'partner_id'), '')::uuid and company_id = v_company and partner_type in ('customer', 'debtor')) then
    raise exception 'Choose the customer of the recurring invoice';
  end if;
  if nullif(btrim(p->>'job_id'), '') is not null then
    select * into j from erp.service_jobs where id = (p->>'job_id')::uuid and company_id = v_company;
    if j.id is null then raise exception 'Job not found (or no permission)'; end if;
    if j.kind in ('hourly', 'contract') then raise exception 'Job % is invoiced from its own screen', j.code; end if;
    if j.partner_id <> (p->>'partner_id')::uuid then raise exception 'Job % belongs to another customer', j.code; end if;
    select * into g from erp.gl_accounts where id = j.income_account_id;
  else
    select * into g from erp.gl_accounts where company_id = v_company and account_no = btrim(p->>'account_no') and account_type = 'posting';
  end if;
  if g.id is null or g.account_no not like '7%' then raise exception 'Choose the income account of the recurring invoice (group 7)'; end if;
  insert into erp.recurring_invoices (company_id, partner_id, job_id, description, gl_account_id, amount, tax_code, withholding_code, day, start_date, end_date)
  values (v_company, (p->>'partner_id')::uuid, j.id, v_desc, g.id, v_amount, v_tax, v_wh, v_day, v_from, v_to) returning * into v;
  return jsonb_build_object('id', v.id, 'amount', v.amount);
end $function$
;
