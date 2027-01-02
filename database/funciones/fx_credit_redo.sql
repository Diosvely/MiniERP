-- =====================================================================
-- erp.fx_credit_redo · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_credit_redo(p_invoices uuid[], p_date date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare x record;
begin
  if coalesce(current_setting('erp.fx_engine', true), '') <> 'on' then raise exception 'Only the year-end revaluation does this'; end if;
  for x in select r.id, r.entry_id, r.revaluation_date from erp.invoice_fx_revaluations r where r.invoice_id = any (p_invoices) and r.credit_memo_id is not null and r.revaluation_date > p_date loop
    perform erp.reverse_entry(x.entry_id, x.revaluation_date, 'Diferencia de cambio del abono, recalculada');
    delete from erp.invoice_fx_revaluations r where r.id = x.id;
  end loop;
  perform set_config('erp.invoice_engine', 'on', true);
  for x in select m.id from erp.invoices m where m.corrected_invoice_id = any (p_invoices) and m.posting_date > p_date order by m.posting_date, m.created_at loop
    perform erp.fx_credit_difference(x.id);
  end loop;
  perform set_config('erp.invoice_engine', 'off', true);
  perform set_config('erp.fx_engine', 'on', true);
end $function$
;
