-- =====================================================================
-- erp.run_recurring · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.run_recurring(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare x record; r erp.recurring_invoices; v_inv uuid; i erp.invoices; v_n int := 0; v_done int := 0; v_base numeric := 0; v_tax numeric := 0; v_wh numeric := 0; v_total numeric := 0; v_first text; v_last text;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  perform erp.open_month_of(p_company, make_date(p_year, p_month, 1));
  perform pg_advisory_xact_lock(hashtext('recurring/' || p_company));
  for x in select d.*, b.name from erp.recurring_due(p_company, p_year, p_month) d join erp.recurring_invoices q on q.id = d.recurring_id
             join erp.business_partners b on b.id = q.partner_id order by d.invoice_date, b.name, d.recurring_id loop
    if x.invoice_id is not null then v_done := v_done + 1; continue; end if;
    select * into r from erp.recurring_invoices where id = x.recurring_id;
    select q.invoice_id into v_inv from erp.post_invoice(jsonb_build_object('company_id', p_company, 'invoice_type', 'sale', 'document_kind', 'invoice', 'partner_id', r.partner_id,
      'invoice_date', x.invoice_date, 'description', r.description || ' · ' || to_char(x.invoice_date, 'MM/YYYY'), 'withholding_code', r.withholding_code,
      'lines', jsonb_build_array(jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = r.gl_account_id), 'amount', r.amount, 'tax_code', r.tax_code)))) q;
    insert into erp.recurring_runs (company_id, recurring_id, year, month, invoice_id) values (p_company, r.id, p_year, p_month, v_inv);
    select * into i from erp.invoices where id = v_inv;
    v_n := v_n + 1; v_base := v_base + i.total_base; v_tax := v_tax + i.total_tax; v_wh := v_wh + i.withholding_amount; v_total := v_total + i.total_amount - i.withholding_amount;
    v_first := coalesce(v_first, i.invoice_no); v_last := i.invoice_no;
  end loop;
  return jsonb_build_object('invoices', v_n, 'already', v_done, 'base', v_base, 'tax', v_tax, 'withholding', v_wh, 'to_collect', v_total, 'first', v_first, 'last', v_last);
end $function$
;
