-- =====================================================================
-- erp.fa_schedule · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_schedule(p_asset uuid)
 RETURNS TABLE(year integer, start_date date, end_date date, opening numeric, interest numeric, cash numeric, closing numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v erp.financial_assets;
begin
  select * into v from erp.financial_assets where id = p_asset;
  if not found or not erp.can_read(v.company_id) then raise exception 'Financial asset not found (or no permission)'; end if;
  if v.category <> 'amortized_cost' then return; end if;
  return query
  select s.year, (v.purchase_date + make_interval(years => s.year - 1))::date, (v.purchase_date + make_interval(years => s.year))::date - 1,
         s.opening, s.interest, s.cash, s.closing
  from erp.fa_schedule_calc(v.initial_value, v.nominal, v.coupon_rate, erp.fa_years(v.purchase_date, v.maturity_date), v.effective_rate) s;
end $function$
;
