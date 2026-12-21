-- =====================================================================
-- erp.returns_month_end · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.returns_month_end(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_to date; v_fy erp.fiscal_years; x record; pol erp.return_policies; v_entry uuid; v_no int; v_n int := 0; v_d numeric; v_r numeric;
  v_var uuid; v_adj numeric := 0; v_radj numeric := 0; v_ch int := 0;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register returns in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  v_fy := erp.open_year_of(p_company, v_to);
  if (select status from erp.accounting_periods where fiscal_year_id = v_fy.id and v_to between starting_date and ending_date) <> 'open' then
    raise exception 'The month %/% is closed: reopen it first', lpad(p_month::text, 2, '0'), p_year;
  end if;
  perform pg_advisory_xact_lock(hashtext('returns/' || p_company));
  if exists (select 1 from erp.return_months m where m.company_id = p_company and (m.year, m.month) > (p_year, p_month)) then
    raise exception 'A later month already has its returns adjusted';
  end if;
  if not exists (select 1 from erp.return_figures(p_company, p_year, p_month)) then raise exception 'Write the return policy of a channel first'; end if;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (p_company, v_fy.id, v_to, 'Devoluciones esperadas de ' || lpad(p_month::text, 2, '0') || '/' || p_year,
          'DEV-' || p_year || '-' || lpad(p_month::text, 2, '0')) returning id into v_entry;
  for x in select * from erp.return_figures(p_company, p_year, p_month) order by sort, code loop
    select * into pol from erp.return_policies where id = x.policy_id;
    select variation_account_id into v_var from erp.goods_families where id = x.family_id;
    v_d := x.adjustment - x.posted; v_r := x.right_adjustment - x.right_posted;
    if v_d <> 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, pol.returns_account_id, greatest(v_d, 0), greatest(-v_d, 0), 'Lo que se espera que vuelva no es ingreso · ' || x.name),
        (v_entry, p_company, v_n + 2, pol.liability_account_id, greatest(-v_d, 0), greatest(v_d, 0), 'Pasivo por reembolso · ' || x.name);
      v_n := v_n + 2;
    end if;
    if v_r <> 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, pol.right_account_id, greatest(v_r, 0), greatest(-v_r, 0), 'Derecho a recuperar mercancía · ' || x.name),
        (v_entry, p_company, v_n + 2, v_var, greatest(-v_r, 0), greatest(v_r, 0), 'Menos coste: esa mercancía volverá · ' || x.name);
      v_n := v_n + 2;
    end if;
    insert into erp.return_months (company_id, family_id, year, month, sales, return_rate, expected, opening, actual, adjustment,
                                   right_target, right_opening, right_used, right_adjustment, entry_ids)
    values (p_company, x.family_id, p_year, p_month, x.sales, x.return_rate, x.expected, x.opening, x.actual, x.adjustment,
            x.right_target, x.right_opening, x.right_used, x.right_adjustment, case when v_d <> 0 or v_r <> 0 then array[v_entry] else '{}' end)
    on conflict (family_id, year, month) do update set sales = excluded.sales, return_rate = excluded.return_rate, expected = excluded.expected,
      opening = excluded.opening, actual = excluded.actual, adjustment = excluded.adjustment, right_target = excluded.right_target,
      right_opening = excluded.right_opening, right_used = excluded.right_used, right_adjustment = excluded.right_adjustment,
      entry_ids = erp.return_months.entry_ids || excluded.entry_ids, updated_at = now();
    v_adj := v_adj + x.adjustment; v_radj := v_radj + x.right_adjustment; v_ch := v_ch + 1;
  end loop;
  if v_n = 0 then
    delete from erp.journal_entries where id = v_entry;
  else
    v_no := erp.post_entry(v_entry);
  end if;
  return jsonb_build_object('channels', v_ch, 'adjustment', v_adj, 'right_adjustment', v_radj, 'entry_no', v_no);
end $function$
;
