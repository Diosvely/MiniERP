-- =====================================================================
-- erp.eu_nature · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.eu_nature(p_type text, p_account text, p_for text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_account ~ '^(438|407|239|209)' then coalesce(p_for, case when p_account like '209%' then 'services' else 'goods' end)
              when p_account ~ '^(606|608|609|706|708|709)' then null
              when p_type = 'sale' and p_account ~ '^(705|75|20)' then 'services'
              when p_type = 'purchase' and p_account ~ '^(607|62|20)' then 'services'
              else 'goods' end;
$function$
;
