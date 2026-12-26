-- =====================================================================
-- erp.setup_hotel_departments · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.setup_hotel_departments(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare x record;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  for x in select * from (values ('HAB', 'Habitaciones', 'Rooms', 'operating', 'rooms', 10, 'rooms'),
                                 ('AYB', 'Alimentos y bebidas', 'Food and beverage', 'operating', 'food_beverage', 20, 'food_beverage'),
                                 ('ADM', 'Administración', 'Administration', 'undistributed', null, 30, 'admin_general'),
                                 ('COM', 'Comercial', 'Sales and marketing', 'undistributed', null, 40, 'sales_marketing'),
                                 ('MAN', 'Mantenimiento', 'Maintenance', 'undistributed', null, 50, 'property_maintenance'),
                                 ('ENE', 'Energía', 'Energy', 'undistributed', null, 60, 'utilities'),
                                 ('BAJ', 'Por debajo del GOP', 'Below GOP', 'below_gop', null, 90, null)) t(code, name, name_en, kind, role, sort, line) loop
    perform erp.save_department(jsonb_build_object('company_id', p_company, 'code', x.code, 'name', x.name, 'name_en', x.name_en,
      'kind', x.kind, 'role', x.role, 'sort', x.sort, 'usali_line', x.line))
    where not exists (select 1 from erp.departments d where d.company_id = p_company and d.code = x.code);
  end loop;
  return jsonb_build_object('departments', (select count(*) from erp.departments where company_id = p_company));
end $function$
;
