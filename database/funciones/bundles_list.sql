-- =====================================================================
-- erp.bundles_list · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bundles_list(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case when erp.can_read(p_company) then coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'code', b.code, 'name', b.name,
    'name_en', b.name_en, 'stays', (select count(*) from erp.stays s where s.bundle_id = b.id),
    'example_night', (select s.price from erp.stays s where s.bundle_id = b.id order by s.check_in, s.code limit 1),
    'example_stay', (select max(s.rooms * (s.check_out - s.check_in) * s.price) from erp.stays s where s.bundle_id = b.id),
    'parts', (select jsonb_agg(jsonb_build_object('sort', bp.sort, 'name', bp.name, 'name_en', bp.name_en, 'account_no', g.account_no,
                'account_name', g.name, 'price', bp.standalone_price) order by bp.sort)
              from erp.bundle_parts bp join erp.gl_accounts g on g.id = bp.account_id where bp.bundle_id = b.id)) order by b.code)
    from erp.bundles b where b.company_id = p_company), '[]'::jsonb) end;
$function$
;
