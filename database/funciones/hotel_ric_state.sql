-- =====================================================================
-- erp.hotel_ric_state · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_ric_state(p_company uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when c.case_key is distinct from 'cardon_azul' or exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month) then null
              when exists (select 1 from erp.ric_allocations a where a.company_id = c.id and a.year = 2026) then 'done'
              when exists (select 1 from erp.corporate_tax_returns r join erp.fiscal_years f on f.id = r.fiscal_year_id where f.company_id = c.id and f.year = 2026 and r.status = 'posted')
                or exists (select 1 from erp.fiscal_years f where f.company_id = c.id and f.year = 2026 and f.status = 'closed') then 'closed'
              when (select count(*) from erp.tax_settlements s where s.company_id = c.id and s.tax_type = 'IGIC' and s.year = 2026 and s.status = 'posted') < 4 then 'settle'
              else 'pending' end
  from erp.companies c where c.id = p_company and erp.can_read(c.id);
$function$
;
