-- =====================================================================
-- erp.recipe_case_cardon · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recipe_case_cardon(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_id uuid; v_units numeric;
begin
  -- el escandallo del todo incluido: 15,00 € por persona y día
  if not exists (select 1 from erp.recipes where company_id = e and code = 'TI') and exists (select 1 from erp.bundles where company_id = e and code = 'TI') and exists (select 1 from erp.goods_families where company_id = e and code = 'COC') then
    v_id := (erp.save_recipe(jsonb_build_object('company_id', e, 'code', 'TI', 'name', 'Todo incluido', 'name_en', 'All inclusive', 'service_unit', 'person_day', 'family', 'COC', 'bundle', 'TI', 'people_per_unit', 2,
      'lines', '[{"name": "Carne y pescado", "name_en": "Meat and fish", "kind": "food", "unit": "kg", "quantity": 0.45, "standard_price": 14},
                 {"name": "Verdura y fruta", "name_en": "Vegetables and fruit", "kind": "food", "unit": "kg", "quantity": 0.80, "standard_price": 2.5},
                 {"name": "Lácteos y huevos", "name_en": "Dairy and eggs", "kind": "food", "unit": "kg", "quantity": 0.30, "standard_price": 5},
                 {"name": "Pan y bollería", "name_en": "Bread and pastries", "kind": "food", "unit": "kg", "quantity": 0.25, "standard_price": 3},
                 {"name": "Bebidas", "name_en": "Drinks", "kind": "drink", "unit": "l", "quantity": 2, "standard_price": 1.5},
                 {"name": "Aceites y condimentos", "name_en": "Oils and seasonings", "kind": "other", "unit": "unit", "quantity": 1, "standard_price": 1.45}]'::jsonb))->>'id')::uuid;
    -- el consumo de julio, del recuento de la cocina. Lo que hay al empezar y al acabar es lo mismo, como en el recuento
    v_units := erp.recipe_units(v_id, '2026-07-01');
    if v_units is not null and exists (select 1 from erp.goods_counts c where c.company_id = e and c.year = 2026 and c.month = 7 and c.status = 'posted') then
      perform erp.save_recipe_usage(jsonb_build_object('company_id', e, 'recipe_id', v_id, 'month', '2026-07-01', 'lines',
        (select jsonb_agg(jsonb_build_object('line_id', l.id, 'initial_qty', q.stock, 'purchased_qty', round(v_units * q.qty, 3), 'final_qty', q.stock, 'other_qty', 0, 'real_price', q.price))
         from erp.recipe_lines l join (values (1, 0.55, 14.5, 200), (2, 0.95, 2.5, 300), (3, 0.30, 5, 150), (4, 0.30, 3, 40), (5, 2.2, 1.5, 900), (6, 1, 1.45, 500)) q(n, qty, price, stock) on q.n = l.line_no where l.recipe_id = v_id)));
    end if;
  end if;
  -- el grupo que pide 40 noches en julio: 10 habitaciones durante 4 noches
  if not exists (select 1 from erp.order_requests where company_id = e) then
    perform erp.save_order_request(jsonb_build_object('company_id', e, 'name', 'Grupo de julio (ficticio)', 'name_en', 'July group (fictitious)', 'request_date', '2026-06-15', 'params',
      '{"check_in": "2026-07-13", "rooms": 10, "nights": 4, "price": 55, "displaced_price": 140, "variable_costs": [{"key": "amenities", "amount": 1}, {"key": "laundry", "amount": 2.3}, {"key": "energy", "amount": 3}]}'::jsonb));
  end if;
  -- pisos: dos habitaciones por hora. En julio, ocho personas, 21 días de 8 horas cada una
  if not exists (select 1 from erp.productivity_norms where company_id = e) then
    perform erp.save_productivity_norm(jsonb_build_object('company_id', e, 'post', 'Pisos', 'units_per_hour', 2));
  end if;
  update erp.business_facts set housekeeping_hours = 8 * 21 * 8 where company_id = e and year = 2026 and month = 7 and template = 'hotel' and housekeeping_hours is null;
end $function$
;
