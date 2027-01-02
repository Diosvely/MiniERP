-- =====================================================================
-- erp.fx_credit_difference · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_credit_difference(p_invoice uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m erp.invoices; i erp.invoices; o record; v_acc uuid; v_fc numeric; v_eur numeric; fc0 numeric; eur0 numeric; v_book numeric; v_d numeric; v_gain boolean; v_entry uuid;
begin
  if coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then raise exception 'Only the invoice engine posts this difference'; end if;
  select * into m from erp.invoices where id = p_invoice;
  if m.id is null or not erp.can_write(m.company_id) or m.currency_code = 'EUR' or m.corrected_invoice_id is null
     or exists (select 1 from erp.invoice_fx_revaluations r where r.credit_memo_id = m.id) then return; end if;
  select * into i from erp.invoices where id = m.corrected_invoice_id;
  if exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = i.id and r.credit_memo_id is null and r.revaluation_date > m.posting_date) then
    raise exception 'Invoice % was revalued at year end after %: date the credit memo later or undo the revaluation', i.invoice_no, m.posting_date;
  end if;
  select * into o from erp.fx_open_items(m.company_id, '9999-12-31') f where f.invoice_id = i.id;
  v_fc := -m.total_amount_fc; v_eur := -m.total_amount;                 -- lo que baja el abono, en divisa y en euros
  fc0 := o.pending_fc + v_fc; eur0 := o.pending_eur + v_eur;            -- lo que había antes
  if fc0 <= 0 or v_fc <= 0 then return; end if;                         -- ya estaba pagada: es dinero por devolver, al tipo de la factura
  v_book := case when v_fc <= fc0 then erp.fx_book_part(eur0, fc0, v_fc) else eur0 + round(v_eur * (v_fc - fc0) / v_fc, 2) end;
  v_d := v_eur - v_book;                                                -- lo que el abono quitó de más (o de menos)
  if v_d = 0 then return; end if;
  v_gain := erp.fx_difference(i.invoice_type, o.pending_eur, o.pending_eur + v_d) > 0;
  select gl_account_id into v_acc from erp.business_partners where id = i.partner_id;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (m.company_id, m.fiscal_year_id, m.posting_date, 'Diferencia de cambio del abono ' || coalesce(m.external_document_no, m.invoice_no), 'FX-' || m.currency_code) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
    (v_entry, m.company_id, 1, v_acc, case when (i.invoice_type = 'sale') = (v_d > 0) then abs(v_d) else 0 end,
     case when (i.invoice_type = 'sale') = (v_d > 0) then 0 else abs(v_d) end, i.partner_id, coalesce(i.external_document_no, i.invoice_no)),
    (v_entry, m.company_id, 2, case when v_gain then erp.adjust_account(m.company_id, '768', 'Diferencias positivas de cambio')
                                    else erp.adjust_account(m.company_id, '668', 'Diferencias negativas de cambio') end,
     case when v_gain then 0 else abs(v_d) end, case when v_gain then abs(v_d) else 0 end, null, 'Diferencia de cambio');
  perform set_config('erp.fx_engine', 'on', true);
  insert into erp.invoice_fx_revaluations (company_id, invoice_id, revaluation_date, currency_code, pending_fc, old_rate, new_rate, old_eur, new_eur, amount, entry_id, credit_memo_id)
  values (m.company_id, i.id, m.posting_date, m.currency_code, o.pending_fc, o.book_fx_rate, o.book_fx_rate, o.pending_eur, o.pending_eur + v_d, v_d, v_entry, m.id);
  perform erp.post_entry(v_entry);
  perform set_config('erp.fx_engine', 'off', true);
end $function$
;
