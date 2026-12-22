-- =====================================================================
-- erp.related_party_summary · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.related_party_summary(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select case when erp.can_read(p_company) then coalesce(jsonb_agg(jsonb_build_object('partner_id', x.partner_id, 'name', x.name, 'relation', x.relation, 'price', x.price,
           'fair_value', x.fair, 'difference', x.dif, 'over_threshold', x.volume > 250000, 'threshold', 250000, 'operations', x.ops) order by x.name), '[]') end
  from (select o.partner_id, b.name, max(r.relation) as relation, sum(o.price) as price, sum(o.fair_value) as fair, sum(o.difference) as dif, abs(sum(o.fair_value)) as volume,
               jsonb_agg(jsonb_build_object('invoice_id', i.id, 'invoice_no', i.invoice_no, 'external_no', i.external_document_no, 'type', i.invoice_type, 'date', i.invoice_date,
                 'description', i.description, 'price', o.price, 'fair_value', o.fair_value, 'difference', o.difference, 'effect', o.effect) order by i.invoice_date, i.invoice_no) as ops
        from erp.related_party_operations o join erp.invoices i on i.id = o.invoice_id join erp.fiscal_years y on y.id = i.fiscal_year_id
        join erp.business_partners b on b.id = o.partner_id left join erp.related_parties r on r.company_id = o.company_id and r.partner_id = o.partner_id
        where o.company_id = p_company and y.year = p_year group by o.partner_id, b.name) x;
$function$
;
