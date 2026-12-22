-- =====================================================================
-- erp.hours_bill_split · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hours_bill_split(p_amount numeric, p_wip numeric)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$ select jsonb_build_object('wip', p_wip, 'income', p_amount - p_wip) $function$
;
