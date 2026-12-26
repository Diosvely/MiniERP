-- =====================================================================
-- erp.ric_distribution_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.ric_distribution_of(p_allocation uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select o.id from erp.ric_allocations a join erp.equity_operations o on o.company_id = a.company_id and o.kind = 'distribution' and o.status = 'posted' and o.result->>'ric_allocation_id' = a.id::text
  where a.id = p_allocation limit 1;
$function$
;
