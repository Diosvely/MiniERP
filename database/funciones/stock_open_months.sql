-- =====================================================================
-- erp.stock_open_months · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_open_months(p_company uuid, p_year integer, p_to date DEFAULT NULL::date)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_start date; d date; s jsonb; v text;
begin
  if p_company is null or not erp.can_read(p_company) then return null; end if;
  select date_trunc('month', start_date)::date into v_start from erp.stock_settings where company_id = p_company;
  if v_start is null then return null; end if;
  for d in select g::date from generate_series(greatest(v_start, make_date(p_year, 1, 1)), coalesce(p_to, make_date(p_year, 12, 31)), interval '1 month') g
           where not exists (select 1 from erp.stock_months m where m.company_id = p_company and m.status = 'closed'
                             and m.year = extract(year from g)::int and m.month = extract(month from g)::int) loop
    s := erp.stock_month(p_company, extract(year from d)::int, extract(month from d)::int);
    if not (s#>>'{check,balanced}')::boolean or exists (select 1 from jsonb_array_elements(s->'accounts') a where (a->>'variation')::numeric <> 0) then
      v := concat_ws(', ', v, to_char(d, 'MM/YYYY'));
    end if;
  end loop;
  return v;
end $function$
;
