-- =====================================================================
-- erp.save_service_staff · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_service_staff(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_code text := upper(btrim(p->>'code')); v_name text := nullif(btrim(p->>'name'), '');
  v_grade text := upper(btrim(p->>'grade')); v_from date := nullif(btrim(p->>'start_date'), '')::date; v_to date := nullif(btrim(p->>'end_date'), '')::date; v uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Person code: up to 8 letters or digits'; end if;
  if v_name is null then raise exception 'Name the person'; end if;
  if v_from is null or v_to < v_from then raise exception 'Write the first day of the person (the last one cannot be earlier)'; end if;
  if not exists (select 1 from erp.rate_cards where company_id = v_company and code = v_grade and valid_from <= v_from) then
    raise exception 'Choose the grade of the person: it needs a rate on that date';
  end if;
  insert into erp.service_staff (company_id, code, name, grade, start_date, end_date) values (v_company, v_code, v_name, v_grade, v_from, v_to)
  on conflict (company_id, code) do update set name = excluded.name, grade = excluded.grade, start_date = excluded.start_date, end_date = excluded.end_date
  returning id into v;
  return jsonb_build_object('id', v, 'code', v_code);
end $function$
;
