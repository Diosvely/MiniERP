-- =====================================================================
-- erp.business_combination_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0129_fixed_assets_leasing   →   la vigente es la de 0129_fixed_assets_leasing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.business_combination_preview(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_price   numeric := round(nullif(p->>'price', '')::numeric, 2);
  v_sum     numeric := 0;
  x         jsonb;
begin
  if v_company is null or not erp.can_read(v_company) then raise exception 'No permission to read this company'; end if;
  if v_price is null or v_price <= 0 then raise exception 'The price of the business must be greater than zero'; end if;
  if jsonb_typeof(p->'assets') <> 'array' or jsonb_array_length(p->'assets') = 0 then
    raise exception 'List the identifiable assets of the business at their fair value';
  end if;
  for x in select * from jsonb_array_elements(p->'assets') loop
    if coalesce(nullif(x->>'fair_value', '')::numeric, 0) <= 0 then raise exception 'Each asset needs a fair value greater than zero'; end if;
    v_sum := v_sum + round((x->>'fair_value')::numeric, 2);
  end loop;
  return jsonb_build_object('price', v_price, 'assets_total', v_sum, 'goodwill', v_price - v_sum,
    'goodwill_life_months', coalesce(nullif(p->>'goodwill_life_months', '')::int, 120), 'valid', v_price - v_sum >= 0);
end $function$
;
