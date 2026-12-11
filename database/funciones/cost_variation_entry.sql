-- =====================================================================
-- erp.cost_variation_entry · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0112_process_costing_wip   →   la vigente es la de 0112_process_costing_wip
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_variation_entry(m erp.cost_months, p_fy uuid, p_date date, p_stock text, p_stock_name text, p_var text, p_var_name text, p_amount numeric, p_desc text, p_line text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_stock uuid; v_vacc uuid; v_entry uuid; v_digits int;
begin
  select posting_account_digits into v_digits from erp.companies where id = m.company_id;
  select id into v_stock from erp.gl_accounts where company_id = m.company_id and account_type = 'posting' and account_no like p_stock || '%' order by account_no limit 1;
  if v_stock is null then v_stock := erp.create_posting_account(m.company_id, rpad(p_stock, v_digits - 1, '0') || '1', p_stock_name); end if;
  select id into v_vacc from erp.gl_accounts where company_id = m.company_id and account_type = 'posting' and account_no like p_var || '%' order by account_no limit 1;
  if v_vacc is null then v_vacc := erp.create_posting_account(m.company_id, rpad(p_var, v_digits - 1, '0') || '1', p_var_name); end if;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (m.company_id, p_fy, p_date, p_desc || ' · costes ' || lpad(m.month::text, 2, '0') || '/' || m.year)
  returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
    (v_entry, m.company_id, 1, case when p_amount > 0 then v_stock else v_vacc end, abs(p_amount), 0, p_line),
    (v_entry, m.company_id, 2, case when p_amount > 0 then v_vacc else v_stock end, 0, abs(p_amount), p_line);
  return v_entry;
end $function$
;
