-- =====================================================================
-- erp.tg_entry_fx_reverse · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency   →   la vigente es la de 0130_foreign_currency
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_entry_fx_reverse()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.reversal_of is not null and coalesce(current_setting('erp.fx_engine', true), '') <> 'on'
     and exists (select 1 from erp.invoice_fx_revaluations where entry_id = new.reversal_of) then
    raise exception 'This entry is a year-end exchange difference: undo it from the year closing';
  end if;
  return new;
end $function$
;
