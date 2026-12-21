-- =====================================================================
-- erp.save_business_facts · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_business_facts(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := nullif(btrim(p->>'year'), '')::int;
  v_month int := nullif(btrim(p->>'month'), '')::int;
  v_surface numeric := nullif(btrim(p->>'surface_m2'), '')::numeric;
  v_staff numeric := nullif(btrim(p->>'staff'), '')::numeric;
  v_n int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null then raise exception 'Choose the year'; end if;
  if v_month is not null and v_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  if v_surface is not null and v_surface <= 0 then raise exception 'The sales area must be greater than zero'; end if;
  if v_staff is not null and v_staff < 0 then raise exception 'The staff cannot be negative'; end if;
  insert into erp.business_facts (company_id, year, month, surface_m2, staff, template)
  select v_company, v_year, m, v_surface, v_staff, coalesce(nullif(btrim(p->>'template'), ''), 'retail')
  from generate_series(coalesce(v_month, 1), coalesce(v_month, 12)) m
  on conflict (company_id, year, month) do update set surface_m2 = excluded.surface_m2, staff = excluded.staff, template = excluded.template;
  get diagnostics v_n = row_count;
  return jsonb_build_object('months', v_n);
end $function$
;
