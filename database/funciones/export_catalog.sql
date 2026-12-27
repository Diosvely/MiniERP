-- =====================================================================
-- erp.export_catalog · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_catalog(p_key text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a record; v json; n int;
begin
  select * into a from erp.export_authorize(p_key, 'catalog');
  if a.error is not null then return json_build_object('error', a.error); end if;
  select json_agg(json_build_object('entity', c.entity, 'version', c.version, 'scope', c.scope, 'mode', c.mode, 'columns', c.columns, 'key_columns', c.key_columns,
           'description', c.description, 'description_en', c.description_en) order by c.sort), count(*) into v, n
  from erp.export_contract c where c.entity = any (a.entities);
  perform erp.export_log_add(a.key_id, 'catalog', null, null, 'ok', n);
  return json_build_object('generated_at', erp.export_now(), 'count', n, 'rows', coalesce(v, '[]'::json));
end $function$
;
