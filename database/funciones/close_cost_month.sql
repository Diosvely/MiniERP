-- =====================================================================
-- erp.close_cost_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0111_process_costing   →   la vigente es la de 0111_process_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.close_cost_month(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  m erp.cost_months; calc jsonb; v_fy erp.fiscal_years; v_date date; v_entry uuid; v_no int;
  v_var numeric; v_fg uuid; v_712 uuid; v_case text;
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

  -- Valoración a precio medio ponderado (NRV 10.ª): (valor inicial + coste del mes) / (cajas iniciales + producidas)
  delete from erp.cost_valuations where month_id = m.id;
  insert into erp.cost_valuations (month_id, company_id, product_id, opening_boxes, opening_value, produced, production_cost,
                                   sold, closing_boxes, unit_cost, closing_value)
  select m.id, m.company_id, p.id, o.boxes, o.value, x.boxes, x.cost, coalesce(s.boxes, 0),
         o.boxes + x.boxes - coalesce(s.boxes, 0),
         round((o.value + x.cost) / nullif(o.boxes + x.boxes, 0), 6),
         round((o.boxes + x.boxes - coalesce(s.boxes, 0)) * (o.value + x.cost) / nullif(o.boxes + x.boxes, 0), 2)
  from erp.cost_products p
  join lateral (select (j->>'boxes')::numeric as boxes, (j->>'cost')::numeric as cost
                from jsonb_array_elements(calc->'products') j where j->>'product' = p.code) x on true
  left join erp.cost_sales s on s.month_id = m.id and s.product_id = p.id
  cross join lateral (
    select coalesce((select v.closing_boxes from erp.cost_valuations v join erp.cost_months pm on pm.id = v.month_id
                     where v.product_id = p.id and pm.status = 'closed' order by pm.year desc, pm.month desc limit 1), 0) as boxes,
           coalesce((select v.closing_value from erp.cost_valuations v join erp.cost_months pm on pm.id = v.month_id
                     where v.product_id = p.id and pm.status = 'closed' order by pm.year desc, pm.month desc limit 1), 0) as value) o
  where p.company_id = m.company_id;
  if exists (select 1 from erp.cost_valuations where month_id = m.id and closing_boxes < 0) then
    raise exception 'More boxes sold than available: check the sales of the month';
  end if;

  -- El asiento: la variación de las existencias finales frente a las iniciales
  select coalesce(sum(closing_value - opening_value), 0) into v_var from erp.cost_valuations where month_id = m.id;
  if v_var <> 0 then
    select id into v_fg from erp.gl_accounts where company_id = m.company_id and account_type = 'posting' and account_no like '350%' order by account_no limit 1;
    if v_fg is null then v_fg := erp.create_posting_account(m.company_id, rpad('350', (select posting_account_digits from erp.companies where id = m.company_id) - 1, '0') || '1', 'Productos terminados'); end if;
    select id into v_712 from erp.gl_accounts where company_id = m.company_id and account_type = 'posting' and account_no like '712%' order by account_no limit 1;
    if v_712 is null then v_712 := erp.create_posting_account(m.company_id, rpad('712', (select posting_account_digits from erp.companies where id = m.company_id) - 1, '0') || '1', 'Variación de existencias de productos terminados'); end if;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
    values (m.company_id, v_fy.id, v_date, 'Variación de existencias de productos terminados · costes ' || lpad(m.month::text, 2, '0') || '/' || m.year)
    returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
      (v_entry, m.company_id, 1, case when v_var > 0 then v_fg else v_712 end, abs(v_var), 0, 'Existencias finales a precio medio ponderado'),
      (v_entry, m.company_id, 2, case when v_var > 0 then v_712 else v_fg end, 0, abs(v_var), 'Existencias finales a precio medio ponderado');
    update erp.cost_months set close_entry_id = v_entry where id = m.id;   -- antes de contabilizar: ya no es un asiento manual
    v_no := erp.post_entry(v_entry);
  end if;
  update erp.cost_months set status = 'closed', closed_at = now(), close_entry_id = v_entry where id = m.id;

  -- Si la empresa es la de un caso, el asiento cuenta como el paso «cerrar el mes» de su lista
  select case_key into v_case from erp.companies where id = m.company_id;
  if v_entry is not null and v_case is not null then
    insert into erp.case_entries (company_id, n, entry_id)
    select m.company_id, s.n, v_entry from erp.case_steps s where s.case_key = v_case and s.screen = 'cost_month'
    on conflict do nothing;
  end if;
  return jsonb_build_object('month_id', m.id, 'entry_no', v_no, 'amount', v_var);
end $function$
;
