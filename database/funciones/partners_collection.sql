-- =====================================================================
-- erp.partners_collection · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.partners_collection(p_company uuid, p_partners uuid[], p_date date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with w as (select (date_trunc('month', p_date) - interval '2 months')::date as f),
  o as (select coalesce(sum(i.pending) filter (where i.pending > 0), 0) as pending from erp.open_items(p_company, p_date) i where i.invoice_type = 'sale' and i.partner_id = any (p_partners)),
  s as (select coalesce(sum(i.total_amount), 0) as invoiced from erp.invoices i, w where i.company_id = p_company and i.invoice_type = 'sale' and i.document_kind in ('invoice', 'credit_memo') and i.partner_id = any (p_partners) and i.posting_date between w.f and p_date)
  select jsonb_build_object('from', w.f, 'days', p_date - w.f + 1, 'pending', o.pending, 'invoiced', s.invoiced, 'dso', erp.collection_days(o.pending, s.invoiced, p_date - w.f + 1)) from w, o, s;
$function$
;
