-- =====================================================================
-- erp.withholding_waiting · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.withholding_waiting(p_company uuid, p_date date)
 RETURNS TABLE(form text, source text, doc_id uuid, doc_no text, entry_id uuid, recipient text, posting_date date, due_date date, base numeric, amount numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with ev as (select x.doc_id, sum(x.base) as b, sum(x.amount) as a from erp.withholding_events(p_company) x
              where x.side = 'withheld' and x.event_date <= p_date group by 1),
  d as (
    select w.form, 'invoice' as source, i.id, coalesce(i.external_document_no, i.invoice_no) as no, i.entry_id, bp.name, i.posting_date, coalesce(i.due_date, i.invoice_date) as due,
           coalesce(i.withholding_base, 0) + coalesce(c.b, 0) as b, i.withholding_amount + coalesce(c.a, 0) as a
    from erp.invoices i join erp.withholding_codes w on w.code = i.withholding_code join erp.business_partners bp on bp.id = i.partner_id
    left join lateral (select sum(z.withholding_base) as b, sum(z.withholding_amount) as a from erp.invoices z where z.corrected_invoice_id = i.id and z.posting_date <= p_date) c on true
    where i.company_id = p_company and i.invoice_type = 'purchase' and i.document_kind = 'invoice' and i.withholding_amount <> 0 and i.posting_date <= p_date
    union all
    select '111', 'payroll', pr.id, to_char(pr.period, 'MM/YYYY'), pr.entry_id, null, je.posting_date, pr.period,
           (select sum(coalesce(s.irpf_base, s.salary + s.extra_paid)) from erp.payslips s where s.run_id = pr.id), (select sum(s.irpf) from erp.payslips s where s.run_id = pr.id)
    from erp.payroll_runs pr join erp.journal_entries je on je.id = pr.entry_id
    where pr.company_id = p_company and pr.status = 'posted' and je.posting_date <= p_date)
  select d.form, d.source, d.id, d.no, d.entry_id, d.name, d.posting_date, d.due, d.b - coalesce(ev.b, 0), d.a - coalesce(ev.a, 0)
  from d left join ev on ev.doc_id = d.id where d.a - coalesce(ev.a, 0) > 0 or d.b - coalesce(ev.b, 0) > 0 order by d.form, d.posting_date, d.no;
$function$
;
