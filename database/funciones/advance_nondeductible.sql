-- =====================================================================
-- erp.advance_nondeductible · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0162_pro_rata_cost 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.advance_nondeductible(p_invoice uuid, p_code text, p_amount numeric)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with a as (select t.tax_base + coalesce((select sum(x.advance_adjustment) from erp.payment_applications x where x.invoice_id = i.id and x.unapplied_on is null), 0) as base,   -- 0167
                     t.tax_amount + coalesce(t.surcharge_amount, 0) - coalesce(t.deductible_amount, 0) as nd
             from erp.invoice_tax_lines t join erp.invoices i on i.id = t.invoice_id and i.invoice_type = 'purchase' where t.invoice_id = p_invoice and t.tax_code = p_code),
  k as (select coalesce(sum(-t.tax_base), 0) as base, coalesce(-sum(t.tax_amount + coalesce(t.surcharge_amount, 0) - coalesce(t.deductible_amount, 0)), 0) as nd
        from erp.invoice_tax_lines t join erp.invoices c on c.id = t.invoice_id where c.corrected_invoice_id = p_invoice and c.document_kind = 'credit_memo' and t.tax_code = p_code),
  d as (select coalesce(-sum(l.sign * l.amount), 0) as used from erp.invoice_lines l where l.advance_invoice_id = p_invoice and l.tax_code = p_code)
  select coalesce((select case when d.used + p_amount + k.base >= a.base - 0.005 then a.nd - k.nd else round(a.nd * (d.used + p_amount) / a.base, 2) end
                        - case when d.used + k.base >= a.base - 0.005 then a.nd - k.nd else round(a.nd * d.used / a.base, 2) end
                   from a, k, d where a.nd <> 0 and a.base > 0), 0);
$function$
;
