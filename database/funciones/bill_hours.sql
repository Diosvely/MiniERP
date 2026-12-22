-- =====================================================================
-- erp.bill_hours · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_hours(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  j erp.service_jobs; v_date date := nullif(btrim(p->>'date'), '')::date; v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_tax text; f record; v_diff numeric; v_lines jsonb := '[]'::jsonb; v_inc text; v_asset text; r record; i erp.invoices; v_bill uuid; v_out numeric := nullif(btrim(p->>'outlay'), '')::numeric;
begin
  select * into j from erp.service_jobs where id = nullif(btrim(p->>'job_id'), '')::uuid for update;
  if j.id is null or not erp.can_write(j.company_id) then raise exception 'Job not found (or no permission)'; end if;
  if j.kind <> 'hourly' then raise exception 'Job % is not invoiced by hours', j.code; end if;
  if v_date is null then raise exception 'Write the date of the invoice'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The invoice amount must be greater than zero'; end if;
  v_tax := coalesce(nullif(btrim(p->>'tax_code'), ''), j.tax_code);
  perform pg_advisory_xact_lock(hashtext('jobs/' || j.company_id));
  if exists (select 1 from erp.job_months m where m.job_id = j.id and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 > v_date) then
    raise exception 'That month already has its work in progress calculated: date the invoice later';
  end if;
  if exists (select 1 from erp.job_bills b where b.job_id = j.id and b.bill_date > v_date) then raise exception 'Job % already has a later invoice', j.code; end if;
  select * into f from erp.wip_figures(j.company_id, v_date) w where w.job_id = j.id;
  if f.hours <= 0 then raise exception 'Job % has no hours to invoice on that date', j.code; end if;
  select account_no into v_inc from erp.gl_accounts where id = j.income_account_id;
  select account_no into v_asset from erp.gl_accounts where id = j.asset_account_id;
  v_diff := (erp.hours_bill_split(v_amount, f.posted)->>'income')::numeric;
  if f.posted > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', v_asset, 'amount', f.posted, 'tax_code', v_tax, 'description', 'Trabajo ya hecho, a tarifa estándar');
  end if;
  if v_diff <> 0 then
    v_lines := v_lines || jsonb_build_object('account_no', v_inc, 'amount', abs(v_diff), 'tax_code', v_tax, 'discount', v_diff < 0,
      'description', case when v_diff < 0 then 'Descuento sobre la tarifa' when f.posted > 0 then 'Resto de las horas' else trim_scale(f.hours) || ' horas' end);
  end if;
  if v_out > 0 then v_lines := v_lines || jsonb_build_object('outlay', true, 'amount', v_out, 'description', 'Suplidos'); end if;
  perform set_config('erp.job_engine', j.asset_account_id::text, true);
  select * into r from erp.post_invoice(jsonb_build_object('company_id', j.company_id, 'invoice_type', 'sale', 'document_kind', 'invoice', 'partner_id', j.partner_id,
    'invoice_date', v_date, 'withholding_code', p->>'withholding_code', 'description', coalesce(nullif(btrim(p->>'description'), ''), j.name || ' · ' || trim_scale(f.hours) || ' horas'),
    'lines', v_lines));
  perform set_config('erp.job_engine', '', true);
  insert into erp.job_bills (company_id, job_id, invoice_id, bill_date, hours, standard_amount, wip_amount, amount)
  values (j.company_id, j.id, r.invoice_id, v_date, f.hours, f.standard, f.posted, v_amount) returning id into v_bill;
  update erp.timesheets set bill_id = v_bill where job_id = j.id and billable and bill_id is null and work_date <= v_date;
  select * into i from erp.invoices where id = r.invoice_id;
  return jsonb_build_object('invoice_id', i.id, 'invoice_no', i.invoice_no, 'entry_no', r.entry_no, 'hours', f.hours, 'standard', f.standard, 'wip', f.posted, 'amount', v_amount,
    'income', v_diff, 'realization', erp.realization(v_amount, f.standard), 'tax', i.total_tax, 'to_collect', i.total_amount - i.withholding_amount - i.retention_amount + i.outlay_amount);
end $function$
;
