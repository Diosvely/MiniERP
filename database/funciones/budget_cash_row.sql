-- =====================================================================
-- erp.budget_cash_row · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash_row(p_concept text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case
    when p_concept = 'sales' then 'customers'
    when p_concept like 'purchases%' then 'suppliers'
    when p_concept in ('services', 'insurance') then 'services'
    when p_concept like 'ss_%' then 'social_security'
    else p_concept end;
$function$
;
