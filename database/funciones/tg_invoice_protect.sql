-- =====================================================================
-- erp.tg_invoice_protect · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0011_invoices 0130_foreign_currency   →   la vigente es la de 0130_foreign_currency
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_invoice_protect()
 RETURNS trigger
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
begin
  if coalesce(current_setting('erp.deleting_company', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_op = 'INSERT' and coalesce(current_setting('erp.invoice_engine', true), '') = 'on' then
    return new;
  end if;
  -- 0130 · v0.91.0
  if tg_op = 'UPDATE' and tg_table_name = 'invoices' then
    if new.currency_code is distinct from old.currency_code or new.fx_rate is distinct from old.fx_rate
       or new.total_amount_fc is distinct from old.total_amount_fc then
      raise exception 'The currency and the exchange rate of an invoice cannot be changed: issue a credit memo';
    end if;
    if coalesce(current_setting('erp.fx_engine', true), '') = 'on'
       and (to_jsonb(new) - 'book_fx_rate') = (to_jsonb(old) - 'book_fx_rate') then
      return new;
    end if;
  end if;
  raise exception 'Invoices are created only with post_invoice() and cannot be changed or deleted: issue a credit memo';
end $function$
;
