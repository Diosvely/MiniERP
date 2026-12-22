-- =====================================================================
-- erp.budget_build · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_build(p_model uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare b erp.budget_models; n int;
begin
  select * into b from erp.budget_models where id = p_model;
  if not found or not erp.can_write(b.company_id) then raise exception 'No permission to write in this company'; end if;
  n := erp.budget_model_fill(b.id);
  return jsonb_build_object('model_id', b.id, 'year', b.year, 'engine', b.engine, 'cash_lines', n,
    'lines', (select count(*) from erp.budget_model_lines where model_id = b.id));
end $function$
;
