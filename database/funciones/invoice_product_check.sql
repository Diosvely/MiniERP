-- =====================================================================
-- erp.invoice_product_check · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast   →   la vigente es la de 0125_management_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.invoice_product_check(p_invoice uuid, p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
AS $function$
declare v_inv erp.invoices; x jsonb; i int := 0;
begin
  select * into v_inv from erp.invoices where id = p_invoice;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    i := i + 1;
    continue when nullif(btrim(x->>'product'), '') is null;
    if v_inv.invoice_type <> 'sale' then raise exception 'Only issued invoices sell a product'; end if;
    if not exists (select 1 from erp.cost_products cp where cp.company_id = v_inv.company_id and cp.code = upper(btrim(x->>'product'))) then
      raise exception 'Unknown product: %', x->>'product';
    end if;
    if coalesce(nullif(x->>'quantity', '')::numeric, 0) <= 0 then raise exception 'Line %: the product needs its boxes', i; end if;
  end loop;
end $function$
;
