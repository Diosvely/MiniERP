-- =====================================================================
-- erp.save_department · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_department(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_kind text := coalesce(nullif(btrim(p->>'kind'), ''), 'operating');
  v_role text := nullif(btrim(p->>'role'), '');
  v_line text := nullif(btrim(p->>'usali_line'), '');   -- v1.11.0 · su línea en el informe USALI. Si no se dice, se queda la que tenía
  v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Department code: up to 8 letters or digits'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the department'; end if;
  if v_kind not in ('operating', 'undistributed', 'below_gop') then raise exception 'Invalid department kind: %', v_kind; end if;
  if v_role is not null and (v_role not in ('rooms', 'food_beverage') or v_kind <> 'operating') then
    raise exception 'Only an operating department can be rooms or food and beverage';
  end if;
  if v_line is not null and not exists (select 1 from erp.usali_lines() l where l.code = v_line and l.block in ('operating', 'undistributed', 'fees', 'fixed') and l.code <> 'unassigned') then raise exception 'Unknown line of the USALI statement: %', v_line; end if;
  if v_role is not null and exists (select 1 from erp.departments where company_id = v_company and role = v_role and code <> v_code) then
    raise exception 'Another department already has that role';
  end if;
  insert into erp.departments (company_id, code, name, name_en, kind, role, sort, usali_line)
  values (v_company, v_code, btrim(p->>'name'), nullif(btrim(p->>'name_en'), ''), v_kind, v_role, coalesce(nullif(btrim(p->>'sort'), '')::int, 0), v_line)
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en, kind = excluded.kind,
    role = excluded.role, sort = excluded.sort, usali_line = case when p ? 'usali_line' then excluded.usali_line else erp.departments.usali_line end
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code);
end $function$
;
