-- =====================================================================
-- erp.save_order_request · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_order_request(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid := nullif(p->>'request_id', '')::uuid; v_params jsonb := coalesce(p->'params', '{}') - 'company_id'; v jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if length(btrim(coalesce(p->>'name', ''))) not between 1 and 100 then raise exception 'Name the order or booking'; end if;
  if nullif(p->>'request_date', '') is null then raise exception 'Choose the day'; end if;
  v := erp.accept_order(v_params || jsonb_build_object('company_id', v_company));
  if v_id is null then
    insert into erp.order_requests (company_id, name, name_en, request_date, params) values (v_company, btrim(p->>'name'), nullif(btrim(p->>'name_en'), ''), (p->>'request_date')::date, v_params) returning id into v_id;
  else
    update erp.order_requests set name = btrim(p->>'name'), name_en = nullif(btrim(p->>'name_en'), ''), request_date = (p->>'request_date')::date, params = v_params where id = v_id and company_id = v_company and status = 'pending';
    if not found then raise exception 'This request is already decided: reopen it first'; end if;
  end if;
  return jsonb_build_object('id', v_id, 'result', v);
end $function$
;
