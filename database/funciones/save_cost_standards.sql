-- =====================================================================
-- erp.save_cost_standards · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0113_standard_costing   →   la vigente es la de 0113_standard_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_cost_standards(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  return erp.cost_put_standards(v_company, (p->>'year')::int, p);
end $function$
;
