-- =====================================================================
-- erp.fa_schedule_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_schedule_calc(p_initial numeric, p_nominal numeric, p_coupon_rate numeric, p_years integer, p_rate numeric)
 RETURNS TABLE(year integer, opening numeric, interest numeric, cash numeric, closing numeric)
 LANGUAGE plpgsql
 IMMUTABLE
 SET jit TO 'off'
AS $function$
declare b numeric := p_initial; prev numeric := round(p_initial, 2); c numeric := round(p_nominal * p_coupon_rate / 100, 2);
begin
  for t in 1 .. p_years loop
    year := t;
    opening := prev;
    cash := c + case when t = p_years then p_nominal else 0 end;
    b := b * (1 + p_rate) - cash;
    closing := round(b, 2);
    if t = p_years and abs(closing) < 0.01 then closing := 0; end if;   -- el último año cierra en 0
    interest := closing - opening + cash;
    prev := closing;
    return next;
  end loop;
end $function$
;
