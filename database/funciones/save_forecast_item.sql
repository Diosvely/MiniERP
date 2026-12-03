-- =====================================================================
-- erp.save_forecast_item · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0104_treasury_forecast   →   la vigente es la de 0104_treasury_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_forecast_item(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid := nullif(p->>'id', '')::uuid; v_repeat text;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to change this company'; end if;
  if nullif(p->>'item_date', '') is null then raise exception 'The forecast item date is required'; end if;
  if coalesce((p->>'amount')::numeric, 0) = 0 then raise exception 'The forecast item amount cannot be zero'; end if;
  if btrim(coalesce(p->>'description', '')) = '' then raise exception 'Write what the forecast item is'; end if;
  v_repeat := coalesce(nullif(p->>'repeat', ''), 'none');
  if v_repeat not in ('none', 'weekly', 'monthly') then raise exception 'Invalid repetition: %', v_repeat; end if;
  if v_id is null then
    insert into erp.cash_forecast_items (company_id, item_date, amount, description, repeat, repeat_until)
    values (v_company, (p->>'item_date')::date, (p->>'amount')::numeric, btrim(p->>'description'), v_repeat,
            case when v_repeat = 'none' then null else nullif(p->>'repeat_until', '')::date end)
    returning id into v_id;
  else
    update erp.cash_forecast_items set item_date = (p->>'item_date')::date, amount = (p->>'amount')::numeric,
           description = btrim(p->>'description'), repeat = v_repeat,
           repeat_until = case when v_repeat = 'none' then null else nullif(p->>'repeat_until', '')::date end
    where id = v_id and company_id = v_company;
    if not found then raise exception 'Forecast item not found (or no permission)'; end if;
  end if;
  return v_id;
end $function$
;
