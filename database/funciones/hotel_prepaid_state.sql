-- =====================================================================
-- erp.hotel_prepaid_state · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_prepaid_state(p_company uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.stays s where s.company_id = c.id and s.code = 'VIR-2607-1') then 'done'
              when exists (select 1 from erp.fiscal_years f where f.company_id = c.id and f.year = 2026 and f.status = 'closed') then 'closed' else 'pending' end   -- v1.9.0: con 2026 cerrado ya no se puede añadir
 
  from erp.companies c where c.id = p_company and erp.can_read(c.id);
$function$
;
