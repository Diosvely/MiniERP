-- =====================================================================
-- erp.fin4_case_start · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fin4_case_start(e uuid, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if (select case_key from erp.companies where id = e) is distinct from 'salsas_laurisilva' then raise exception 'This company has no case being loaded'; end if;
  insert into erp.case_loads (company_id, case_key, mode, next_month, last_month)
  values (e, 'salsas_laurisilva', p_mode, 1, case p_mode when 'full' then 4 else 1 end)
  on conflict (company_id) do nothing;
end $function$
;
