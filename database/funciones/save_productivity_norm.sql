-- =====================================================================
-- erp.save_productivity_norm · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_productivity_norm(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_post text := btrim(coalesce(p->>'post', '')); v_product uuid := nullif(p->>'product_id', '')::uuid; v_units numeric := nullif(p->>'units_per_hour', '')::numeric; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if length(v_post) not between 1 and 60 then raise exception 'Write the post'; end if;
  if v_product is not null and not exists (select 1 from erp.cost_products where id = v_product and company_id = v_company) then raise exception 'This product is not of this company'; end if;
  if v_units is null or v_units <= 0 then raise exception 'The norm must be greater than zero'; end if;
  insert into erp.productivity_norms (company_id, post, product_id, units_per_hour) values (v_company, v_post, v_product, v_units)
  on conflict (company_id, post, product_id) do update set units_per_hour = excluded.units_per_hour returning id into v_id;
  return jsonb_build_object('id', v_id);
end $function$
;
