-- =====================================================================
-- erp.enable_reverse_charge_sale · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.enable_reverse_charge_sale(p_company uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  insert into erp.tax_setup (company_id, tax_code) select p_company, 'IGIC_ISP_V'
  where exists (select 1 from erp.companies c where c.id = p_company and c.tax_territory = 'canary_islands')
  on conflict do nothing;
$function$
;
