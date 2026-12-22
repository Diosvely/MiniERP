-- =====================================================================
-- erp.budget_check_range · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_check_range(p_name text, p_value jsonb, p_min numeric, p_max numeric)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare x text; v numeric; r record;
begin
  if p_value is null or p_value = 'null'::jsonb then return; end if;
  if jsonb_typeof(p_value) = 'array' and jsonb_array_length(p_value) <> 12 then
    raise exception 'Budget assumption %: write one value or twelve, one per month', p_name;
  end if;
  for r in select q.v from jsonb_array_elements_text(case when jsonb_typeof(p_value) = 'array' then p_value else jsonb_build_array(p_value) end) q(v) loop
    begin
      v := nullif(btrim(r.v), '')::numeric;
    exception when others then v := null; end;
    if v is null then raise exception 'Budget assumption %: it must be a number', p_name; end if;
    if v < p_min or v > p_max then raise exception 'Budget assumption %: it goes from % to % (not %)', p_name, p_min, p_max, v; end if;
  end loop;
end $function$
;
