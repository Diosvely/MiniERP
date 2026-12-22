-- =====================================================================
-- erp.budget_part · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_part(p_total numeric, p_k integer, p_n integer)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_n < 1 or p_k < 1 or p_k > p_n then 0 else round(p_total * p_k / p_n, 2) - round(p_total * (p_k - 1) / p_n, 2) end;
$function$
;
