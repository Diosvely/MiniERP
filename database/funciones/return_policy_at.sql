-- =====================================================================
-- erp.return_policy_at · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.return_policy_at(p_family uuid, p_date date)
 RETURNS erp.return_policies
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select r.* from erp.return_policies r where r.family_id = p_family and r.valid_from <= p_date order by r.valid_from desc limit 1;
$function$
;
