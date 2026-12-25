-- =====================================================================
-- erp.decide_order_request · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.decide_order_request(p_request uuid, p_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare q erp.order_requests; v jsonb;
begin
  select * into q from erp.order_requests where id = p_request;
  if not found or not erp.can_write(q.company_id) then raise exception 'No permission to write in this company'; end if;
  if coalesce(p_status, '') not in ('pending', 'accepted', 'rejected') then raise exception 'Choose accept, reject or pending'; end if;
  if p_status <> 'pending' then v := erp.accept_order(q.params || jsonb_build_object('company_id', q.company_id)); end if;
  update erp.order_requests set status = p_status, result = v where id = p_request;
  return jsonb_build_object('id', p_request, 'status', p_status);
end $function$
;
