-- =====================================================================
-- erp.invoice_fx_history · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency   →   la vigente es la de 0130_foreign_currency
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
    select r.revaluation_date, 'revaluation', r.new_rate, r.pending_fc, r.new_eur,
           erp.fx_difference(i.invoice_type, r.old_eur, r.new_eur), j.entry_no
    from erp.invoice_fx_revaluations r join erp.invoices i on i.id = r.invoice_id
    left join erp.journal_entries j on j.id = r.entry_id
    where r.invoice_id = p_invoice
  ) h
  where erp.can_read((select company_id from erp.invoices where id = p_invoice))
  order by 1, case h.kind when 'invoice' then 0 when 'revaluation' then 2 else 1 end;
$function$
;
