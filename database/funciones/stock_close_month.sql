-- =====================================================================
-- erp.stock_close_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_close_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  s jsonb; a jsonb; v_date date; v_fy erp.fiscal_years; v_entry uuid; v_no int; v_n int := 0; v_id uuid;
  v_stock uuid; v_var_acc uuid; v_digits int; v_amt numeric; v_case text;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  perform pg_advisory_xact_lock(hashtext('stock_close:' || p_company::text));
  s := erp.stock_month(p_company, p_year, p_month);
  if not (s->>'active')::boolean then raise exception 'The warehouse starts on %: nothing to close in %/%', s->>'start_date', lpad(p_month::text, 2, '0'), p_year; end if;
  if s->>'status' = 'closed' then raise exception 'The warehouse of this month is already closed'; end if;
  if not (s->>'previous_closed')::boolean then raise exception 'An earlier warehouse month is still open: close it first'; end if;
  v_date := (s->>'to')::date;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if not (s#>>'{check,balanced}')::boolean and (s#>>'{check,difference}')::numeric = 0 then   -- 0166: el total puede cuadrar con dos cuentas mal
    raise exception 'The warehouse balances in total but not by account: %. Every purchase and credit memo of a material must enter through its invoice.',
      (select string_agg((y->>'account') || ' ' || (y->>'difference'), ', ') from jsonb_array_elements(s->'purchases_check') y where (y->>'difference')::numeric <> 0);
  end if;
  if not (s#>>'{check,balanced}')::boolean then
    raise exception 'The warehouse does not balance: purchases % − change in inventories % = % but vouchers and stock differences add up to % (difference %). Every purchase of a material must enter through its invoice.',
      s->>'purchases_financial', s->>'variation', s#>>'{check,left}', s#>>'{check,right}', s#>>'{check,difference}';
  end if;

  if exists (select 1 from jsonb_array_elements(s->'accounts') x where (x->>'variation')::numeric <> 0) then
    select posting_account_digits into v_digits from erp.companies where id = p_company;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
    values (p_company, v_fy.id, v_date, 'Cierre de almacén · existencias finales del kárdex · ' || lpad(p_month::text, 2, '0') || '/' || p_year)
    returning id into v_entry;
    for a in select * from jsonb_array_elements(s->'accounts') loop
      v_amt := (a->>'variation')::numeric;
      continue when v_amt = 0;
      select id into v_stock from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like (a->>'stock_account') || '%' order by account_no limit 1;
      if v_stock is null then
        v_stock := erp.create_posting_account(p_company, rpad(a->>'stock_account', v_digits - 1, '0') || '1',
                     case substr(a->>'stock_account', 2, 1) when '1' then 'Materias primas' else 'Otros aprovisionamientos' end);
      end if;
      select id into v_var_acc from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like (a->>'variation_account') || '%' order by account_no limit 1;
      if v_var_acc is null then
        v_var_acc := erp.create_posting_account(p_company, rpad(a->>'variation_account', v_digits - 1, '0') || '1',
                       case substr(a->>'stock_account', 2, 1) when '1' then 'Variación de existencias de materias primas' else 'Variación de existencias de otros aprovisionamientos' end);
      end if;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, case when v_amt > 0 then v_stock else v_var_acc end, abs(v_amt), 0, 'Existencias finales del kárdex'),
        (v_entry, p_company, v_n + 2, case when v_amt > 0 then v_var_acc else v_stock end, 0, abs(v_amt), 'Existencias finales del kárdex');
      v_n := v_n + 2;
    end loop;
  end if;

  insert into erp.stock_months (company_id, year, month, status, entry_id, reverse_entry_id, summary, closed_at)
  values (p_company, p_year, p_month, 'closed', v_entry, null, s, now())
  on conflict (company_id, year, month) do update set status = 'closed', entry_id = excluded.entry_id, reverse_entry_id = null,
    summary = excluded.summary, closed_at = now()
  returning id into v_id;
  if v_entry is not null then v_no := erp.post_entry(v_entry); end if;

  -- Si la empresa es la de un caso, el asiento cuenta como el paso «cierre de almacén» de su lista
  select case_key into v_case from erp.companies where id = p_company;
  if v_entry is not null and v_case is not null then
    insert into erp.case_entries (company_id, n, entry_id)
    select p_company, st.n, v_entry from erp.case_steps st where st.case_key = v_case and st.screen = 'stock'
    order by st.n desc limit 1
    on conflict do nothing;
  end if;
  return jsonb_build_object('entry_no', v_no, 'variation', s->'variation', 'check', s->'check');
end $function$
;
