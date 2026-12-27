-- =====================================================================
-- erp.tg_export_entries_deleted · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_export_entries_deleted()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  insert into erp.export_tombstones (entity, company_id, record_id)
  select 'fact_apuntes', o.company_id, o.id from borrados o
  where o.status = 'posted' and o.company_id in (select bi.demo_companies());
  return null;
end $function$
;
