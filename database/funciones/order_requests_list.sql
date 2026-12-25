-- =====================================================================
-- erp.order_requests_list · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_requests_list(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_rooms int; v_case text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select max(f.rooms) into v_rooms from erp.business_facts f where f.company_id = p_company and f.template = 'hotel';
  select case_key into v_case from erp.companies where id = p_company;
  return jsonb_build_object('kind', case when v_rooms is not null then 'hotel' else 'order' end, 'rooms', v_rooms,
    'requests', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'name_en', q.name_en, 'request_date', q.request_date, 'params', q.params, 'status', q.status,
        'result', coalesce(q.result, erp.accept_order(q.params || jsonb_build_object('company_id', p_company)))) order by q.request_date desc, q.name), '[]') from erp.order_requests q where q.company_id = p_company),
    'recipes', (select coalesce(jsonb_agg(jsonb_build_object('code', r.code, 'name', r.name, 'name_en', r.name_en) order by r.code), '[]') from erp.recipes r where r.company_id = p_company),
    'example', case v_case when 'imprenta_tabaiba' then erp.accept_order_example() end);
end $function$
;
