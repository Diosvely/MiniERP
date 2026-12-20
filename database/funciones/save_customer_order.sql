-- =====================================================================
-- erp.save_customer_order · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast   →   la vigente es la de 0125_management_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_customer_order(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_prod uuid; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select id into v_prod from erp.cost_products where company_id = v_company and code = upper(btrim(p->>'product'));
  if v_prod is null then raise exception 'Unknown product: %', p->>'product'; end if;
  if nullif(btrim(p->>'order_no'), '') is null then raise exception 'The order number is required'; end if;
  if coalesce((p->>'boxes')::numeric, 0) <= 0 then raise exception 'The order needs its boxes'; end if;
  if (p->>'delivery_date') is null then raise exception 'The delivery date is required'; end if;
  if (p->>'partner_id') is not null and not exists (select 1 from erp.business_partners bp where bp.id = (p->>'partner_id')::uuid and bp.company_id = v_company) then
    raise exception 'Unknown customer';
  end if;
  insert into erp.customer_orders (company_id, order_no, partner_id, product_id, boxes, price, delivery_date, status, note)
  values (v_company, btrim(p->>'order_no'), (p->>'partner_id')::uuid, v_prod, (p->>'boxes')::numeric, coalesce((p->>'price')::numeric, 0),
          (p->>'delivery_date')::date, coalesce(p->>'status', 'confirmed'), p->>'note')
  on conflict (company_id, order_no, product_id) do update set partner_id = excluded.partner_id, boxes = excluded.boxes,
    price = excluded.price, delivery_date = excluded.delivery_date, status = excluded.status, note = excluded.note
  returning id into v_id;
  return v_id;
end $function$
;
