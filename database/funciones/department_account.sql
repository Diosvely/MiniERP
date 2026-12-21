-- =====================================================================
-- erp.department_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.department_account(p_company uuid, p_dept uuid, p_prefix text, p_name text, p_like text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v uuid; d erp.departments;
begin
  select g.id into v from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id
  where ad.company_id = p_company and ad.department_id = p_dept and g.account_no like p_prefix || '%' and g.name ilike p_like
  order by g.account_no limit 1;
  if v is not null then return v; end if;
  select * into d from erp.departments where id = p_dept;
  v := erp.retail_account(p_company, null, p_prefix, p_name || ' · ' || d.name);
  insert into erp.account_departments (company_id, gl_account_id, department_id) values (p_company, v, p_dept);
  return v;
end $function$
;
