-- =====================================================================
-- erp.hotel_front_state · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_front_state(p_company uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.stays s where s.company_id = c.id and s.code = 'AN-2607-1') then 'done' else 'pending' end
  from erp.companies c where c.id = p_company;
$function$
;
