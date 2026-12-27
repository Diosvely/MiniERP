-- =====================================================================
-- erp.export_cursor_read · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_cursor_read(p_query text, p_cursor text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare j jsonb;
begin
  if length(p_cursor) > 2000 then return null; end if;
  j := convert_from(decode(rpad(translate(p_cursor, '-_', '+/'), (length(p_cursor) + 3) / 4 * 4, '='), 'base64'), 'UTF8')::jsonb;
  if j->>'q' is distinct from md5(p_query) or jsonb_typeof(j->'k') is distinct from 'object' then return null; end if;
  return j->'k';
exception when others then return null;
end $function$
;
