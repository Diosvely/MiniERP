-- =====================================================================
-- erp.provision_excess_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0156_solid_base   →   la vigente es la de 0156_solid_base
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.provision_excess_account(p_company uuid, p_kind text)
 RETURNS uuid
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select erp.provision_subaccount(p_company, case p_kind when 'taxes' then '7951' when 'liabilities' then '7952' else '7954' end,
    case p_kind when 'taxes' then 'Exceso de provisión para impuestos' when 'liabilities' then 'Exceso de provisión para otras responsabilidades'
                else 'Exceso de provisión por operaciones comerciales' end);
$function$
;
