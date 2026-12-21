-- =====================================================================
-- erp.assign_account_department · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.assign_account_department(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; g erp.gl_accounts; d erp.departments;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into g from erp.gl_accounts where company_id = v_company and account_no = btrim(p->>'account_no');
  if g.id is null or g.account_type <> 'posting' then raise exception 'Choose a posting account'; end if;
  if g.account_no !~ '^[67]' then raise exception 'Only income and expense accounts (groups 6 and 7) go to a department'; end if;
  if nullif(btrim(p->>'department'), '') is null then
    delete from erp.account_departments where company_id = v_company and gl_account_id = g.id;
    return jsonb_build_object('account_no', g.account_no, 'department', null);
  end if;
  select * into d from erp.departments where company_id = v_company and code = upper(btrim(p->>'department'));
  if d.id is null then raise exception 'Unknown department: %', p->>'department'; end if;
  insert into erp.account_departments (company_id, gl_account_id, department_id) values (v_company, g.id, d.id)
  on conflict (company_id, gl_account_id) do update set department_id = excluded.department_id;
  return jsonb_build_object('account_no', g.account_no, 'department', d.code);
end $function$
;
