-- =====================================================================
-- erp.fa_interest_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_interest_calc(p_asset uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.financial_assets; st jsonb; v_from date; m int; v_int numeric; v_cpn numeric; v_next date; k int := 1;
begin
  select * into v from erp.financial_assets where id = p_asset;
  st := erp.fa_state(p_asset, p_date);
  v_from := coalesce((st->>'last_interest')::date, v.purchase_date);
  m := greatest(erp.fa_months(v_from, p_date), 0);
  -- Sin cobro de cupones todavía: el devengo no puede pasar por encima de un vencimiento de cupón
  loop
    v_next := (v.purchase_date + make_interval(years => k))::date - 1;
    exit when v_next >= v_from;
    k := k + 1;
  end loop;
  if v_next < p_date then
    raise exception 'The coupon of % has not been collected: the accrual stops at that date', v_next;
  end if;
  v_int := round((st->>'carrying')::numeric * (power(1 + v.effective_rate, m / 12.0) - 1), 2);
  v_cpn := round(v.nominal * v.coupon_rate / 100 * m / 12, 2);
  return jsonb_build_object('from', v_from, 'months', m, 'carrying', (st->>'carrying')::numeric, 'rate', v.effective_rate,
    'interest', v_int, 'coupon', v_cpn, 'to_investment', v_int - v_cpn);
end $function$
;
