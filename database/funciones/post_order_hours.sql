-- =====================================================================
-- erp.post_order_hours · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_order_hours(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(p->>'date', '')::date;
  v_lab numeric := round(coalesce(nullif(p->>'labour_hours', '')::numeric, 0), 2);
  v_mac numeric := round(coalesce(nullif(p->>'machine_hours', '')::numeric, 0), 2);
  o erp.work_orders; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into o from erp.work_orders where company_id = v_company and code = upper(btrim(p->>'order'));
  if not found then raise exception 'Unknown order: %', p->>'order'; end if;
  if v_lab < 0 or v_mac < 0 or v_lab + v_mac <= 0 then raise exception 'Enter the labour hours, the machine hours or both (more than zero)'; end if;
  perform erp.order_check_move(o, v_date);
  if not exists (select 1 from erp.overhead_rates r where r.company_id = v_company and r.year = extract(year from v_date)) then
    raise exception 'Set the predetermined overhead rate of % first (before the year starts)', extract(year from v_date);
  end if;
  insert into erp.order_hours (company_id, order_id, work_date, labour_hours, machine_hours, note)
  values (v_company, o.id, v_date, v_lab, v_mac, nullif(btrim(p->>'note'), ''))
  returning id into v_id;
  return v_id;
end $function$
;
