-- =====================================================================
-- erp.advance_account_ok · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.advance_account_ok(p_type text, p_account text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case p_type when 'sale' then p_account ~ '^438' else p_account ~ '^(407|239|209)' end;
$function$
;
