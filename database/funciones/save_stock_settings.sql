-- =====================================================================
-- erp.save_stock_settings · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_stock_settings(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_start date := nullif(p->>'start_date', '')::date;
  v_method text := nullif(p->>'method', '');
  v_year int := coalesce((p->>'year')::int, extract(year from v_start)::int);
  v_old erp.stock_settings;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_old from erp.stock_settings where company_id = v_company;
  if v_start is null then v_start := v_old.start_date; end if;
  if v_start is null then raise exception 'Choose the day the warehouse starts'; end if;
  if v_method is not null and v_method not in ('average', 'fifo') then
    raise exception 'Valuation method: weighted average or FIFO (LIFO is not allowed, NRV 10)';
  end if;
  if v_old.start_date is distinct from v_start and exists (select 1 from erp.stock_moves where company_id = v_company and move_date < v_start) then
    raise exception 'There are warehouse moves before %: the warehouse cannot start later', v_start;
  end if;
  if v_method is not null and v_year is not null and erp.stock_method(v_company, v_year) <> v_method
     and exists (select 1 from erp.stock_moves where company_id = v_company and extract(year from move_date) = v_year) then
    raise exception 'The valuation method cannot change in a year with warehouse moves (%): choose it for the next year', v_year;
  end if;
  insert into erp.stock_settings (company_id, start_date) values (v_company, v_start)
  on conflict (company_id) do update set start_date = excluded.start_date, updated_at = now();
  if v_method is not null and v_year is not null then
    insert into erp.stock_methods (company_id, year, method) values (v_company, v_year, v_method)
    on conflict (company_id, year) do update set method = excluded.method;
  end if;
  return jsonb_build_object('previous_balance', erp.stock_previous_balance(v_company), 'start_date', v_start, 'year', v_year, 'method', erp.stock_method(v_company, coalesce(v_year, extract(year from v_start)::int)));
end $function$
;
