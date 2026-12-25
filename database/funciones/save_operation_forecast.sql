-- =====================================================================
-- erp.save_operation_forecast · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_operation_forecast(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_cut date := nullif(p->>'cut', '')::date; f date := date_trunc('month', nullif(p->>'month', '')::date)::date; v_use boolean := coalesce((p->>'use_in_plan')::boolean, false); o jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the operating plan of this company'; end if;
  o := erp.on_the_books(v_company, v_cut, f);
  if (o->'total'->>'forecast')::numeric <= 0 then raise exception 'There are no bookings for that month yet'; end if;
  if v_use and o->>'plan' is null then raise exception 'There is no plan for %: the daily plan comes from the monthly one', to_char(f, 'MM/YYYY'); end if;
  insert into erp.operation_forecasts (company_id, month, cut_date, nights, plan_nights, segments, use_in_plan)
  values (v_company, f, v_cut, (o->'total'->>'forecast')::numeric, (o->>'plan')::numeric, o->'segments', v_use)
  on conflict (company_id, month) do update set cut_date = excluded.cut_date, nights = excluded.nights, plan_nights = excluded.plan_nights, segments = excluded.segments, use_in_plan = excluded.use_in_plan, created_by = auth.uid(), created_at = now();
  return jsonb_build_object('month', f, 'cut', v_cut, 'nights', o->'total'->'forecast', 'use_in_plan', v_use);
end $function$
;
