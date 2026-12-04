-- =====================================================================
-- erp.statement_opening · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.statement_opening(p_account uuid, p_from date)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((select s.closing_balance from erp.bank_statements s where s.gl_account_id = p_account and s.period_to < p_from
                   order by s.period_to desc limit 1),
                  erp.cash_balance(p_account, p_from - 1));
$function$
;
