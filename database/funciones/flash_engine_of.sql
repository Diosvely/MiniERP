-- =====================================================================
-- erp.flash_engine_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_engine_of(p_company uuid, p_year integer)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((select b.engine from erp.budget_models b where b.company_id = p_company and b.year = p_year),
                  (select case f.template when 'advisory' then 'services' else f.template end from erp.business_facts f where f.company_id = p_company order by f.year desc, f.month desc limit 1), 'factory');
$function$
;
