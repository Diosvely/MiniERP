-- =====================================================================
-- erp.fa_effective_rate · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_effective_rate(p_initial numeric, p_nominal numeric, p_coupon_rate numeric, p_years integer)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
 SET jit TO 'off'
AS $function$
declare lo numeric := -0.99; hi numeric := 10; m numeric; pv numeric; c numeric := p_nominal * p_coupon_rate / 100; i int;
begin
  if p_initial is null or p_initial <= 0 or p_nominal is null or p_nominal <= 0 or p_years is null or p_years < 1 then
    raise exception 'The effective rate needs an initial value, a nominal and at least one year';
  end if;
  for i in 1 .. 200 loop
    m := (lo + hi) / 2;
    pv := 0;
    for t in 1 .. p_years loop
      pv := pv + (c + case when t = p_years then p_nominal else 0 end) / power(1 + m, t);
    end loop;
    if pv > p_initial then lo := m; else hi := m; end if;
    exit when hi - lo < 1e-14;
  end loop;
  return round((lo + hi) / 2, 12);
end $function$
;
