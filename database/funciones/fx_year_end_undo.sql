-- =====================================================================
-- erp.fx_year_end_undo · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_year_end_undo(p_company uuid, p_date date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_fy erp.fiscal_years;
  e    uuid;
  v_n  int := 0;
  v_inv uuid[];
begin
  if not erp.can_write(p_company) then raise exception 'No permission to post in this company'; end if;
  if not exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date) then
    raise exception 'There is no year-end revaluation at %', p_date;
  end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if v_fy.status = 'closed' then raise exception 'The fiscal year % is closed', v_fy.year; end if;
  if exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date > p_date) then
    raise exception 'There is a later year-end revaluation: undo it first';
  end if;
  if exists (select 1 from erp.invoice_fx_revaluations x join erp.payment_applications a on a.invoice_id = x.invoice_id
             join erp.payments pm on pm.id = a.payment_id
             where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date and pm.payment_date >= p_date
               and pm.cancel_entry_id is null and a.unapplied_on is null and pm.created_at > x.created_at) then
    raise exception 'There are payments in a foreign currency after the revaluation: cancel them first';
  end if;
  perform set_config('erp.fx_engine', 'on', true);
  select array_agg(x.invoice_id) into v_inv from erp.invoice_fx_revaluations x where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date;
  for e in select distinct x.entry_id from erp.invoice_fx_revaluations x
           where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date and x.entry_id is not null loop
    perform erp.reverse_entry(e, p_date, 'Diferencias de cambio deshechas');
    v_n := v_n + 1;
  end loop;
  update erp.invoices i set book_fx_rate = x.old_rate
  from erp.invoice_fx_revaluations x where x.invoice_id = i.id and x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date;
  delete from erp.invoice_fx_revaluations x where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date;
  perform erp.fx_credit_redo(v_inv, p_date);   -- 0167
  perform set_config('erp.fx_engine', 'off', true);
  return v_n;
end $function$
;
