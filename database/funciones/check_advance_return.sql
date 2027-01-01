-- =====================================================================
-- erp.check_advance_return · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0160_refunds_and_locks   →   la vigente es la de 0160_refunds_and_locks
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.check_advance_return(p_corrected uuid, p_advance uuid, p_account text, p_tax text, p_amount numeric, p_line integer)
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v_used numeric; v_acc text; v_tax text;
begin
  if p_corrected is null then raise exception 'Line %: to give back an advance, choose the invoice that deducted it', p_line; end if;
  select -sum(il.sign * il.amount), min(g.account_no), min(il.tax_code) into v_used, v_acc, v_tax
  from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id join erp.gl_accounts g on g.id = il.gl_account_id
  where il.advance_invoice_id = p_advance and (i.id = p_corrected or i.corrected_invoice_id = p_corrected);
  if v_used is null then raise exception 'Line %: to give back an advance, choose the invoice that deducted it', p_line; end if;
  if p_account is distinct from v_acc or p_tax is distinct from v_tax then
    raise exception 'Line %: the advance is given back on account % and with %', p_line, v_acc, v_tax;
  end if;
  if round(p_amount, 2) > v_used + 0.005 then
    raise exception 'Line %: that invoice only deducted % of the advance (you wrote %)', p_line, v_used, round(p_amount, 2);
  end if;
end $function$
;
