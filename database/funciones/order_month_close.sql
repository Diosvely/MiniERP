-- =====================================================================
-- erp.order_month_close · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_month_close(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  s jsonb; v_date date; v_fy erp.fiscal_years; v_entry uuid; v_no int; v_id uuid; v_digits int; v_case text; v_n int := 0;
  a record; v_stock uuid; v_vacc uuid;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'Order month not found (or no permission)'; end if;
  perform pg_advisory_xact_lock(hashtext('order_close:' || p_company::text));
  s := erp.order_month(p_company, p_year, p_month);
  if s->>'status' = 'closed' then raise exception 'This order month is already closed'; end if;
  if (s->>'later_closed')::boolean then raise exception 'A later order month is closed: reopen it first'; end if;
  if not (s->>'previous_closed')::boolean then raise exception 'An earlier order month is still open: close it first'; end if;
  if jsonb_array_length(s->'orders') = 0 then raise exception 'There are no orders with costs in this month'; end if;
  if not (s->>'stock_active')::boolean then raise exception 'Activate the warehouse: the material of each order comes from its vouchers'; end if;
  if s->'rate' is null or s->'rate' = 'null'::jsonb then raise exception 'Set the predetermined overhead rate of % first', p_year; end if;
  if (s->>'labour_hours')::numeric > 0 and (s->>'labour')::numeric = 0 then raise exception 'Enter the direct labour of the month: without it there is no cost per hour'; end if;
  if not (s#>>'{check,balanced}')::boolean then
    raise exception 'The orders do not balance with group 6 of the month: group 6 % but vouchers % + costs of the month % (difference %). Is the warehouse month closed?',
      s#>>'{check,group6}', s#>>'{check,materials}', s#>>'{check,costs}', s#>>'{check,difference}';
  end if;
  -- la producción en curso nunca por encima de su coste real (norma 2.ª.4)
  if (s->>'wip')::numeric > (s->>'wip_real')::numeric + 0.01 * greatest(1, jsonb_array_length(s->'orders')) then
    raise exception 'Work in progress (%) would be above its real cost (%)', s->>'wip', s->>'wip_real';
  end if;
  v_date := (s->>'to')::date;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;

  insert into erp.order_months (company_id, year, month, status, entry_id, reverse_entry_id, summary, closed_at)
  values (p_company, p_year, p_month, 'closed', null, null, s, now())
  on conflict (company_id, year, month) do update set status = 'closed', entry_id = null, reverse_entry_id = null,
    summary = excluded.summary, closed_at = now()
  returning id into v_id;
  delete from erp.order_adjustments where order_month_id = v_id;
  insert into erp.order_adjustments (company_id, order_month_id, order_id, amount)
  select p_company, v_id, w.id, j.value::numeric from jsonb_each_text(s#>'{overhead,allocation}') j
  join erp.work_orders w on w.company_id = p_company and w.code = j.key where j.value::numeric <> 0;

  -- El asiento: salen las existencias del mes anterior y entran las de este (en curso a la 33 / 710; terminadas y sin
  -- entregar a la 35 / 712)
  if (s->>'wip_opening')::numeric <> 0 or (s->>'wip')::numeric <> 0 or (s->>'finished_opening')::numeric <> 0 or (s->>'finished')::numeric <> 0 then
    select posting_account_digits into v_digits from erp.companies where id = p_company;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
    values (p_company, v_fy.id, v_date, 'Cierre de pedidos · producción en curso y terminada · ' || lpad(p_month::text, 2, '0') || '/' || p_year)
    returning id into v_entry;
    update erp.order_months set entry_id = v_entry where id = v_id;   -- antes de contabilizar: ya no es un asiento manual
    for a in select * from (values
        ('330', '710', 'Productos en curso', 'Variación de existencias de productos en curso', (s->>'wip_opening')::numeric, (s->>'wip')::numeric),
        ('350', '712', 'Productos terminados', 'Variación de existencias de productos terminados', (s->>'finished_opening')::numeric, (s->>'finished')::numeric))
        as t(st, va, st_name, va_name, op, cl) loop
      continue when a.op = 0 and a.cl = 0;
      select id into v_stock from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like a.st || '%' order by account_no limit 1;
      if v_stock is null then v_stock := erp.create_posting_account(p_company, rpad(a.st, v_digits - 1, '0') || '1', a.st_name); end if;
      select id into v_vacc from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like a.va || '%' order by account_no limit 1;
      if v_vacc is null then v_vacc := erp.create_posting_account(p_company, rpad(a.va, v_digits - 1, '0') || '1', a.va_name); end if;
      if a.op <> 0 then
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
          (v_entry, p_company, v_n + 1, v_vacc, a.op, 0, 'Sale la existencia del mes anterior · ' || a.st_name),
          (v_entry, p_company, v_n + 2, v_stock, 0, a.op, 'Sale la existencia del mes anterior · ' || a.st_name);
        v_n := v_n + 2;
      end if;
      if a.cl <> 0 then
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
          (v_entry, p_company, v_n + 1, v_stock, a.cl, 0, 'Pedidos a fin de mes por su coste acumulado · ' || a.st_name),
          (v_entry, p_company, v_n + 2, v_vacc, 0, a.cl, 'Pedidos a fin de mes por su coste acumulado · ' || a.st_name);
        v_n := v_n + 2;
      end if;
    end loop;
    v_no := erp.post_entry(v_entry);
    -- Si la empresa es la de un caso, el asiento cuenta como el paso de cierre de pedidos
    select case_key into v_case from erp.companies where id = p_company;
    if v_case is not null then
      insert into erp.case_entries (company_id, n, entry_id)
      select p_company, st.n, v_entry from erp.case_steps st where st.case_key = v_case and st.screen = 'orders' and st.phase = 'closing'
      order by st.n limit 1
      on conflict do nothing;
    end if;
  end if;
  return jsonb_build_object('entry_no', v_no, 'wip', s->'wip', 'finished', s->'finished', 'overhead', s->'overhead', 'management', s->'management');
end $function$
;
