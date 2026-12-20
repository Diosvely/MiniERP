-- =====================================================================
-- erp.fa_year_end_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_year_end_preview(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r jsonb := '[]'; a erp.financial_assets; st jsonb; ic jsonb; v_kind text; v_done boolean;
begin
  if not erp.can_read(p_company) then raise exception 'Financial assets not found (or no permission)'; end if;
  for a in select * from erp.financial_assets where company_id = p_company and status = 'active' and purchase_date <= p_date order by purchase_date, code loop
    st := erp.fa_state(a.id, p_date);
    v_kind := case a.category when 'amortized_cost' then 'interest' when 'trading' then 'fair_value' else 'impairment' end;
    v_done := exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.kind = v_kind and e.event_date = p_date);
    ic := null;
    if a.category = 'amortized_cost' and not v_done then
      begin ic := erp.fa_interest_calc(a.id, p_date); exception when others then ic := jsonb_build_object('error', sqlerrm); end;
    end if;
    r := r || jsonb_build_object('asset_id', a.id, 'code', a.code, 'name', a.name, 'category', a.category, 'instrument', a.instrument,
      'quantity', a.quantity, 'step', v_kind, 'done', v_done, 'state', st, 'interest', ic,
      'needs', case a.category when 'trading' then 'fair_value' when 'cost' then 'recoverable' else null end);
  end loop;
  return jsonb_build_object('date', p_date, 'assets', r,
    'pending', (select count(*) from jsonb_array_elements(r) x where not (x->>'done')::boolean));
end $function$
;
