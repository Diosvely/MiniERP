-- =====================================================================
-- erp.reconciliation_report · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.reconciliation_report(p_statement uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare s erp.bank_statements; v_books numeric; v_bank_open numeric; v_bank_in numeric; v_bank_out numeric;
        v_led_in numeric; v_led_out numeric; v_prev numeric; v_n_bank int; v_n_led int; v_adj numeric;
begin
  select * into s from erp.bank_statements where id = p_statement;
  if not found or not erp.can_read(s.company_id) then raise exception 'Bank statement not found (or no permission)'; end if;
  v_books := erp.cash_balance(s.gl_account_id, s.period_to);
  select coalesce(sum(amount) filter (where amount > 0), 0), coalesce(sum(amount) filter (where amount < 0), 0), count(*)
    into v_bank_in, v_bank_out, v_n_bank
  from erp.bank_statement_lines where statement_id = s.id and match_id is null;
  select coalesce(sum(amount) filter (where amount > 0), 0), coalesce(sum(amount) filter (where amount < 0), 0), count(*)
    into v_led_in, v_led_out, v_n_led
  from erp.statement_ledger(s.id) where match_id is null;
  v_prev := (select x.closing_balance from erp.bank_statements x where x.gl_account_id = s.gl_account_id and x.period_to < s.period_from
             order by x.period_to desc limit 1);
  v_adj := s.closing_balance - v_bank_in - v_bank_out + v_led_in + v_led_out;
  return jsonb_build_object(
    'bank_closing', s.closing_balance, 'bank_opening', s.opening_balance, 'previous_closing', v_prev,
    'opening_ok', v_prev is null or v_prev = s.opening_balance,
    'ledger_in_pending', v_led_in, 'ledger_out_pending', v_led_out,
    'bank_in_pending', v_bank_in, 'bank_out_pending', v_bank_out,
    'bank_unmatched', v_n_bank, 'ledger_unmatched', v_n_led,
    'adjusted', v_adj, 'books', v_books, 'difference', v_books - v_adj,
    'balanced', abs(v_books - v_adj) < 0.005,
    'can_close', abs(v_books - v_adj) < 0.005 and v_n_bank = 0 and s.status = 'open',
    'status', s.status, 'hidden_differences', s.hidden_differences);
end $function$
;
