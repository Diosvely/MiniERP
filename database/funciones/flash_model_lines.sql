-- =====================================================================
-- erp.flash_model_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_model_lines(p_company uuid, p_year integer, p_month integer)
 RETURNS TABLE(section text, concept text, label text, label_en text, sort integer, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select l.section, l.concept, l.label, max(l.label_en), min(l.sort),
         -- v1.7.0: con la previsión llevada a la operación, lo que depende de las noches va con ellas (los fijos, no)
         round(sum(l.amount) * case when l.section <> 'fixed' and max(o.nights) is not null then max(o.nights) / max(o.plan_nights) else 1 end, 2)
  from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
  left join erp.operation_forecasts o on o.company_id = b.company_id and o.use_in_plan and b.engine = 'hotel' and o.month = make_date(p_year, p_month, 1)
  where b.company_id = p_company and b.year = p_year and l.month = p_month and l.section in ('income', 'variable', 'fixed') group by 1, 2, 3;
$function$
;
