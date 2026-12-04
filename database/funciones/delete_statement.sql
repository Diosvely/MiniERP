-- =====================================================================
-- erp.delete_statement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_statement(p_statement uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare s erp.bank_statements;
begin
  s := erp.open_statement(p_statement);
  if exists (select 1 from erp.bank_statements x where x.gl_account_id = s.gl_account_id and x.period_from > s.period_to) then
    raise exception 'Delete the later bank statements of this account first';
  end if;
  delete from erp.bank_statements where id = s.id;   -- sus líneas y parejas, en cascada (los asientos se quedan)
end $function$
;
