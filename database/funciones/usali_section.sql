-- =====================================================================
-- erp.usali_section · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.usali_section(p_account text, p_line text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_account like '7%' then 'revenue' when p_account like '64%' then 'labor'
              when p_account ~ '^6[01]' and p_line in ('food_beverage', 'other_operated') then 'cogs' else 'other' end;
$function$
;
