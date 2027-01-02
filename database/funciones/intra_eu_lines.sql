-- =====================================================================
-- erp.intra_eu_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0052_forms_347_349 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.intra_eu_lines(p_company uuid)
 RETURNS TABLE(invoice_id uuid, corrected_invoice_id uuid, posting_date date, partner_id uuid, op_key text, amount numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with l as (
    select i.id, i.corrected_invoice_id, i.partner_id, i.invoice_type, i.operation_date, i.invoice_date, i.posting_date, l.amount * l.sign as amt,
           coalesce(erp.eu_nature(i.invoice_type, g.account_no, coalesce(i.advance_for, a.advance_for)), erp.eu_nature_of(i.id, l.tax_code)) as nature
    from erp.invoice_lines l
    join erp.invoices i on i.id = l.invoice_id
    join erp.gl_accounts g on g.id = l.gl_account_id
    left join erp.invoices a on a.id = l.advance_invoice_id
    where i.company_id = p_company and l.company_id = p_company
      and l.tax_code in (select c.code from erp.tax_codes c where c.rate_category = case i.invoice_type when 'sale' then 'intra_eu' else 'intra_eu_acquisition' end)
      and coalesce(a.advance_for, i.advance_for, '') <> 'goods')
  select l.id, l.corrected_invoice_id,
         case when l.invoice_type = 'sale' and l.nature = 'goods' then erp.eu_supply_date(l.operation_date, l.invoice_date, l.posting_date) else l.posting_date end,
         l.partner_id, case l.invoice_type when 'sale' then case l.nature when 'services' then 'S' else 'E' end else case l.nature when 'services' then 'I' else 'A' end end,
         sum(l.amt)
  from l group by 1, 2, 3, 4, 5;
$function$
;
