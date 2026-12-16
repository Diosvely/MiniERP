-- =====================================================================
-- erp.cost_case_salsas_labour_standards · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_case_salsas_labour_standards(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  update erp.cost_standard_rates r set labour_hours = v.h, labour_rate = v.r
  from erp.cost_centers c, (values ('01', 0.16, 12.50), ('02', 0.08, 14.50), ('03', 0.016, 15.00), ('04', 0.10, 20.00)) v(code, h, r)
  where c.id = r.center_id and c.company_id = e and c.code = v.code and r.company_id = e and r.year = 2026 and r.labour_hours is null;
end $function$
;
