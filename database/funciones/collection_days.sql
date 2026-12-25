-- =====================================================================
-- erp.collection_days · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.collection_days(p_pending numeric, p_invoiced numeric, p_days integer)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$ select round(p_pending * p_days / nullif(p_invoiced, 0), 1) $function$
;
