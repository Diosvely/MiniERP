-- =====================================================================
-- erp.export_cleanup · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_cleanup()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare a int; b int;
begin
  delete from erp.export_tombstones where deleted_at < now() - interval '400 days';
  get diagnostics a = row_count;
  delete from erp.export_log where called_at < now() - interval '400 days';
  get diagnostics b = row_count;
  return a + b;
end $function$
;
