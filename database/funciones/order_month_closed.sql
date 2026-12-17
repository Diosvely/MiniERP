-- =====================================================================
-- erp.order_month_closed · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_month_closed(p_company uuid, p_date date)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select exists (select 1 from erp.order_months m where m.company_id = p_company and m.status = 'closed'
                 and (m.year, m.month) >= (extract(year from p_date)::int, extract(month from p_date)::int));
$function$
;
