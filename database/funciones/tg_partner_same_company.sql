-- =====================================================================
-- erp.tg_partner_same_company · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0100_regime_new_company_and_partner_guard   →   la vigente es la de 0100_regime_new_company_and_partner_guard
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_partner_same_company()
 RETURNS trigger
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
begin
  if new.partner_id is not null and not exists (select 1 from erp.business_partners b
                                                where b.id = new.partner_id and b.company_id = new.company_id) then
    raise exception 'The partner does not belong to this company';
  end if;
  return new;
end $function$
;
