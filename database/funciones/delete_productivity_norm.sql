-- =====================================================================
-- erp.delete_productivity_norm · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_productivity_norm(p_norm uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if not exists (select 1 from erp.productivity_norms n where n.id = p_norm and erp.can_write(n.company_id)) then raise exception 'Norm not found (or no permission)'; end if;
  delete from erp.productivity_norms where id = p_norm;
end $function$
;
