-- =====================================================================
-- erp.close_cost_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0111_process_costing 0112_process_costing_wip   →   la vigente es la de 0112_process_costing_wip
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.close_cost_month(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  m erp.cost_months; calc jsonb; v_fy erp.fiscal_years; v_date date; v_entry uuid; v_wentry uuid; v_no int; v_wno int;
  v_var numeric; v_wvar numeric; v_case text; v_step int;
begin
  select * into m from erp.cost_months where id = p_month for update;
  if not found or not erp.can_write(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  if m.status <> 'draft' then raise exception 'This costing month is already closed'; end if;
  v_date := (make_date(m.year, m.month, 1) + interval '1 month' - interval '1 day')::date;
  select * into v_fy from erp.fiscal_years where company_id = m.company_id and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if exists (select 1 from erp.inventory_counts c where c.fiscal_year_id = v_fy.id and c.status = 'posted') then
    raise exception 'The year-end inventory count of % is already posted: undo it before closing a costing month', v_fy.year;
  end if;
  -- El orden de los meses: no se cierra uno con un mes posterior cerrado ni con uno anterior abierto
  if exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'closed'
             and (x.year, x.month) > (m.year, m.month)) then
    raise exception 'A later costing month is closed: reopen it first';
  end if;
  if exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'draft'
             and (x.year, x.month) < (m.year, m.month)) then
    raise exception 'An earlier costing month is still open: close it first';
  end if;

  calc := erp.cost_month_calc(p_month);
  if not (calc->>'balanced')::boolean then
    raise exception 'The costing does not balance with group 6 of the month (difference %): fix it before closing',
      (select string_agg((b->>'account') || ': ' || (b->>'difference'), ', ') from jsonb_array_elements(calc->'balance') b
       where (b->>'difference')::numeric <> 0);
  end if;
  if jsonb_array_length(calc->'products') = 0 then raise exception 'There is no production in this month'; end if;

  -- El almacén a precio medio ponderado (NRV 10.ª), con la existencia inicial del mes anterior cerrado
  delete from erp.cost_valuations where month_id = m.id;
  insert into erp.cost_valuations (month_id, company_id, product_id, opening_boxes, opening_value, produced, production_cost,
                                   sold, closing_boxes, unit_cost, closing_value)
  select m.id, m.company_id, p.id, (w->>'opening_boxes')::numeric, (w->>'opening_value')::numeric, (w->>'produced')::numeric,
         (w->>'production_cost')::numeric, (w->>'sold')::numeric, (w->>'closing_boxes')::numeric,
         coalesce((w->>'unit_cost')::numeric, 0), (w->>'closing_value')::numeric
  from jsonb_array_elements(calc->'warehouse') w join erp.cost_products p on p.company_id = m.company_id and p.code = w->>'product';
  if exists (select 1 from erp.cost_valuations where month_id = m.id and closing_boxes < 0) then
    raise exception 'More boxes sold than available: check the sales of the month';
  end if;

  -- La producción en curso final (la inicial del mes siguiente)
  delete from erp.cost_wip where month_id = m.id;
  insert into erp.cost_wip (month_id, company_id, center_id, product_id, qty, pct, value_material, value_conversion, value)
  select m.id, m.company_id, c.id, p.id, (w->>'qty')::numeric, (w->>'pct')::numeric, (w->>'value_material')::numeric,
         (w->>'value_conversion')::numeric, (w->>'value')::numeric
  from jsonb_array_elements(calc->'wip') w
  join erp.cost_centers c on c.company_id = m.company_id and c.code = w->>'center'
  join erp.cost_products p on p.company_id = m.company_id and p.code = w->>'product'
  where (w->>'qty')::numeric > 0;

  -- Los asientos: la variación de las existencias finales frente a las iniciales (solo si no es 0)
  select coalesce(sum(closing_value - opening_value), 0) into v_var from erp.cost_valuations where month_id = m.id;
  v_wvar := (calc#>>'{totals,wip_variation}')::numeric;
  if v_var <> 0 then
    v_entry := erp.cost_variation_entry(m, v_fy.id, v_date, '350', 'Productos terminados', '712',
                 'Variación de existencias de productos terminados', v_var, 'Variación de existencias de productos terminados',
                 'Existencias finales a precio medio ponderado');
    update erp.cost_months set close_entry_id = v_entry where id = m.id;   -- antes de contabilizar: ya no es un asiento manual
    v_no := erp.post_entry(v_entry);
  end if;
  if v_wvar <> 0 then
    v_wentry := erp.cost_variation_entry(m, v_fy.id, v_date, '330', 'Productos en curso', '710',
                  'Variación de existencias de productos en curso', v_wvar, 'Variación de existencias de productos en curso',
                  'Producción en curso por unidades equivalentes');
    update erp.cost_months set wip_entry_id = v_wentry where id = m.id;
    v_wno := erp.post_entry(v_wentry);
  end if;
  update erp.cost_months set status = 'closed', closed_at = now(), close_entry_id = v_entry, wip_entry_id = v_wentry where id = m.id;

  -- Si la empresa es la de un caso, los asientos cuentan como el paso «cerrar el mes» que le toca (el 1.º mes, el
  -- primer paso de cierre de costes; el 2.º, el segundo…)
  select case_key into v_case from erp.companies where id = m.company_id;
  if v_case is not null and (v_entry is not null or v_wentry is not null) then
    select s.n into v_step from erp.case_steps s where s.case_key = v_case and s.screen = 'cost_month' order by s.n
    offset (select count(*) from erp.cost_months x where x.company_id = m.company_id and (x.year, x.month) < (m.year, m.month))
    limit 1;
    if v_step is not null then
      insert into erp.case_entries (company_id, n, entry_id)
      select m.company_id, v_step, x from unnest(array[v_entry, v_wentry]) x where x is not null
      on conflict do nothing;
    end if;
  end if;
  return jsonb_build_object('month_id', m.id, 'entry_no', v_no, 'amount', v_var, 'wip_entry_no', v_wno, 'wip_amount', v_wvar);
end $function$
;
