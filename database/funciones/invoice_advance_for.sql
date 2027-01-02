-- =====================================================================
-- erp.invoice_advance_for · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.invoice_advance_for(p jsonb)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v text := nullif(btrim(p->>'advance_for'), '');
begin
  if not erp.invoice_is_advance(p) then return null; end if;
  if nullif(p->>'corrected_invoice_id', '') is not null then return (select i.advance_for from erp.invoices i where i.id = (p->>'corrected_invoice_id')::uuid); end if;
  if not exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) x join erp.tax_codes c on c.code = x->>'tax_code'
                 where c.rate_category in ('intra_eu', 'intra_eu_acquisition')) then return null; end if;
  if v is not null and v not in ('goods', 'services') then raise exception 'An advance is for goods or for services, not for %', v; end if;
  return coalesce(v, case when exists (select 1 from jsonb_array_elements(p->'lines') x where x->>'account_no' like '209%') then 'services' else 'goods' end);
end $function$
;
