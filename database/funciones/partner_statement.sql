-- =====================================================================
-- erp.partner_statement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card 0160_refunds_and_locks   →   la vigente es la de 0160_refunds_and_locks
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.partner_statement(p_company uuid, p_partner uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.business_partners; d date := coalesce(p_date, current_date); v_type text; v_sign int; v_lines jsonb; v_open jsonb; v_total numeric; a record;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select * into b from erp.business_partners x where x.id = p_partner and x.company_id = p_company;
  if b.id is null then raise exception 'Choose the customer of the statement'; end if;
  v_type := case when b.partner_type in ('vendor', 'creditor') then 'purchase' else 'sale' end; v_sign := case v_type when 'sale' then 1 else -1 end;
  with o as (select * from erp.open_items(p_company, d) i where i.partner_id = p_partner),
  m as (
    select o.posting_date as at, 1 as ord, o.invoice_no as ref, 'invoice' as kind, o.external_document_no as ext, o.due_date as due, o.amount_due as up, 0::numeric as down from o
    union all
    select i.posting_date, 2, i.invoice_no, 'credit', i.external_document_no, null, 0, -(i.total_amount - i.withholding_amount - i.retention_amount) from erp.invoices i
    where i.company_id = p_company and i.partner_id = p_partner and i.document_kind = 'credit_memo' and i.corrected_invoice_id is not null and i.posting_date <= d
    union all
    -- cada cobro con las facturas que paga: el parcial se reconoce porque su factura sigue abierta
    select p.payment_date, 3, string_agg(i.invoice_no, ', ' order by i.invoice_no), case when sum(ap.amount) < 0 then 'refund' else 'payment' end, null, null, greatest(-sum(ap.amount), 0), greatest(sum(ap.amount), 0)
    from erp.payments p join erp.payment_applications ap on ap.payment_id = p.id join erp.invoices i on i.id = ap.invoice_id
    where p.company_id = p_company and p.partner_id = p_partner and p.payment_date <= d and (ap.unapplied_on is null or ap.unapplied_on > d)
      and (p.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = p.cancel_entry_id) > d)
    group by p.id, p.payment_date),
  z as (select m.*, sum(m.up - m.down) over (order by m.at, m.ord, m.ref rows unbounded preceding) as balance from m)
  select (select jsonb_agg(jsonb_build_object('date', z.at, 'kind', z.kind, 'ref', z.ref, 'external', z.ext, 'due_date', z.due, 'charge', z.up, 'payment', z.down, 'balance', z.balance) order by z.at, z.ord, z.ref) from z),
         (select coalesce(sum(z.up - z.down), 0) from z),
         (select jsonb_agg(jsonb_build_object('invoice_no', coalesce(o.external_document_no, o.invoice_no), 'invoice_date', o.invoice_date, 'due_date', o.due_date, 'amount', o.amount_due + o.credited, 'paid', o.paid, 'pending', o.pending, 'days_overdue', coalesce(o.days_overdue, 0)) order by o.due_date, o.invoice_no) from o where o.pending <> 0)
    into v_lines, v_total, v_open;
  select * into a from erp.aging(p_company, v_type, d) g where g.partner_id = p_partner;
  return jsonb_build_object('partner_id', b.id, 'partner', b.name, 'type', v_type, 'date', d, 'payment_days', b.payment_days, 'lines', coalesce(v_lines, '[]'), 'open', coalesce(v_open, '[]'), 'balance', v_total,
    'aging', jsonb_build_object('not_due', coalesce(a.not_due, 0), 'd1_30', coalesce(a.d1_30, 0), 'd31_60', coalesce(a.d31_60, 0), 'd61_90', coalesce(a.d61_90, 0), 'd90_plus', coalesce(a.d90_plus, 0)),
    'overdue', coalesce(a.total - a.not_due, 0), 'account_balance', coalesce(a.account_balance, 0),
    'collection', case when v_type = 'sale' then erp.partners_collection(p_company, array[b.id], d) end);
end $function$
;
