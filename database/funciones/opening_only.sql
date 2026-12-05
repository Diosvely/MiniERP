-- =====================================================================
-- erp.opening_only · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0108_opening_balance   →   la vigente es la de 0108_opening_balance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.opening_only()
 RETURNS boolean
 LANGUAGE sql
 STABLE
AS $function$
  select coalesce(nullif(current_setting('erp.fs_opening', true), ''), 'off') = 'on';
$function$
;
