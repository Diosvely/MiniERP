-- =====================================================================
-- erp.prepaid_compare · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.prepaid_compare(p_nights integer, p_price numeric, p_commission_pct numeric, p_tax_pct numeric, p_fee_pct numeric)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with a as (select round(p_nights * p_price, 2) as sale, round(p_price * (1 - p_commission_pct / 100), 2) as net_price),
  b as (select a.*, round(p_nights * a.net_price, 2) as net, round(a.sale * p_commission_pct / 100, 2) as commission, round(a.sale * p_tax_pct / 100, 2) as sale_tax from a),
  c as (select b.*, round(b.net * p_tax_pct / 100, 2) as net_tax from b),
  d as (select c.*, round((c.net + c.net_tax) * p_fee_pct / 100, 2) as fee from c)
  select jsonb_build_object('nights', p_nights, 'price', p_price, 'net_price', d.net_price, 'commission_pct', p_commission_pct, 'fee_pct', p_fee_pct, 'tax_pct', p_tax_pct,
    'hotel', jsonb_build_object('revenue', d.sale, 'commission', d.commission, 'fee', 0, 'result', d.sale - d.commission, 'tax', d.sale_tax, 'invoice', d.sale + d.sale_tax, 'bank', d.sale + d.sale_tax - d.commission),
    'virtual_card', jsonb_build_object('revenue', d.net, 'commission', 0, 'fee', d.fee, 'result', d.net - d.fee, 'tax', d.net_tax, 'invoice', d.net + d.net_tax, 'bank', d.net + d.net_tax - d.fee)) from d;
$function$
;
