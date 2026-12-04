-- =====================================================================
-- erp.check_statement_period · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.check_statement_period(p_account uuid, p_from date, p_to date)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if exists (select 1 from erp.bank_statements s where s.gl_account_id = p_account
             and daterange(s.period_from, s.period_to, '[]') && daterange(p_from, p_to, '[]')) then
    raise exception 'There is already a bank statement for this account in that period';
  end if;
end $function$
;
