-- =====================================================================
-- erp.save_housekeeping_hours · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0142_recipes_accept_order   →   la vigente es la de 0142_recipes_accept_order
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_housekeeping_hours(p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_hours numeric := nullif(btrim(p->>'hours'), '')::numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_hours is null or v_hours <= 0 then raise exception 'Write the hours of the cleaning team in the month'; end if;
  update erp.business_facts set housekeeping_hours = v_hours where company_id = v_company and year = (p->>'year')::int and month = (p->>'month')::int and template = 'hotel';
  if not found then raise exception 'Write the number of rooms of the hotel'; end if;
end $function$
;
