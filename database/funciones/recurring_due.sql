-- =====================================================================
-- erp.recurring_due · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.recurring_due(p_company uuid, p_year integer, p_month integer)
 RETURNS TABLE(recurring_id uuid, invoice_date date, invoice_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select r.id, d.at, x.invoice_id
  from erp.recurring_invoices r
  cross join lateral (select least(make_date(p_year, p_month, 1) + r.day - 1, (make_date(p_year, p_month, 1) + interval '1 month')::date - 1) as at) d
  left join erp.recurring_runs x on x.recurring_id = r.id and x.year = p_year and x.month = p_month
  where r.company_id = p_company and (x.invoice_id is not null or d.at between r.start_date and coalesce(r.end_date, d.at));
$function$
;
