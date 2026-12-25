-- =====================================================================
-- erp.recurring_issue · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recurring_issue(p_company uuid, p_recurring uuid, p_date date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r erp.recurring_invoices; v_inv uuid;
begin
  select * into r from erp.recurring_invoices x where x.id = p_recurring and x.company_id = p_company;
  select q.invoice_id into v_inv from erp.post_invoice(jsonb_build_object('company_id', p_company, 'invoice_type', 'sale', 'document_kind', 'invoice', 'partner_id', r.partner_id,
    'invoice_date', p_date, 'description', r.description || ' · ' || to_char(p_date, 'MM/YYYY'), 'withholding_code', r.withholding_code,
    'lines', jsonb_build_array(jsonb_build_object('account_no', (select g.account_no from erp.gl_accounts g where g.id = r.gl_account_id), 'amount', r.amount, 'tax_code', r.tax_code)))) q;
  insert into erp.recurring_runs (company_id, recurring_id, year, month, invoice_id) values (p_company, r.id, extract(year from p_date)::int, extract(month from p_date)::int, v_inv);
  return v_inv;
end $function$
;
