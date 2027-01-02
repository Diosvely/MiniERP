-- =====================================================================
-- erp.stock_purchase_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_purchase_account(p_account text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_account ~ '^60[12]' then left(p_account, 3) when p_account ~ '^60[689][12]' then '60' || substr(p_account, 4, 1) end;
$function$
;
