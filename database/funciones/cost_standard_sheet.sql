-- =====================================================================
-- erp.cost_standard_sheet · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0113_standard_costing 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_standard_sheet(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_rates jsonb; v_lines jsonb; v_products jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select jsonb_agg(jsonb_build_object('center', c.code, 'name', c.name, 'name_en', c.name_en, 'unit', c.out_unit, 'base', c.base,
           'capacity', c.normal_capacity, 'fixed_cost', r.fixed_cost, 'variable_rate', r.variable_rate,
           'fixed_rate', round(r.fixed_cost / nullif(c.normal_capacity, 0), 6),
           'rate', round(r.fixed_cost / nullif(c.normal_capacity, 0) + r.variable_rate, 6),
           'labour_hours', r.labour_hours, 'labour_rate', r.labour_rate,
           'labour_per_unit', round(r.labour_hours * r.labour_rate, 6),
           'labour_std', round(r.labour_hours * r.labour_rate * c.normal_capacity, 2),
           'hours_at_capacity', round(r.labour_hours * c.normal_capacity, 3)) order by c.sort, c.code)
  into v_rates
  from erp.cost_standard_rates r join erp.cost_centers c on c.id = r.center_id
  where r.company_id = p_company and r.year = p_year;

  select jsonb_agg(jsonb_build_object('product', p.code, 'center', c.code, 'kind', l.kind, 'concept', l.concept, 'unit', l.unit,
           'norm', l.norm, 'price', l.price, 'amount', l.amount) order by p.sort, p.code, c.sort, c.code, l.kind desc, l.sort)
  into v_lines
  from erp.cost_standard_lines(p_company, p_year) l join erp.cost_products p on p.id = l.product_id join erp.cost_centers c on c.id = l.center_id;

  select jsonb_agg(jsonb_build_object('product', p.code, 'name', p.name, 'name_en', p.name_en, 'jars_per_box', p.jars_per_box,
           'per_box', (select round(sum(l.amount), 6) from erp.cost_standard_lines(p_company, p_year) l where l.product_id = p.id),
           'centers', (select jsonb_agg(jsonb_build_object('center', x.code, 'materials', x.m, 'conversion', x.cv, 'total', x.m + x.cv) order by x.sort, x.code)
                       from (select c.code, c.sort, round(coalesce(sum(l.amount) filter (where l.kind = 'material'), 0), 6) as m,
                                    round(coalesce(sum(l.amount) filter (where l.kind = 'conversion'), 0), 6) as cv
                             from erp.cost_standard_lines(p_company, p_year) l join erp.cost_centers c on c.id = l.center_id
                             where l.product_id = p.id group by c.code, c.sort) x)) order by p.sort, p.code)
  into v_products
  from erp.cost_products p
  where p.company_id = p_company and exists (select 1 from erp.cost_standards s where s.product_id = p.id and s.year = p_year);

  return jsonb_build_object('company_id', p_company, 'year', p_year,
    'years', coalesce((select jsonb_agg(distinct s.year) from erp.cost_standards s where s.company_id = p_company), '[]'),
    'rates', coalesce(v_rates, '[]'), 'lines', coalesce(v_lines, '[]'), 'products', coalesce(v_products, '[]'));
end $function$
;
