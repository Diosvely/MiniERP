-- =====================================================================
-- erp.tg_entry_bill_reverse · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_entry_bill_reverse()
 RETURNS trigger
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
begin
  if new.reversal_of is not null and coalesce(current_setting('erp.bill_engine', true), '') <> 'on'
     and (exists (select 1 from erp.bill_events where entry_id = new.reversal_of and undone_on is null)
          or exists (select 1 from erp.bill_remittances where entry_id = new.reversal_of and cancelled_on is null)) then
    raise exception 'This entry belongs to a bill: undo it from the bill portfolio';
  end if;
  return new;
end $function$
;
