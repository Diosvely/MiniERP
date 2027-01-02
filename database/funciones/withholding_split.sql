-- =====================================================================
-- erp.withholding_split · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.withholding_split(p_company uuid, p_date date, p_from date, OUT older numeric, OUT recent numeric)
 RETURNS record
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with b as (select s.older + s.recent as v from erp.forecast_split(p_company, '4751', p_date, p_from) s),
  w as (select coalesce(sum(x.amount), 0) as v from erp.withholding_waiting(p_company, p_date) x),
  r as (select coalesce((select sum(x.amount) from erp.withholding_events(p_company) x where x.side = 'withheld' and x.posting_date <= p_date and x.event_date between p_from and p_date), 0)
             + coalesce((select sum(l.credit) from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
                         where g.company_id = p_company and g.account_no like '4751%' and e.status = 'posted' and e.entry_type not in ('opening', 'closing') and e.posting_date between p_from and p_date
                           and not exists (select 1 from erp.invoices i where i.entry_id = e.id) and not exists (select 1 from erp.payroll_runs z where z.entry_id = e.id)), 0) as v),
  n as (select greatest(0, b.v - w.v) as v from b, w)
  select n.v - least(n.v, greatest(r.v, 0)), least(n.v, greatest(r.v, 0)) from n, r;
$function$
;
