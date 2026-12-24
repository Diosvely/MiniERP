-- =====================================================================
-- erp.delete_workforce_person · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_workforce_person(p_person uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if not exists (select 1 from erp.workforce_people w where w.id = p_person and erp.can_write(w.company_id)) then raise exception 'Person not found (or no permission)'; end if;
  delete from erp.workforce_people where id = p_person;
end $function$
;
