-- =====================================================================
-- erp.save_order_month_costs · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_order_month_costs(p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int; v_month int := (p->>'month')::int;
  x jsonb; n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_month is null or v_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  if erp.order_month_closed(v_company, make_date(v_year, v_month, 1)) then raise exception 'This order month is closed: reopen it first'; end if;
  delete from erp.order_month_costs where company_id = v_company and year = v_year and month = v_month;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    n := n + 1;
    if coalesce(x->>'concept', '') not in ('labour', 'overhead_fixed', 'overhead_variable', 'admin') then
      raise exception 'Line %: direct labour, fixed overhead, variable overhead or administration', n;
    end if;
    if coalesce(x->>'account', '') !~ '^6[0-9]{1,7}$' then raise exception 'Line %: a group 6 account', n; end if;
    if coalesce((x->>'amount')::numeric, -1) < 0 then raise exception 'Line %: the amount cannot be negative', n; end if;
    insert into erp.order_month_costs (company_id, year, month, concept, account, description, amount, sort)
    values (v_company, v_year, v_month, x->>'concept', x->>'account', coalesce(nullif(btrim(x->>'description'), ''), x->>'account'),
            round((x->>'amount')::numeric, 2), n);
  end loop;
  return n;
end $function$
;
