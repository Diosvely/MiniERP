-- =====================================================================
-- erp.bundle_split · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bundle_split(p_bundle uuid, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid; v_prices numeric[]; v_amounts numeric[];
begin
  select company_id into v_company from erp.bundles where id = p_bundle;
  if v_company is null or not erp.can_read(v_company) then raise exception 'Unknown bundle'; end if;
  select array_agg(standalone_price order by sort) into v_prices from erp.bundle_parts where bundle_id = p_bundle;
  v_amounts := erp.bundle_split_amounts(v_prices, p_amount);
  return (select jsonb_agg(jsonb_build_object('sort', bp.sort, 'name', bp.name, 'name_en', bp.name_en, 'account_id', bp.account_id,
            'account_no', g.account_no, 'price', bp.standalone_price, 'amount', v_amounts[bp.sort]) order by bp.sort)
          from erp.bundle_parts bp join erp.gl_accounts g on g.id = bp.account_id where bp.bundle_id = p_bundle);
end $function$
;
