-- =====================================================================
-- erp.save_stay_policy · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_stay_policy(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_days int := nullif(btrim(p->>'refund_days'), '')::int; v_pct numeric := round(coalesce(nullif(btrim(p->>'deposit_pct'), '')::numeric, 30), 2);
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the cancellation terms of this company'; end if;
  if v_days is null or v_days not between 0 and 365 then raise exception 'The days to cancel go from 0 to 365'; end if;
  if v_pct < 0 or v_pct >= 100 then raise exception 'The deposit goes from 0 to less than 100 %%'; end if;
  insert into erp.stay_policies (company_id, refund_days, deposit_pct) values (v_company, v_days, v_pct)
  on conflict (company_id) do update set refund_days = excluded.refund_days, deposit_pct = excluded.deposit_pct;
  return erp.stay_policy_of(v_company);
end $function$
;
