-- =====================================================================
-- erp.save_recipe_usage · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_recipe_usage(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; r erp.recipes; f date := date_trunc('month', (p->>'month')::date)::date; v_units numeric := nullif(p->>'units', '')::numeric; l erp.recipe_lines; x jsonb; v_q numeric[]; k text; v jsonb; n numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into r from erp.recipes where id = nullif(p->>'recipe_id', '')::uuid and company_id = v_company;
  if not found then raise exception 'Choose a recipe of this company'; end if;
  if f is null then raise exception 'Choose the month'; end if;
  if v_units <= 0 then raise exception 'The units served must be greater than zero'; end if;
  if r.family_id is not null and not exists (select 1 from erp.goods_counts c where c.company_id = v_company and c.year = extract(year from f) and c.month = extract(month from f) and c.status = 'posted') then
    raise exception 'Count the goods of that month first: the consumption comes from the count';
  end if;
  insert into erp.recipe_months (recipe_id, company_id, month, units) values (r.id, v_company, f, v_units) on conflict (recipe_id, month) do update set units = excluded.units;
  if erp.recipe_units(r.id, f) is null then raise exception 'Write the units served in the month'; end if;
  for l in select * from erp.recipe_lines where recipe_id = r.id order by line_no loop
    select y into x from jsonb_array_elements(case when jsonb_typeof(p->'lines') = 'array' then p->'lines' else '[]' end) y where y->>'line_id' = l.id::text;
    if x is null then raise exception 'Write the consumption of every component: % is missing', l.name; end if;
    v_q := '{}';
    foreach k in array array['initial_qty', 'purchased_qty', 'final_qty', 'other_qty', 'real_price'] loop
      n := coalesce(nullif(x->>k, '')::numeric, 0);
      if n < 0 then raise exception 'Component %: check its quantity and its price', l.name; end if;
      v_q := v_q || n;
    end loop;
    if v_q[1] + v_q[2] < v_q[3] + v_q[4] then raise exception 'Component %: more is left or used elsewhere than there was', l.name; end if;
    insert into erp.recipe_usage (line_id, recipe_id, company_id, month, initial_qty, purchased_qty, final_qty, other_qty, real_price, standard_quantity, standard_price, yield_pct)
    values (l.id, r.id, v_company, f, v_q[1], v_q[2], v_q[3], v_q[4], v_q[5], l.quantity, l.standard_price, l.yield_pct)
    on conflict (line_id, month) do update set initial_qty = excluded.initial_qty, purchased_qty = excluded.purchased_qty, final_qty = excluded.final_qty, other_qty = excluded.other_qty, real_price = excluded.real_price,
      standard_quantity = excluded.standard_quantity, standard_price = excluded.standard_price, yield_pct = excluded.yield_pct;
  end loop;
  v := erp.recipe_variance(v_company, f, r.id);
  if (v->>'real')::numeric > (v#>>'{family,real_cost}')::numeric then
    raise exception 'The consumption adds up to % and the count of the family says %', v->>'real', v#>>'{family,real_cost}';
  end if;
  return jsonb_build_object('month', f, 'standard', v->'standard', 'real', v->'real', 'variance', v->'variance');
end $function$
;
