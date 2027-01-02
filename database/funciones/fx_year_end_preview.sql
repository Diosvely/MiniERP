-- =====================================================================
-- erp.fx_year_end_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_year_end_preview(p_company uuid, p_date date, p_rates jsonb DEFAULT '{}'::jsonb)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_name text, currency_code text, pending_fc numeric, book_rate numeric, book_eur numeric, new_rate numeric, new_eur numeric, difference numeric, done boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select o.invoice_id, o.invoice_type, o.invoice_no, o.external_document_no, o.partner_name, o.currency_code, o.pending_fc,
         case when r.id is not null then r.old_rate else o.book_fx_rate end,
         case when r.id is not null then r.old_eur else o.pending_eur end,
         coalesce(r.new_rate, q.rate),
         coalesce(r.new_eur, case when o.pending_fc = 0 then 0 else erp.fx_to_eur(o.pending_fc, q.rate) end),
         case when r.id is not null then erp.fx_difference(o.invoice_type, r.old_eur, r.new_eur)
              else erp.fx_difference(o.invoice_type, o.pending_eur, case when o.pending_fc = 0 then 0 else erp.fx_to_eur(o.pending_fc, q.rate) end) end,
         r.id is not null
  from erp.fx_year_end_items(p_company, p_date) o   -- 0167
  left join erp.invoice_fx_revaluations r on r.invoice_id = o.invoice_id and r.revaluation_date = p_date and r.credit_memo_id is null
  cross join lateral (select nullif(nullif(btrim(coalesce(p_rates, '{}'::jsonb)->>o.currency_code), ''), '0')::numeric as rate) q
  where erp.can_read(p_company)
  order by o.currency_code, o.invoice_type desc, o.invoice_date, o.invoice_no;
$function$
;
