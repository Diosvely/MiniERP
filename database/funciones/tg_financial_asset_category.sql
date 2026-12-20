-- =====================================================================
-- erp.tg_financial_asset_category · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_financial_asset_category()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if new.category is distinct from old.category or new.instrument is distinct from old.instrument then
    raise exception 'The category of a financial asset cannot be changed after the purchase';
  end if;
  return new;
end $function$
;
