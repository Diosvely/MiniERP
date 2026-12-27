-- =====================================================================
-- erp.export_cursor · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_cursor(p_query text, p_keys jsonb)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select translate(encode(convert_to(jsonb_build_object('q', md5(p_query), 'k', p_keys)::text, 'UTF8'), 'base64'), E'+/=\n', '-_');
$function$
;
