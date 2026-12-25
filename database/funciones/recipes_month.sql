-- =====================================================================
-- erp.recipes_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recipes_month(p_company uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  -- sin mes: el último con consumo apuntado o, si no hay, el primero del ejercicio abierto
  f := date_trunc('month', coalesce(p_month, (select max(m.month) from erp.recipe_months m where m.company_id = p_company),
    (select make_date(min(y.year), 1, 1) from erp.fiscal_years y where y.company_id = p_company and y.status = 'open'), current_date))::date;
  return jsonb_build_object('month', f,
    'recipes', (select coalesce(jsonb_agg(z.v || jsonb_build_object('id', r.id, 'family', (select code from erp.goods_families where id = r.family_id), 'bundle', (select code from erp.bundles where id = r.bundle_id),
        'people_per_unit', r.people_per_unit, 'written_units', (select m.units from erp.recipe_months m where m.recipe_id = r.id and m.month = f), 'count', z.v->'family',
        'components', (select coalesce(jsonb_agg(to_jsonb(l) - 'company_id' - 'recipe_id' order by l.line_no), '[]') from erp.recipe_lines l where l.recipe_id = r.id),
        'months', (select coalesce(jsonb_agg(m.month order by m.month), '[]') from erp.recipe_months m where m.recipe_id = r.id)) order by r.code), '[]') from erp.recipes r cross join lateral (select erp.recipe_variance(p_company, f, r.id) as v) z where r.company_id = p_company),
    'families', (select coalesce(jsonb_agg(jsonb_build_object('code', g.code, 'name', g.name, 'name_en', g.name_en) order by g.sort, g.code), '[]') from erp.goods_families g where g.company_id = p_company),
    'bundles', (select coalesce(jsonb_agg(jsonb_build_object('code', b.code, 'name', b.name, 'name_en', b.name_en) order by b.code), '[]') from erp.bundles b where b.company_id = p_company),
    'last_month', (select max(m.month) from erp.recipe_months m where m.company_id = p_company));
end $function$
;
