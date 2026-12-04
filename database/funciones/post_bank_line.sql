-- =====================================================================
-- erp.post_bank_line · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_bank_line(p_line uuid, p_account_no text, p_withholding_pct numeric DEFAULT 0, p_description text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  l       erp.bank_statement_lines;
  s       erp.bank_statements;
  v_acc   erp.gl_accounts;
  v_ret   erp.gl_accounts;
  v_fy    uuid;
  v_entry uuid;
  v_no    int;
  v_gross numeric;
  v_wh    numeric := 0;
  v_m     uuid;
  v_desc  text;
begin
  select * into l from erp.bank_statement_lines where id = p_line;
  if not found then raise exception 'Statement line not found (or no permission)'; end if;
  s := erp.open_statement(l.statement_id);
  if l.match_id is not null then raise exception 'This statement line is already matched'; end if;
  select * into v_acc from erp.gl_accounts where company_id = s.company_id and account_no = p_account_no and account_type = 'posting';
  if not found then raise exception 'Account % does not exist', coalesce(p_account_no, ''); end if;
  if v_acc.account_no ~ '^(57|43|40|41|438|407|46|47|239|209|5208|5209)' then   -- 0107 · SEG-35: anticipos de inmovilizado y deudas por efectos, por su módulo
    raise exception 'Account % is registered from its own module (payments, transfers or taxes)', v_acc.account_no;
  end if;
  if coalesce(p_withholding_pct, 0) < 0 or coalesce(p_withholding_pct, 0) >= 100 then raise exception 'Invalid withholding percentage'; end if;
  if l.amount < 0 and coalesce(p_withholding_pct, 0) > 0 then raise exception 'A withholding only applies to income'; end if;
  select id into v_fy from erp.fiscal_years where company_id = s.company_id and l.booking_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', l.booking_date; end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), l.concept), 250);
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (s.company_id, v_fy, l.booking_date, v_desc) returning id into v_entry;
  if l.amount < 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
      (v_entry, s.company_id, 1, v_acc.id, -l.amount, 0),
      (v_entry, s.company_id, 2, s.gl_account_id, 0, -l.amount);
  else
    -- intereses con retención: el banco paga el neto; el bruto va al ingreso y la retención, a la 473
    v_gross := round(l.amount / (1 - coalesce(p_withholding_pct, 0) / 100), 2);
    v_wh := v_gross - l.amount;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
      (v_entry, s.company_id, 1, s.gl_account_id, l.amount, 0);
    if v_wh > 0 then
      select * into v_ret from erp.gl_accounts where company_id = s.company_id and account_no like '473%' and account_type = 'posting'
      order by account_no limit 1;
      if not found then
        perform erp.create_posting_account(s.company_id, rpad('473', length(v_acc.account_no), '0'), 'Hacienda Pública, retenciones y pagos a cuenta');
        select * into v_ret from erp.gl_accounts where company_id = s.company_id and account_no = rpad('473', length(v_acc.account_no), '0');
      end if;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
        (v_entry, s.company_id, 2, v_ret.id, v_wh, 0);
    end if;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit) values
      (v_entry, s.company_id, 3, v_acc.id, 0, v_gross);
  end if;
  v_no := erp.post_entry(v_entry);

  insert into erp.bank_matches (company_id, statement_id, auto, entry_id) values (s.company_id, s.id, false, v_entry) returning id into v_m;
  update erp.bank_statement_lines set match_id = v_m where id = l.id;
  insert into erp.bank_match_ledger (match_id, journal_line_id, company_id)
  select v_m, jl.id, s.company_id from erp.journal_lines jl where jl.entry_id = v_entry and jl.gl_account_id = s.gl_account_id;
  return v_no;
end $function$
;
