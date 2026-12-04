-- =====================================================================
-- erp.check_advance_line · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.check_advance_line(p_company uuid, p_type text, p_partner uuid, p_invoice uuid, p_account text, p_tax text, p_amount numeric, p_line integer)
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.invoices; v_tax text; v_acc text; v_pending numeric;
begin
  select * into v from erp.invoices where id = p_invoice and company_id = p_company;
  if not found or not v.is_advance or v.document_kind <> 'invoice' then
    raise exception 'Line %: the invoice to deduct is not an advance invoice', p_line;
  end if;
  if v.partner_id <> p_partner or v.invoice_type <> p_type then
    raise exception 'Line %: the advance belongs to another partner', p_line;
  end if;
  select il.tax_code, g.account_no into v_tax, v_acc
  from erp.invoice_lines il join erp.gl_accounts g on g.id = il.gl_account_id
  where il.invoice_id = v.id order by il.line_no limit 1;
  if p_account is distinct from v_acc then
    raise exception 'Line %: an advance is deducted on account % (advances)', p_line, v_acc;
  end if;
  if v_tax is distinct from p_tax then
    raise exception 'Line %: the advance was invoiced with %, deduct it with the same tax code', p_line, v_tax;
  end if;
  v_pending := erp.advance_pending(v.id);
  if round(p_amount, 2) > v_pending + 0.005 then
    raise exception 'Line %: only % of that advance is left to deduct', p_line, v_pending;
  end if;
end $function$
;
