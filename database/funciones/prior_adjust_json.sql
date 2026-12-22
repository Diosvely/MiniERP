-- =====================================================================
-- erp.prior_adjust_json · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.prior_adjust_json(p_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('id', a.id, 'code', a.code, 'kind', a.kind, 'affected_year', a.affected_year, 'date', a.adjustment_date,
    'description', a.description, 'gross', a.gross, 'tax_rate', a.tax_rate, 'tax', a.tax, 'net', a.net, 'restate', a.restate_comparatives,
    'status', a.status, 'warnings', a.warnings, 'details', a.details,
    'entry_no', (select e.entry_no from erp.journal_entries e where e.id = a.entry_id),
    'entry_year', extract(year from a.adjustment_date)::int,
    'lines', coalesce((select jsonb_agg(jsonb_build_object('account_no', g.account_no, 'name', g.name, 'debit', l.debit, 'credit', l.credit) order by l.line_no)
                       from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = a.entry_id), '[]'),
    'release', case when a.release_account_id is not null then jsonb_build_object(
      'account_no', (select g.account_no from erp.gl_accounts g where g.id = a.release_account_id), 'start', a.release_start, 'months', a.release_months,
      'done_months', (select count(*) from erp.prior_period_releases r where r.adjustment_id = a.id),
      'done', (select coalesce(sum(r.amount), 0) from erp.prior_period_releases r where r.adjustment_id = a.id),
      'pending', abs(a.gross) - (select coalesce(sum(r.amount), 0) from erp.prior_period_releases r where r.adjustment_id = a.id)) end)
  from erp.prior_period_adjustments a where a.id = p_id and erp.can_read(a.company_id);
$function$
;
