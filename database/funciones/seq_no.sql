-- =====================================================================
-- erp.seq_no · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.seq_no(p_no bigint, p_digits integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select lpad(p_no::text, greatest(p_digits, length(p_no::text)), '0');
$function$
;
