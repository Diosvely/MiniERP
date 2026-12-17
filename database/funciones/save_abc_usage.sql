-- =====================================================================
-- erp.save_abc_usage · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0122_activity_based_costing   →   la vigente es la de 0122_activity_based_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_abc_usage(p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int; v_month int := (p->>'month')::int;
  v_order uuid; v_act uuid; x jsonb; n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_month is null or v_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  select id into v_order from erp.work_orders where company_id = v_company and code = upper(btrim(coalesce(p->>'order', '')));
  if v_order is null then raise exception 'Unknown order: %', p->>'order'; end if;
  delete from erp.abc_driver_usage u using erp.abc_activities a
  where u.activity_id = a.id and u.order_id = v_order and a.company_id = v_company and a.year = v_year and a.month = v_month;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    n := n + 1;
    select id into v_act from erp.abc_activities where company_id = v_company and year = v_year and month = v_month
      and code = upper(btrim(coalesce(x->>'activity', '')));
    if v_act is null then raise exception 'Unknown activity in that month: %', x->>'activity'; end if;
    if coalesce((x->>'qty')::numeric, -1) < 0 then raise exception 'Line %: the quantity cannot be negative', n; end if;
    insert into erp.abc_driver_usage (company_id, activity_id, order_id, qty) values (v_company, v_act, v_order, round((x->>'qty')::numeric, 2))
    on conflict (activity_id, order_id) do update set qty = excluded.qty;
  end loop;
  return n;
end $function$
;
