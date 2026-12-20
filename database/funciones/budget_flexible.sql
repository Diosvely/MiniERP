-- =====================================================================
-- erp.budget_flexible · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_flexible(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m erp.cost_months; b erp.budgets; v jsonb; v_products jsonb; v_fs numeric; v_fv numeric; v_fb numeric;
  s jsonb; a jsonb; pt jsonb; v_fm numeric; v_fr numeric; v_sf numeric; v_fr_real numeric;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  select * into b from erp.budgets where company_id = m.company_id and year = m.year;
  if not found then
    return jsonb_build_object('has_budget', false, 'month', jsonb_build_object('year', m.year, 'month', m.month, 'status', m.status));
  end if;
  v := erp.budget_month_variance(b.id, p_month);
  s := v->'budget'; a := v->'actual'; pt := v->'partition';

  select jsonb_agg(jsonb_build_object('product', x->>'product', 'name', x->>'name', 'name_en', x->>'name_en',
           'budget_boxes', (x->>'budget_boxes')::numeric, 'actual_boxes', (x->>'actual_boxes')::numeric,
           'budget_price', (x->>'budget_price')::numeric, 'variable_cost', (x->>'variable_cost')::numeric,
           'sales', round((x->>'actual_boxes')::numeric * (x->>'budget_price')::numeric, 2),
           'variable', round((x->>'actual_boxes')::numeric * (x->>'variable_cost')::numeric, 2)) order by o),
         coalesce(sum(round((x->>'actual_boxes')::numeric * (x->>'budget_price')::numeric, 2)), 0),
         coalesce(sum(round((x->>'actual_boxes')::numeric * (x->>'variable_cost')::numeric, 2)), 0),
         coalesce(sum((x->>'actual_boxes')::numeric), 0)
  into v_products, v_fs, v_fv, v_fb
  from jsonb_array_elements(v->'products') with ordinality t(x, o);
  v_fm := v_fs - v_fv;
  v_fr := v_fm - (s->>'fixed')::numeric;
  v_sf := (s->>'result')::numeric - v_fr;               -- estático − flexible
  v_fr_real := v_fr - (a->>'result')::numeric;          -- flexible − real

  return jsonb_build_object('has_budget', true, 'month', m.month, 'year', m.year, 'status', m.status,
    'budget_info', jsonb_build_object('id', b.id, 'year', b.year, 'status', b.status),
    'static', jsonb_build_object('boxes', (s->>'boxes')::numeric, 'sales', (s->>'sales')::numeric, 'variable', (s->>'variable')::numeric,
              'margin', (s->>'margin')::numeric, 'variances', 0, 'fixed', (s->>'fixed')::numeric, 'result', (s->>'result')::numeric),
    'flexible', jsonb_build_object('boxes', v_fb, 'sales', v_fs, 'variable', v_fv, 'margin', v_fm, 'variances', 0,
              'fixed', (s->>'fixed')::numeric, 'result', v_fr),
    'actual', jsonb_build_object('boxes', (a->>'boxes')::numeric, 'sales', (a->>'sales')::numeric, 'variable', (a->>'variable')::numeric,
              'margin', (a->>'margin')::numeric, 'variances', (a->>'variances')::numeric, 'fixed', (a->>'fixed')::numeric,
              'result', (a->>'result')::numeric),
    'bridge', jsonb_build_object(
              'static_flexible', v_sf, 'volume', -(pt->>'volume')::numeric, 'mix', -(pt->>'mix')::numeric,
              'flexible_actual', v_fr_real, 'price', -(pt->>'price')::numeric, 'costs', -(pt->>'costs')::numeric,
              'fixed', -(pt->>'fixed')::numeric,
              'total', (s->>'result')::numeric - (a->>'result')::numeric,
              'check', (v_sf - (-(pt->>'volume')::numeric - (pt->>'mix')::numeric))
                     + (v_fr_real - (-(pt->>'price')::numeric - (pt->>'costs')::numeric - (pt->>'fixed')::numeric))),
    'products', coalesce(v_products, '[]'));
end $function$
;
