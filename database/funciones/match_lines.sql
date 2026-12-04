-- =====================================================================
-- erp.match_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.match_lines(p_statement uuid, p_lines uuid[], p_journal_lines uuid[], p_auto boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare s erp.bank_statements; v_id uuid; v_bank numeric; v_books numeric; v_n int;
begin
  s := erp.open_statement(p_statement);
  -- Una línea del extracto con uno o varios apuntes; o, sin extracto, apuntes que se anulan entre sí (un cobro mal
  -- apuntado y su contraasiento: el banco nunca los vio)
  if coalesce(array_length(p_journal_lines, 1), 0) = 0
     or (coalesce(array_length(p_lines, 1), 0) = 0 and array_length(p_journal_lines, 1) < 2) then
    raise exception 'Choose at least one statement line and one ledger line';
  end if;
  p_lines := coalesce(p_lines, '{}');
  select count(*), coalesce(sum(amount), 0) into v_n, v_bank from erp.bank_statement_lines
  where statement_id = s.id and id = any (p_lines) and match_id is null;
  if v_n <> coalesce(array_length(p_lines, 1), 0) then raise exception 'Some statement lines are already matched or are not in this statement'; end if;
  select count(*), coalesce(sum(l.amount), 0) into v_n, v_books from erp.statement_ledger(s.id) l
  where l.journal_line_id = any (p_journal_lines) and l.match_id is null;
  if v_n <> array_length(p_journal_lines, 1) then raise exception 'Some ledger lines are already matched or are not in this reconciliation'; end if;
  if v_bank <> v_books then
    raise exception 'The amounts do not match: bank % and books %', v_bank, v_books;
  end if;
  insert into erp.bank_matches (company_id, statement_id, auto) values (s.company_id, s.id, p_auto) returning id into v_id;
  update erp.bank_statement_lines set match_id = v_id where id = any (p_lines);
  insert into erp.bank_match_ledger (match_id, journal_line_id, company_id)
  select v_id, x, s.company_id from unnest(p_journal_lines) x;
  return v_id;
end $function$
;
