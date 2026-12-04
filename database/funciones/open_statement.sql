-- =====================================================================
-- erp.open_statement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.open_statement(p_statement uuid)
 RETURNS erp.bank_statements
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare s erp.bank_statements;
begin
  select * into s from erp.bank_statements where id = p_statement;
  if not found or not erp.can_write(s.company_id) then raise exception 'Bank statement not found (or no permission)'; end if;
  if s.status = 'closed' then raise exception 'This reconciliation is closed: reopen it to change it'; end if;
  return s;
end $function$
;
