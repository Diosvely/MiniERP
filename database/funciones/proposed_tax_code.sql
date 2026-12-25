-- =====================================================================
-- erp.proposed_tax_code · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.proposed_tax_code(p_company uuid, p_partner uuid, p_type text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select ts.tax_code from erp.companies c join erp.business_partners b on b.company_id = c.id and b.id = p_partner
  join erp.tax_setup ts on ts.company_id = c.id and ts.tax_code = 'IGIC7_ISP' and not ts.blocked
  where c.id = p_company and erp.can_read(c.id) and p_type = 'purchase' and c.tax_territory = 'canary_islands' and b.tax_territory <> 'canary_islands' and b.partner_type in ('vendor', 'creditor');
$function$
;
