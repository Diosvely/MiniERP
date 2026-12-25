-- =====================================================================
-- erp.plan_nights · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.plan_nights(p_company uuid, p_year integer, p_month integer)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select round(sum(l.amount) / nullif(erp.budget_at(b.assumptions->'adr', p_month), 0), 0)
  from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
  where b.company_id = p_company and b.year = p_year and b.engine = 'hotel' and l.month = p_month and l.section = 'income' and l.concept = 'rooms' group by b.id, b.assumptions;
$function$
;
