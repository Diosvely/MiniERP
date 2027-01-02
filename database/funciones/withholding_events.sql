-- =====================================================================
-- erp.withholding_events · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.withholding_events(p_company uuid)
 RETURNS TABLE(side text, form text, withholding_code text, kind text, rate_pct numeric, source text, doc_id uuid, doc_no text, entry_id uuid, doc_date date, posting_date date, recipient_id uuid, recipient_key text, tax_id text, recipient text, basis text, event_date date, base numeric, amount numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with docs as (
    select i.*, w.kind as w_kind, w.form as w_form, w.rate_pct as w_rate, bp.name as p_name, bp.vat_registration_no as p_nif,
           case when i.document_kind = 'credit_memo' then 'document'                                  -- abono sin factura de origen: no hay pago que seguir
                when w.kind = 'rent' and bp.legal_form is distinct from 'individual' then 'accrual' else 'payment' end as basis
    from erp.invoices i
    join erp.business_partners bp on bp.id = i.partner_id
    join erp.withholding_codes w on w.code = coalesce(i.withholding_code, (select min(c.withholding_code) from erp.invoices c where c.corrected_invoice_id = i.id))
    where i.company_id = p_company and i.invoice_type = 'purchase' and not (i.document_kind = 'credit_memo' and i.corrected_invoice_id is not null)
      and (i.withholding_amount <> 0 or exists (select 1 from erp.invoices c where c.corrected_invoice_id = i.id and c.withholding_amount <> 0))),
  moves as (   -- lo que cambia en cada fecha: pagado, a pagar, retenido y base
    select d.id, d.invoice_date as d, 0::numeric as paid, 0::numeric as due, 0::numeric as wh, 0::numeric as wb from docs d where d.basis <> 'payment'
    union all
    select d.id, c.invoice_date, 0, c.total_amount - c.withholding_amount - c.retention_amount, c.withholding_amount, coalesce(c.withholding_base, 0)
    from docs d join erp.invoices c on c.corrected_invoice_id = d.id
    union all
    select d.id, coalesce(b.paid_on, p.payment_date), a.amount, 0, 0, 0
    from docs d join erp.payment_applications a on a.invoice_id = d.id and a.unapplied_on is null
    join erp.payments p on p.id = a.payment_id and p.cancel_entry_id is null
    left join lateral (select x.status, (select max(v.event_date) from erp.bill_events v where v.bill_id = x.id and v.event = 'pay' and v.undone_on is null) as paid_on
                       from erp.bills x where x.payment_id = p.id and x.status <> 'cancelled' limit 1) b on true
    where b.status is null or b.paid_on is not null),
  days as (select m.id, m.d, sum(m.paid) as paid, sum(m.due) as due, sum(m.wh) as wh, sum(m.wb) as wb from moves m group by 1, 2),
  cum as (
    select y.id, y.d, sum(y.paid) over w as paid, sum(y.wh) over w + d.withholding_amount as wh, sum(y.wb) over w + coalesce(d.withholding_base, 0) as wb,
           sum(y.due) over w + d.total_amount - d.withholding_amount - d.retention_amount + d.outlay_amount
             + coalesce((select sum(r.amount) from erp.invoice_fx_revaluations r where r.invoice_id = d.id), 0) as due,
           d.basis <> 'payment' and y.d >= d.invoice_date as accrued
    from days y join docs d on d.id = y.id window w as (partition by y.id order by y.d)),
  part as (select c.id, c.d, c.wh, c.wb, case when c.accrued or c.due <= 0 then 1 else greatest(0, least(1, c.paid / c.due)) end as f from cum c),
  ev as (select p.id, p.d, round(p.wb * p.f, 2) - lag(round(p.wb * p.f, 2), 1, 0) over (partition by p.id order by p.d) as b,
                round(p.wh * p.f, 2) - lag(round(p.wh * p.f, 2), 1, 0) over (partition by p.id order by p.d) as a from part p)
  select 'withheld', d.w_form, coalesce(d.withholding_code, (select min(c.withholding_code) from erp.invoices c where c.corrected_invoice_id = d.id)), d.w_kind, d.w_rate, 'invoice', d.id,
         coalesce(d.external_document_no, d.invoice_no), d.entry_id, d.invoice_date, d.posting_date,
         d.partner_id, coalesce(erp.tax_id_key(d.p_nif), d.partner_id::text), d.p_nif, d.p_name, d.basis, ev.d, ev.b, ev.a
  from ev join docs d on d.id = ev.id where ev.b <> 0 or ev.a <> 0
  union all
  -- la nómina: cuando se paga el líquido (si no hay líquido que pagar, en su fecha)
  select 'withheld', '111', 'payroll', 'payroll', null, 'payroll', pr.id, to_char(pr.period, 'MM/YYYY'), pr.entry_id, pr.period, je.posting_date,
         e.id, e.id::text, null, e.name, 'payment', coalesce(ne.posting_date, je.posting_date), coalesce(s.irpf_base, s.salary + s.extra_paid), s.irpf
  from erp.payroll_runs pr
  join erp.journal_entries je on je.id = pr.entry_id
  join erp.payslips s on s.run_id = pr.id
  join erp.employees e on e.id = s.employee_id
  left join erp.journal_entries ne on ne.id = pr.net_payment_entry_id
  where pr.company_id = p_company and pr.status = 'posted'
    and (ne.id is not null or (select sum(x.net) from erp.payslips x where x.run_id = pr.id) = 0)
  union all
  -- las soportadas: nos las retiene el cliente. Son un pago a cuenta y siguen la fecha de la factura
  select 'suffered', null, i.withholding_code, w.kind, w.rate_pct, 'invoice', i.id, i.invoice_no, i.entry_id, i.invoice_date, i.posting_date,
         i.partner_id, coalesce(erp.tax_id_key(bp.vat_registration_no), i.partner_id::text), bp.vat_registration_no, bp.name, 'document', i.posting_date, i.withholding_base, i.withholding_amount
  from erp.invoices i join erp.withholding_codes w on w.code = i.withholding_code join erp.business_partners bp on bp.id = i.partner_id
  where i.company_id = p_company and i.invoice_type = 'sale' and i.withholding_amount <> 0;
$function$
;
