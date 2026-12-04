-- =====================================================================
-- erp.auto_match · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0105_bank_reconciliation   →   la vigente es la de 0105_bank_reconciliation
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.auto_match(p_statement uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare s erp.bank_statements; r record; v_n int := 0;
begin
  s := erp.open_statement(p_statement);
  for r in
    with b as (select id, booking_date, amount from erp.bank_statement_lines where statement_id = s.id and match_id is null),
    k as (select journal_line_id, posting_date, amount from erp.statement_ledger(s.id) where match_id is null),
    c as (select b.id as bl, k.journal_line_id as jl from b join k on k.amount = b.amount and abs(k.posting_date - b.booking_date) <= 3)
    select c.bl, c.jl from c
    where (select count(*) from c c2 where c2.bl = c.bl) = 1 and (select count(*) from c c3 where c3.jl = c.jl) = 1
  loop
    perform erp.match_lines(s.id, array[r.bl], array[r.jl], true);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$
;
