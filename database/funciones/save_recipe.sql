-- =====================================================================
-- erp.save_recipe · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_recipe(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_code text := upper(btrim(coalesce(p->>'code', ''))); v_id uuid := nullif(p->>'recipe_id', '')::uuid; v_family uuid; v_bundle uuid; x record; v_line uuid; v_keep uuid[] := '{}'; v_n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Recipe code: up to 8 letters or digits'; end if;
  if length(btrim(coalesce(p->>'name', ''))) not between 1 and 80 then raise exception 'Name the recipe'; end if;
  if coalesce(p->>'service_unit', '') not in ('portion', 'person_day', 'menu', 'piece') then raise exception 'Choose what the recipe is for: portion, person and day, menu or piece'; end if;
  if coalesce(nullif(p->>'people_per_unit', '')::numeric, 1) <= 0 then raise exception 'The people per room must be greater than zero'; end if;
  if nullif(p->>'family', '') is not null then
    select id into v_family from erp.goods_families where company_id = v_company and code = p->>'family';
    if v_family is null then raise exception 'Choose a goods family of this company'; end if;
  end if;
  if nullif(p->>'bundle', '') is not null then
    select id into v_bundle from erp.bundles where company_id = v_company and code = p->>'bundle';
    if v_bundle is null then raise exception 'Choose a bundle of this company'; end if;
  end if;
  if coalesce(jsonb_typeof(p->'lines'), '') <> 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write at least one component of the recipe'; end if;
  if v_id is not null and not exists (select 1 from erp.recipes where id = v_id and company_id = v_company) then raise exception 'Choose a recipe of this company'; end if;
  if exists (select 1 from erp.recipes where company_id = v_company and code = v_code and id is distinct from v_id) then raise exception 'Recipe % already exists', v_code; end if;
  if v_id is null then
    insert into erp.recipes (company_id, code, name, service_unit) values (v_company, v_code, btrim(p->>'name'), p->>'service_unit') returning id into v_id;
  end if;
  update erp.recipes set code = v_code, name = btrim(p->>'name'), name_en = nullif(btrim(p->>'name_en'), ''), service_unit = p->>'service_unit', family_id = v_family, bundle_id = v_bundle,
    people_per_unit = coalesce(nullif(p->>'people_per_unit', '')::numeric, 1) where id = v_id;
  for x in select l from jsonb_array_elements(p->'lines') with ordinality q(l, o) order by o loop
    v_n := v_n + 1;
    if length(btrim(coalesce(x.l->>'name', ''))) not between 1 and 80 then raise exception 'Name every component of the recipe'; end if;
    if coalesce(nullif(x.l->>'quantity', '')::numeric, 0) <= 0 or coalesce(nullif(x.l->>'standard_price', '')::numeric, -1) < 0 then raise exception 'Component %: check its quantity and its price', btrim(x.l->>'name'); end if;
    if coalesce(nullif(x.l->>'yield_pct', '')::numeric, 100) <= 0 or coalesce(nullif(x.l->>'yield_pct', '')::numeric, 100) > 100 then raise exception 'Component %: the yield goes from more than 0 to 100 %%', btrim(x.l->>'name'); end if;
    v_line := nullif(x.l->>'id', '')::uuid;
    if v_line is null then
      insert into erp.recipe_lines (recipe_id, company_id, line_no, name, name_en, kind, unit, quantity, standard_price, yield_pct)
      values (v_id, v_company, v_n, btrim(x.l->>'name'), nullif(btrim(x.l->>'name_en'), ''), coalesce(nullif(x.l->>'kind', ''), 'food'), coalesce(nullif(x.l->>'unit', ''), 'kg'), (x.l->>'quantity')::numeric, (x.l->>'standard_price')::numeric, coalesce(nullif(x.l->>'yield_pct', '')::numeric, 100))
      returning id into v_line;
    else
      update erp.recipe_lines set line_no = v_n, name = btrim(x.l->>'name'), name_en = nullif(btrim(x.l->>'name_en'), ''), kind = coalesce(nullif(x.l->>'kind', ''), 'food'), unit = coalesce(nullif(x.l->>'unit', ''), 'kg'),
        quantity = (x.l->>'quantity')::numeric, standard_price = (x.l->>'standard_price')::numeric, yield_pct = coalesce(nullif(x.l->>'yield_pct', '')::numeric, 100) where id = v_line and recipe_id = v_id;
      if not found then raise exception 'This component is not of this recipe'; end if;
    end if;
    v_keep := v_keep || v_line;
  end loop;
  if exists (select 1 from erp.recipe_lines l join erp.recipe_usage u on u.line_id = l.id where l.recipe_id = v_id and l.id <> all (v_keep)) then
    raise exception 'A component with recorded consumption cannot be removed';
  end if;
  delete from erp.recipe_lines where recipe_id = v_id and id <> all (v_keep);
  return jsonb_build_object('id', v_id, 'cost', erp.recipe_cost(v_id));
end $function$
;
