-- =====================================================================
-- erp.fa_years · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_years(p_purchase date, p_maturity date)
 RETURNS integer
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare m int := erp.fa_months(p_purchase, p_maturity);
begin
  if m < 12 or m % 12 <> 0 then
    raise exception 'The bond must mature a whole number of years after the purchase (annual coupons)';
  end if;
  return m / 12;
end $function$
;
