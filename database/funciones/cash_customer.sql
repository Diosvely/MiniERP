-- =====================================================================
-- erp.cash_customer · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cash_customer(p_company uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v uuid;
begin
  select id into v from erp.business_partners where company_id = p_company and partner_type = 'customer' and name = 'Clientes de contado (tiques)';
  if v is null then select partner_id into v from erp.create_partner(p_company, 'customer', 'Clientes de contado (tiques)'); end if;
  return v;
end $function$
;
