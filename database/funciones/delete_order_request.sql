-- =====================================================================
-- erp.delete_order_request · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_order_request(p_request uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid;
begin
  select company_id into v_company from erp.order_requests where id = p_request;
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  delete from erp.order_requests where id = p_request;
end $function$
;
