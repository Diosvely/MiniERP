-- =====================================================================
-- erp.reopen_reconciliation · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.reopen_reconciliation(p_statement uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare s erp.bank_statements;
begin
  select * into s from erp.bank_statements where id = p_statement;
  if not found or not erp.can_write(s.company_id) then raise exception 'Bank statement not found (or no permission)'; end if;
  if s.status <> 'closed' then raise exception 'This reconciliation is not closed'; end if;
  if btrim(coalesce(p_reason, '')) = '' then raise exception 'Write why you reopen it'; end if;
  update erp.bank_statements set status = 'open', reopened_at = now(), reopened_by = auth.uid(), reopen_reason = btrim(p_reason)
  where id = s.id;
end $function$
;
