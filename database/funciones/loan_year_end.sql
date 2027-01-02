-- =====================================================================
-- erp.loan_year_end · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0062_loans 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.loan_year_end(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare pv jsonb; x jsonb; a record; l erp.loans; v_entry uuid; v_amt numeric; v_posted int := 0;
begin
  perform erp.loan_check(p_company, p_date);
  pv := erp.loan_year_end_preview(p_company, p_date);
  for x in select * from jsonb_array_elements(pv->'loans') loop
    select * into l from erp.loans where id = (x->>'loan_id')::uuid;
    continue when (x->>'accrual')::numeric = 0 and (x->>'reclassification')::numeric = 0;   -- 0167: nada que apuntar
    if exists (select 1 from erp.loan_events where loan_id = l.id and status = 'posted' and event_date > p_date) then
      raise exception '% has postings after %', l.code, p_date;
    end if;
    -- 0167: un asiento por cuota. La vencida sin pagar devenga sus intereses enteros, sin inventar un pago
    for a in select * from jsonb_to_recordset(x->'accruals') as q(n int, due_date date, overdue boolean, amount numeric) where q.amount > 0 order by q.n loop
      v_amt := a.amount;
      v_entry := erp.equity_entry(p_company, p_date, case when a.overdue then 'Intereses de la cuota ' || a.n || ', vencida sin pagar · ' else 'Intereses devengados y no vencidos · ' end || l.description, l.code,
                   jsonb_build_array(erp.equity_line(l.interest_account_id, v_amt, 0), erp.equity_line(l.accrued_account_id, 0, v_amt)));
      insert into erp.loan_events (loan_id, company_id, kind, event_date, n, amount, entry_id)
      values (l.id, p_company, 'accrual', p_date, a.n, v_amt, v_entry);
      v_posted := v_posted + 1;
    end loop;
    v_amt := (x->>'reclassification')::numeric;
    if v_amt <> 0 then
      v_entry := erp.equity_entry(p_company, p_date, 'Reclasificación a corto plazo · ' || l.description, l.code,
                   case when v_amt > 0 then jsonb_build_array(erp.equity_line(l.long_account_id, v_amt, 0), erp.equity_line(l.short_account_id, 0, v_amt))
                        else jsonb_build_array(erp.equity_line(l.short_account_id, -v_amt, 0), erp.equity_line(l.long_account_id, 0, -v_amt)) end);
      insert into erp.loan_events (loan_id, company_id, kind, event_date, amount, entry_id)
      values (l.id, p_company, 'reclassification', p_date, v_amt, v_entry);
      v_posted := v_posted + 1;
    end if;
  end loop;
  return pv || jsonb_build_object('entries', v_posted);
end $function$
;
