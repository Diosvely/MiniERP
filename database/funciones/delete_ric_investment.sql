-- =====================================================================
-- erp.delete_ric_investment · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_ric_investment(p_investment uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare i erp.ric_investments;
begin
  select * into i from erp.ric_investments where id = p_investment;
  if i.id is null or not erp.can_write(i.company_id) then raise exception 'No permission to change the RIC of this company'; end if;
  delete from erp.ric_investments where id = i.id;
  return jsonb_build_object('description', i.description);
end $function$
;
