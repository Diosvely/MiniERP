-- =====================================================================
-- erp.bundle_split_amounts · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bundle_split_amounts(p_prices numeric[], p_amount numeric)
 RETURNS numeric[]
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare v_sum numeric := 0; v_out numeric[] := array[]::numeric[]; v_acc numeric := 0; i int; n int := coalesce(array_length(p_prices, 1), 0);
begin
  if n = 0 then raise exception 'The bundle has no parts'; end if;
  for i in 1..n loop
    if p_prices[i] is null or p_prices[i] < 0 then raise exception 'Standalone prices cannot be negative'; end if;
    v_sum := v_sum + p_prices[i];
  end loop;
  if v_sum <= 0 then raise exception 'The standalone prices of the bundle add up to zero: write the price of each part'; end if;
  for i in 1..n - 1 loop
    v_out := v_out || round(p_amount * p_prices[i] / v_sum, 2);
    v_acc := v_acc + round(p_amount * p_prices[i] / v_sum, 2);
  end loop;
  return v_out || (round(p_amount, 2) - v_acc);
end $function$
;
