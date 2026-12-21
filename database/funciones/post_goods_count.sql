-- =====================================================================
-- erp.post_goods_count · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_goods_count(p_company uuid, p_year integer, p_month integer, p_counts jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_fy erp.fiscal_years; v_per erp.accounting_periods; v_last erp.goods_counts;
  f record; v_final numeric; v_init numeric; v_entry uuid; v_count uuid; v_no int; v_n int := 0; v_var numeric := 0;
  v_missing text; v_x jsonb;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register counts in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_to; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  select * into v_per from erp.accounting_periods where fiscal_year_id = v_fy.id and v_to between starting_date and ending_date;
  if v_per.status <> 'open' then
    raise exception 'The month %/% is closed: reopen it before counting', lpad(p_month::text, 2, '0'), p_year;
  end if;
  perform pg_advisory_xact_lock(hashtext('goods_count/' || p_company));
  v_last := erp.goods_last_count(p_company);
  if v_last.id is not null and (v_last.year, v_last.month) = (p_year, p_month) then
    raise exception 'The month %/% is already counted: undo that count first', lpad(p_month::text, 2, '0'), p_year;
  end if;
  if v_last.id is not null and (v_last.year, v_last.month) > (p_year, p_month) then
    raise exception 'A later month (%/%) is already counted', lpad(v_last.month::text, 2, '0'), v_last.year;
  end if;
  if not exists (select 1 from erp.goods_families where company_id = p_company) then raise exception 'Create the families first'; end if;
  if jsonb_typeof(p_counts) <> 'array' then raise exception 'Write the count of every family'; end if;
  for v_x in select * from jsonb_array_elements(p_counts) loop
    if (erp.goods_family(p_company, v_x->>'family')).id is null then raise exception 'Unknown family: %', v_x->>'family'; end if;
  end loop;
  select string_agg(gf.code, ', ' order by gf.sort, gf.code) into v_missing from erp.goods_families gf
  where gf.company_id = p_company and not exists (select 1 from jsonb_array_elements(p_counts) x
                                                where (upper(btrim(x->>'family')) = gf.code or btrim(x->>'family') = gf.id::text)
                                                  and nullif(btrim(x->>'final_value'), '') is not null);
  if v_missing is not null then raise exception 'Write the count of every family: %', v_missing; end if;

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (p_company, v_fy.id, v_to, 'Recuento de mercaderías de ' || lpad(p_month::text, 2, '0') || '/' || p_year
          || ' · variación de existencias', 'REC-' || p_year || '-' || lpad(p_month::text, 2, '0'))
  returning id into v_entry;
  insert into erp.goods_counts (company_id, year, month, count_date, entry_id) values (p_company, p_year, p_month, v_to, v_entry)
  returning id into v_count;
  for f in select g.*, (select round((x->>'final_value')::numeric, 2) from jsonb_array_elements(p_counts) x
                        where upper(btrim(x->>'family')) = g.code or btrim(x->>'family') = g.id::text limit 1) as final_value
           from erp.goods_families g where g.company_id = p_company order by g.sort, g.code loop
    v_final := f.final_value;
    if v_final < 0 then raise exception 'The count of % cannot be negative', f.code; end if;
    v_init := erp.account_balance_in_year(f.stock_account_id, v_fy.id, v_to);
    if v_final > v_init then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, f.stock_account_id, v_final - v_init, 0, 'Recuento · ' || f.name),
        (v_entry, p_company, v_n + 2, f.variation_account_id, 0, v_final - v_init, 'Recuento · ' || f.name);
      v_n := v_n + 2;
    elsif v_final < v_init then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, f.variation_account_id, v_init - v_final, 0, 'Recuento · ' || f.name),
        (v_entry, p_company, v_n + 2, f.stock_account_id, 0, v_init - v_final, 'Recuento · ' || f.name);
      v_n := v_n + 2;
    end if;
    insert into erp.goods_count_lines (count_id, company_id, family_id, initial_value, final_value)
    values (v_count, p_company, f.id, v_init, v_final);
    v_var := v_var + v_init - v_final;
  end loop;
  if v_n = 0 then   -- nada se mueve: el recuento queda sin asiento
    update erp.goods_counts set entry_id = null where id = v_count;
    delete from erp.journal_entries where id = v_entry;
  else
    v_no := erp.post_entry(v_entry);
  end if;
  return jsonb_build_object('count_id', v_count, 'entry_no', v_no, 'variation', v_var);
end $function$
;
