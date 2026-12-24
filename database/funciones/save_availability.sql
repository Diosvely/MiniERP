-- =====================================================================
-- erp.save_availability · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_availability(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_person uuid := nullif(p->>'person_id', '')::uuid; v_from date := nullif(p->>'from', '')::date; v_to date := coalesce(nullif(p->>'to', '')::date, nullif(p->>'from', '')::date); v_reason text := nullif(btrim(p->>'reason'), ''); n int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if not exists (select 1 from erp.workforce_people where id = v_person and company_id = v_company) then raise exception 'Choose the person'; end if;
  if v_from is null then raise exception 'Choose the day'; end if;
  if v_to < v_from then raise exception 'The end date is before the start date'; end if;
  if v_to - v_from > 366 then raise exception 'An absence cannot be longer than a year: split it'; end if;
  if v_reason not in ('sick', 'holiday', 'leave') then raise exception 'Choose the reason: sick leave, holidays or leave'; end if;
  delete from erp.workforce_availability where person_id = v_person and day between v_from and v_to; get diagnostics n = row_count;
  if v_reason is null then
    if n = 0 then raise exception 'There is no absence on those days'; end if;
    return jsonb_build_object('days', n, 'reason', null);
  end if;
  insert into erp.workforce_availability (person_id, day, company_id, available, reason, known_on)
  select v_person, g::date, v_company, false, v_reason, coalesce(nullif(p->>'known_on', '')::date, case when v_reason = 'sick' then v_from end) from generate_series(v_from::timestamp, v_to::timestamp, interval '1 day') g;
  get diagnostics n = row_count;
  return jsonb_build_object('days', n, 'reason', v_reason);
end $function$
;
