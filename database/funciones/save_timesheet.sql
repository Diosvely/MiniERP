-- =====================================================================
-- erp.save_timesheet · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_timesheet(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(btrim(p->>'date'), '')::date; v_hours numeric := round(nullif(btrim(p->>'hours'), '')::numeric, 2);
  v_partner uuid := nullif(btrim(p->>'partner_id'), '')::uuid; s erp.service_staff; j erp.service_jobs; r erp.rate_cards; v_day numeric; v uuid; v_bill boolean;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'Write the day of the hours'; end if;
  if v_hours is null or v_hours <= 0 or v_hours > 24 then raise exception 'Write the hours of the day: more than 0 and up to 24'; end if;
  select * into s from erp.service_staff where id = nullif(btrim(p->>'staff_id'), '')::uuid and company_id = v_company;
  if s.id is null or v_date < s.start_date or v_date > coalesce(s.end_date, v_date) then raise exception 'Choose a person who works that day'; end if;
  perform erp.open_month_of(v_company, v_date);
  perform pg_advisory_xact_lock(hashtext('timesheets/' || s.id));
  select coalesce(sum(hours), 0) into v_day from erp.timesheets where staff_id = s.id and work_date = v_date;
  if v_day + v_hours > 24 then raise exception '% already has % hours that day: a day has 24', s.name, v_day; end if;
  if nullif(btrim(p->>'job_id'), '') is not null then
    select * into j from erp.service_jobs where id = (p->>'job_id')::uuid and company_id = v_company;
    if j.id is null then raise exception 'Job not found (or no permission)'; end if;
    if j.status = 'closed' or exists (select 1 from erp.contracts c where c.id = j.contract_id and c.status = 'closed') then raise exception 'Job % is closed', j.code; end if;
    v_partner := coalesce(j.partner_id, v_partner);
    if v_partner is null or not exists (select 1 from erp.business_partners where id = v_partner and company_id = v_company and partner_type in ('customer', 'debtor')) then
      raise exception 'Choose the customer of the hours';
    end if;
  else
    v_partner := null;
  end if;
  v_bill := j.id is not null and coalesce((p->>'billable')::boolean, true);
  r := erp.rate_at(v_company, s.grade, v_date);
  if r.id is null then raise exception 'Grade % has no rate on that date', s.grade; end if;
  insert into erp.timesheets (company_id, staff_id, work_date, job_id, partner_id, hours, billable, note)
  values (v_company, s.id, v_date, j.id, v_partner, v_hours, v_bill, nullif(btrim(p->>'note'), '')) returning id into v;
  return jsonb_build_object('id', v, 'person', s.name, 'hours', v_hours, 'billable', v_bill, 'standard', case when v_bill then round(v_hours * r.standard_rate, 2) else 0 end,
    'day_hours', v_day + v_hours);
end $function$
;
