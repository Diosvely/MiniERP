-- =====================================================================
-- erp.fa_open · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_open(p_asset uuid, p_date date)
 RETURNS erp.financial_assets
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.financial_assets; v_last date;
begin
  select * into v from erp.financial_assets where id = p_asset for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Financial asset not found (or no permission)'; end if;
  if p_date is null then raise exception 'The date is required'; end if;
  if v.status <> 'active' then raise exception 'The financial asset % has already been sold', v.code; end if;
  select max(event_date) into v_last from erp.financial_asset_events where asset_id = v.id;
  if p_date < coalesce(v_last, v.purchase_date) then
    raise exception 'The date cannot be earlier than the last step of the asset (%)', coalesce(v_last, v.purchase_date);
  end if;
  return v;
end $function$
;
