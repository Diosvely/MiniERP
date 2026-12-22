-- =====================================================================
-- erp.retention_register · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.retention_register(p_invoice uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare i erp.invoices;
begin
  select * into i from erp.invoices where id = p_invoice;
  if i.id is null or not erp.can_write(i.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  insert into erp.retentions (company_id, side, partner_id, contract_id, invoice_id, posting_date, due_date, amount, is_long)
  values (i.company_id, i.invoice_type, i.partner_id, i.contract_id, i.id, i.posting_date, i.retention_due_date, i.retention_amount,
          i.retention_due_date > (i.posting_date + interval '1 year')::date);
end $function$
;
