-- =====================================================================
-- erp.fa_overview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_overview(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  if not erp.can_read(p_company) then raise exception 'Financial assets not found (or no permission)'; end if;
  return jsonb_build_object('assets', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', a.id, 'code', a.code, 'name', a.name, 'instrument', a.instrument, 'category', a.category, 'purchase_date', a.purchase_date,
      'quantity', a.quantity, 'price', a.price, 'costs', a.costs, 'nominal', a.nominal, 'coupon_rate', a.coupon_rate,
      'maturity_date', a.maturity_date, 'initial_value', a.initial_value, 'effective_rate', a.effective_rate, 'status', a.status,
      'sold_date', a.sold_date, 'account_no', g.account_no, 'state', erp.fa_state(a.id),
      'events', coalesce((select jsonb_agg(jsonb_build_object('kind', e.kind, 'date', e.event_date, 'amount', e.amount,
                            'gross_change', e.gross_change, 'accrued_change', e.accrued_change, 'impairment_change', e.impairment_change,
                            'cash', e.cash, 'withholding', e.withholding, 'pnl', e.pnl, 'detail', e.detail,
                            'entry_no', j.entry_no, 'year', fy.year) order by e.event_date, e.created_at)
                          from erp.financial_asset_events e left join erp.journal_entries j on j.id = e.entry_id
                          left join erp.fiscal_years fy on fy.id = j.fiscal_year_id where e.asset_id = a.id), '[]'),
      'schedule', case when a.category = 'amortized_cost' then (select jsonb_agg(to_jsonb(s) order by s.year) from erp.fa_schedule(a.id) s) end)
      order by a.purchase_date, a.code)
    from erp.financial_assets a join erp.gl_accounts g on g.id = a.account_id where a.company_id = p_company), '[]'));
end $function$
;
