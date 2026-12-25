-- =====================================================================
-- erp.virtual_card_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.virtual_card_preview(p_stay uuid, p_fee_pct numeric DEFAULT 1.5)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare s erp.stays; v_paid boolean;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_read(s.company_id) then raise exception 'Unknown stay'; end if;
  if s.collect_model <> 'virtual_card' then raise exception 'Stay % is not paid with a virtual card', s.code; end if;
  if p_fee_pct is null or p_fee_pct < 0 or p_fee_pct >= 100 then raise exception 'The bank fee goes from 0 to less than 100 %%'; end if;
  v_paid := s.invoice_id is not null and coalesce((select o.pending from erp.open_items(s.company_id, '9999-12-31') o where o.invoice_id = s.invoice_id), 0) <= 0;
  return erp.prepaid_compare(s.rooms * (s.check_out - s.check_in), coalesce(s.public_price, s.price), coalesce(s.commission_pct, 0), (select c.rate_pct from erp.tax_codes c where c.code = s.tax_code), p_fee_pct)
    || jsonb_build_object('stay_id', s.id, 'code', s.code, 'partner', (select b.name from erp.business_partners b where b.id = s.partner_id), 'check_in', s.check_in, 'check_out', s.check_out, 'status', s.status, 'charged', v_paid);
end $function$
;
