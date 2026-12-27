-- =====================================================================
-- erp.export_now · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_now()
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$ select to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'); $function$
;
