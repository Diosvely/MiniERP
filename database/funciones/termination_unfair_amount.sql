-- =====================================================================
-- erp.termination_unfair_amount · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.termination_unfair_amount(p_start date, p_months integer, p_daily numeric, p_annual numeric)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v_age interval; v_mpre int; v_pre numeric; v_raw numeric; v_cap numeric;
begin
  if p_start < '2012-02-12' then
    v_age := age('2012-02-12'::date, p_start);
    v_mpre := least((extract(year from v_age) * 12 + extract(month from v_age) + case when extract(day from v_age) > 0 then 1 else 0 end)::int, p_months);
    v_pre := round(p_daily * 45 * v_mpre / 12, 2);
    v_raw := v_pre + round(p_daily * 33 * (p_months - v_mpre) / 12, 2);
    v_cap := case when v_pre > round(720 * p_daily, 2) then least(v_pre, round(42 * p_annual / 12, 2)) else round(720 * p_daily, 2) end;
  else
    v_raw := round(p_daily * 33 * p_months / 12, 2);
    v_cap := round(24 * p_annual / 12, 2);
  end if;
  return least(v_raw, v_cap);
end $function$
;
