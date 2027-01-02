-- =====================================================================
-- erp.withholding_annual · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.withholding_annual(p_company uuid, p_year integer)
 RETURNS TABLE(form text, kind text, recipient_key text, tax_id text, recipient text, rate_pct numeric, q1 numeric, q2 numeric, q3 numeric, q4 numeric, base numeric, amount numeric, missing_tax_id boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when x.form = '115' then '180' else '190' end, x.kind, x.recipient_key, min(x.tax_id), min(x.recipient), x.rate_pct,
         coalesce(sum(x.amount) filter (where extract(quarter from x.event_date) = 1), 0), coalesce(sum(x.amount) filter (where extract(quarter from x.event_date) = 2), 0),
         coalesce(sum(x.amount) filter (where extract(quarter from x.event_date) = 3), 0), coalesce(sum(x.amount) filter (where extract(quarter from x.event_date) = 4), 0),
         sum(x.base), sum(x.amount), erp.tax_id_key(min(x.tax_id)) is null
  from erp.withholding_events(p_company) x
  where x.side = 'withheld' and x.event_date between make_date(p_year, 1, 1) and make_date(p_year, 12, 31)
  group by 1, x.kind, x.recipient_key, x.rate_pct having sum(x.base) <> 0 or sum(x.amount) <> 0
  order by 1 desc, x.kind, min(x.recipient);
$function$
;
