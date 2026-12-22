-- =====================================================================
-- erp.outlays_list · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.outlays_list(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if not erp.can_read(p_company) then return null; end if;
  return jsonb_build_object(
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'partner_id', o.partner_id, 'customer', b.name, 'date', o.outlay_date, 'amount', o.amount, 'description', o.description,
        'document_no', o.document_no, 'entry_no', e.entry_no, 'billed', coalesce(x.amount, 0), 'pending', o.amount - coalesce(x.amount, 0), 'invoices', x.invoices) order by o.outlay_date desc, o.created_at desc), '[]'::jsonb)
      from erp.outlays o join erp.business_partners b on b.id = o.partner_id join erp.journal_entries e on e.id = o.entry_id
      left join lateral (select sum(y.amount) as amount, string_agg(i.invoice_no, ', ' order by i.invoice_no) as invoices from erp.outlay_bills y join erp.invoices i on i.id = y.invoice_id where y.outlay_id = o.id) x on true
      where o.company_id = p_company),
    'pending', (select coalesce(sum(o.amount - coalesce((select sum(y.amount) from erp.outlay_bills y where y.outlay_id = o.id), 0)), 0) from erp.outlays o where o.company_id = p_company));
end $function$
;
