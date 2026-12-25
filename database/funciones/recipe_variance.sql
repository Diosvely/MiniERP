-- =====================================================================
-- erp.recipe_variance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recipe_variance(p_company uuid, p_month date, p_recipe uuid, p_units numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r erp.recipes; f date := date_trunc('month', p_month)::date; t date; v_units numeric; v_lines jsonb; v_has boolean; v_std numeric; v_real numeric; v_qty numeric; v_price numeric; g jsonb; v_family jsonb; v_sales numeric; v_over numeric; v_gap numeric;
  v_ds numeric; v_dr numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'Choose the month'; end if;
  select * into r from erp.recipes where id = p_recipe and company_id = p_company;
  if not found then raise exception 'Choose a recipe of this company'; end if;
  if p_units <= 0 then raise exception 'The units served must be greater than zero'; end if;
  t := (f + interval '1 month')::date - 1;
  v_units := coalesce(p_units, erp.recipe_units(r.id, f));
  v_has := exists (select 1 from erp.recipe_usage u where u.recipe_id = r.id and u.month = f);
  select jsonb_agg(jsonb_build_object('line_id', q.id, 'name', q.name, 'name_en', q.name_en, 'kind', q.kind, 'unit', q.unit, 'quantity', q.quantity, 'standard_price', q.price, 'yield_pct', q.yield_pct,
           'unit_standard', round(erp.recipe_line_cost(q.quantity, q.price, q.yield_pct), 4), 'standard_qty', round(q.standard_qty, 3), 'standard', q.standard,
           'initial_qty', q.initial_qty, 'purchased_qty', q.purchased_qty, 'final_qty', q.final_qty, 'other_qty', q.other_qty, 'real_qty', q.real_qty, 'real_price', q.real_price,
           'unit_real_qty', round(q.real_qty / nullif(v_units, 0), 4), 'unit_real', round(q.real_cost / nullif(v_units, 0), 4), 'real', q.real_cost, 'quantity_variance', q.quantity_variance, 'price_variance', q.price_variance, 'total', q.total) order by q.line_no),
         sum(q.standard), sum(q.real_cost), sum(q.quantity_variance), sum(q.price_variance), sum(q.standard) filter (where q.kind = 'drink'), sum(q.real_cost) filter (where q.kind = 'drink')
    into v_lines, v_std, v_real, v_qty, v_price, v_ds, v_dr
  from (select l.id, l.line_no, l.name, l.name_en, l.kind, l.unit, coalesce(u.standard_quantity, l.quantity) as quantity, coalesce(u.standard_price, l.standard_price) as price, coalesce(u.yield_pct, l.yield_pct) as yield_pct,
               u.initial_qty, u.purchased_qty, u.final_qty, u.other_qty, u.initial_qty + u.purchased_qty - u.final_qty - u.other_qty as real_qty, u.real_price, x.*
        from erp.recipe_lines l left join erp.recipe_usage u on u.line_id = l.id and u.month = f
        cross join lateral erp.recipe_line_variance(v_units, coalesce(u.standard_quantity, l.quantity), coalesce(u.standard_price, l.standard_price), coalesce(u.yield_pct, l.yield_pct), u.initial_qty + u.purchased_qty - u.final_qty - u.other_qty, u.real_price) x
        where l.recipe_id = r.id) q;
  -- la familia del recuento: cuánto se pasó del objetivo y qué parte explica el escandallo
  if r.family_id is not null then
    select x into g from jsonb_array_elements(erp.goods_margin(p_company, extract(year from f)::int, extract(month from f)::int)->'families') x where x->>'code' = (select code from erp.goods_families where id = r.family_id);
    if g->>'real_cost' is not null then
      v_over := (g->>'real_cost')::numeric - (g->>'theoretical_cost')::numeric;
      -- en un paquete, lo que su comida «puede» costar según el margen de la familia: se calcula sobre su parte del precio del paquete
      if r.bundle_id is not null then
        select round(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, f, t) * s.price) * b.share, 2) into v_sales
        from erp.stays s cross join (select sum(y.standalone_price) filter (where y.account_id = gf.sales_account_id) / nullif(sum(y.standalone_price), 0) as share
                                     from erp.bundle_parts y cross join erp.goods_families gf where y.bundle_id = r.bundle_id and gf.id = r.family_id) b
        where s.bundle_id = r.bundle_id and s.status not in ('no_show', 'cancelled') group by b.share;
        v_gap := v_std - erp.goods_theoretical_cost(v_sales, (g->>'target_margin')::numeric);
      end if;
      v_family := jsonb_build_object('code', g->>'code', 'name', g->>'name', 'name_en', g->>'name_en', 'target_margin', g->'target_margin', 'real_cost', g->'real_cost', 'target_cost', g->'theoretical_cost', 'overspend', v_over, 'known_shrink', g->'known_shrink',
        'explained', v_real - v_std, 'rest', v_over - (v_real - v_std), 'package_sales', v_sales, 'recipe_over_target', v_gap, 'other_services', v_over - (v_real - v_std) - v_gap);
    end if;
  end if;
  return jsonb_build_object('recipe_id', r.id, 'code', r.code, 'name', r.name, 'name_en', r.name_en, 'service_unit', r.service_unit, 'month', f, 'units', v_units, 'has_usage', v_has,
    'unit_cost', erp.recipe_cost(r.id), 'unit_standard', round(v_std / nullif(v_units, 0), 2), 'unit_real', round(v_real / nullif(v_units, 0), 2), 'standard', v_std, 'real', v_real, 'variance', v_real - v_std,
    'quantity_variance', v_qty, 'price_variance', v_price, 'drink_standard', v_ds, 'drink_real', v_dr, 'lines', coalesce(v_lines, '[]'), 'family', v_family);
end $function$
;
