-- =====================================================================
-- erp.onerous_prefix · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.onerous_prefix(p_kind text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case p_kind when 'expense' then '6954' when 'reversal' then '79544' else '4994' end $function$
;
