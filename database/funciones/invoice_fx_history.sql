-- =====================================================================
-- erp.invoice_fx_history · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.invoice_fx_history(p_invoice uuid)
 RETURNS TABLE(event_date date, kind text, rate numeric, amount_fc numeric, amount_eur numeric, difference numeric, entry_no integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select * from (
    select i.posting_date as event_date, 'invoice'::text as kind, i.fx_rate as rate, i.total_amount_fc as amount_fc,
           i.total_amount as amount_eur, 0::numeric as difference, j.entry_no
    from erp.invoices i join erp.journal_entries j on j.id = i.entry_id
    where i.id = p_invoice and i.currency_code <> 'EUR'
    union all
    select pm.payment_date, case when pm.cancel_entry_id is not null or a.unapplied_on is not null then 'cancelled_payment' else pm.payment_type end,
           pm.fx_rate, a.amount_fc, a.amount, a.fx_difference, j.entry_no
    from erp.payment_applications a join erp.payments pm on pm.id = a.payment_id join erp.journal_entries j on j.id = pm.entry_id
    join erp.invoices i on i.id = a.invoice_id
    where a.invoice_id = p_invoice and i.currency_code <> 'EUR'
    union all
    select r.revaluation_date, case when r.credit_memo_id is not null then 'credit_memo' else 'revaluation' end, case when r.credit_memo_id is null then r.new_rate else i.fx_rate end, case when r.credit_memo_id is null then r.pending_fc else (select c.total_amount_fc from erp.invoices c where c.id = r.credit_memo_id) end, case when r.credit_memo_id is null then r.new_eur else (select c.total_amount from erp.invoices c where c.id = r.credit_memo_id) end,
           erp.fx_difference(i.invoice_type, r.old_eur, r.new_eur), j.entry_no
    from erp.invoice_fx_revaluations r join erp.invoices i on i.id = r.invoice_id
    left join erp.journal_entries j on j.id = r.entry_id
    where r.invoice_id = p_invoice
    union all   -- 0167: los abonos sin diferencia de cambio
    select c.posting_date, 'credit_memo', c.fx_rate, c.total_amount_fc, c.total_amount, 0, j.entry_no
    from erp.invoices c join erp.journal_entries j on j.id = c.entry_id
    where c.corrected_invoice_id = p_invoice and c.currency_code <> 'EUR' and not exists (select 1 from erp.invoice_fx_revaluations r where r.credit_memo_id = c.id)
  ) h
  where erp.can_read((select company_id from erp.invoices where id = p_invoice))
  order by 1, case h.kind when 'invoice' then 0 when 'revaluation' then 2 when 'credit_memo' then 1 else 1 end;
$function$
;
