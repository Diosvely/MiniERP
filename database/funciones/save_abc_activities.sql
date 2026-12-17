-- =====================================================================
-- erp.save_abc_activities · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0122_activity_based_costing   →   la vigente es la de 0122_activity_based_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_abc_activities(p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int; v_month int := (p->>'month')::int;
  x jsonb; n int := 0; v_code text; v_codes text[] := '{}';
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_month is null or v_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  for x in select * from jsonb_array_elements(coalesce(p->'activities', '[]')) loop
    n := n + 1;
    v_code := upper(btrim(coalesce(x->>'code', '')));
    if v_code !~ '^[0-9A-Z_-]{1,12}$' then raise exception 'Activity %: a code of up to 12 letters, digits or hyphens', n; end if;
    if v_code = any (v_codes) then raise exception 'Activity %: the code % is repeated', n, v_code; end if;
    if nullif(btrim(x->>'name'), '') is null then raise exception 'Activity %: give it a name', n; end if;
    if nullif(btrim(x->>'driver'), '') is null then raise exception 'Activity %: say its cost driver', n; end if;
    if coalesce((x->>'cost')::numeric, -1) < 0 then raise exception 'Activity %: the cost cannot be negative', n; end if;
    if coalesce((x->>'normal')::numeric, 0) <= 0 then raise exception 'Activity %: the normal quantity of the driver must be above zero', n; end if;
    v_codes := v_codes || v_code;
    insert into erp.abc_activities (company_id, year, month, code, name, name_en, driver, driver_en, cost, normal_qty, sort)
    values (v_company, v_year, v_month, v_code, btrim(x->>'name'), nullif(btrim(x->>'name_en'), ''), btrim(x->>'driver'),
            nullif(btrim(x->>'driver_en'), ''), round((x->>'cost')::numeric, 2), round((x->>'normal')::numeric, 2), n * 10)
    on conflict (company_id, year, month, code) do update set name = excluded.name, name_en = excluded.name_en,
      driver = excluded.driver, driver_en = excluded.driver_en, cost = excluded.cost, normal_qty = excluded.normal_qty,
      sort = excluded.sort, updated_at = now();
  end loop;
  delete from erp.abc_activities where company_id = v_company and year = v_year and month = v_month and code <> all (v_codes);
  return n;
end $function$
;
