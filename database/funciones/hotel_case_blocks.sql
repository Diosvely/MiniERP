-- =====================================================================
-- erp.hotel_case_blocks · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_case_blocks(e uuid, p_from date, p_days integer, p_seg text, p_prefix text, p_partner uuid, p_bundle text, p_price numeric, p_nights integer, p_with_a boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if p_with_a and p_nights / p_days > 0 then
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', p_prefix || '-' || to_char(p_from, 'YYMM') || '-1', 'segment', p_seg,
      'bundle', p_bundle, 'partner_id', p_partner, 'check_in', p_from, 'check_out', p_from + p_days, 'rooms', p_nights / p_days, 'price', p_price));
  end if;
  if p_nights % p_days > 0 then
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', p_prefix || '-' || to_char(p_from, 'YYMM') || '-2', 'segment', p_seg,
      'bundle', p_bundle, 'partner_id', p_partner, 'check_in', p_from, 'check_out', p_from + p_nights % p_days, 'rooms', 1, 'price', p_price));
  end if;
end $function$
;
