-- =====================================================================
-- erp.fa_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_account(p_company uuid, p_instrument text, p_category text, p_purchase date, p_maturity date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if p_category = 'cost' and p_instrument = 'equity' then
    return erp.adjust_account(p_company, '250', 'Inversiones financieras a largo plazo en instrumentos de patrimonio');
  elsif p_category = 'trading' and p_instrument = 'equity' then
    return erp.adjust_account(p_company, '540', 'Inversiones financieras a corto plazo en instrumentos de patrimonio');
  elsif p_instrument = 'debt' and (p_category = 'trading' or p_maturity <= p_purchase + interval '1 year') then
    return erp.adjust_account(p_company, '541', 'Valores representativos de deuda a corto plazo');
  elsif p_category = 'amortized_cost' and p_instrument = 'debt' then
    return erp.adjust_account(p_company, '251', 'Valores representativos de deuda a largo plazo');
  end if;
  raise exception 'Category % does not fit instrument %: amortized cost is for debt, cost is for equity', p_category, p_instrument;
end $function$
;
