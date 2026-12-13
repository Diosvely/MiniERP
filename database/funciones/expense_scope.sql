-- =====================================================================
-- erp.expense_scope · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0114_contribution_margin   →   la vigente es la de 0114_contribution_margin
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.expense_scope(p_kind text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when p_kind = 'outside' then 'admin' else 'factory' end;
$function$
;
