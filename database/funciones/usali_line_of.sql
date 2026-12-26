-- =====================================================================
-- erp.usali_line_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.usali_line_of(p_account text, p_kind text, p_line text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when p_account ~ '^(68|69[012]|79[012])' then 'depreciation'
              when p_account ~ '^(66|76|69[6789]|79[6789])' then 'interest'
              when p_account ~ '^63[038]' then 'income_tax'
              when p_line is not null then p_line
              when p_kind = 'operating' then 'other_operated'
              when p_kind = 'undistributed' then 'admin_general'
              when p_account ~ '^75' then 'misc_income'                          -- el no-show y las anulaciones retenidas
              when p_kind = 'below_gop' or p_account ~ '^(621|625|631|634|639|67|77)' then 'non_operating'
              else 'unassigned' end;
$function$
;
