-- =====================================================================
-- erp.tg_export_company_gone · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_export_company_gone()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  insert into erp.export_tombstones (entity, company_id, record_id) values ('empresa', old.id, old.id);
  return null;
end $function$
;
