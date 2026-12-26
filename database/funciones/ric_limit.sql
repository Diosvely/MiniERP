-- =====================================================================
-- erp.ric_limit · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.ric_limit(p_company uuid, p_year integer, p_dividend numeric DEFAULT 0, p_legal numeric DEFAULT NULL::numeric, p_rate numeric DEFAULT NULL::numeric, p_amount numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_co erp.companies; v_fy erp.fiscal_years; g jsonb; c jsonb; v_ric numeric; v_base numeric; r0 jsonb; r jsonb; x numeric; y numeric; i int := 0; v_limit numeric; v_by text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select * into v_co from erp.companies where id = p_company;
  if v_co.tax_territory <> 'canary_islands' then raise exception 'The RIC is only for profit earned in the Canary Islands'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'No fiscal year % in this company', p_year; end if;
  if coalesce(p_dividend, 0) < 0 or p_legal < 0 or p_amount < 0 then raise exception 'The dividend, the legal reserve and the allocation cannot be negative'; end if;
  if p_rate not between 0 and 100 then raise exception 'The tax rate goes from 0 to 100'; end if;
  g := erp.corporate_tax_calc(p_company, p_year);
  select coalesce(sum((a->>'amount')::numeric), 0) into v_ric from jsonb_array_elements(g->'adjustments') a where a->>'origin' = 'ric' and (a->>'included')::boolean;
  v_base := (g->>'base_before_losses')::numeric + v_ric;   -- la base antes de la RIC
  c := jsonb_build_object('year', p_year, 'days', g->'period_days', 'regime', g->'regime', 'rate', p_rate, 'base', v_base, 'profit', g->'pre_tax_result',
    'other_tax', (g->>'deferred_tax')::numeric + (g->>'equity_tax_effect')::numeric, 'dividend', round(coalesce(p_dividend, 0), 2), 'legal', round(p_legal, 2), 'form', v_co.legal_form,
    'capital', erp.equity_bal(p_company, '100', v_fy.ending_date), 'reserve', erp.equity_bal(p_company, '112', v_fy.ending_date),
    'prior_losses', greatest(-erp.equity_bal(p_company, '121', v_fy.ending_date), 0), 'tax_losses', g->'losses_available');
  r0 := erp.ric_figures(c, 0);
  -- el círculo: más RIC, menos impuesto; menos impuesto, más beneficio que se queda; y más tope. Cada vuelta añade menos que la anterior
  x := least(greatest((r0->>'undistributed')::numeric, 0) * 0.90, greatest(v_base, 0));
  loop
    y := least(greatest((erp.ric_figures(c, x)->>'undistributed')::numeric, 0) * 0.90, greatest(v_base, 0)); i := i + 1;
    exit when abs(y - x) < 0.0005 or i >= 60;
    x := y;
  end loop;
  v_limit := trunc(y, 2);
  -- los redondeos al céntimo: el mayor importe que cumple la condición con sus propias cifras
  while v_limit > 0 and v_limit > least((erp.ric_figures(c, v_limit)->>'cap')::numeric, v_base) loop v_limit := v_limit - 0.01; end loop;
  while v_limit + 0.01 <= least((erp.ric_figures(c, v_limit + 0.01)->>'cap')::numeric, v_base) loop v_limit := v_limit + 0.01; end loop;
  v_by := case when v_limit <= 0 then 'none' when v_limit = v_base then 'base' else 'profit' end;
  r := erp.ric_figures(c, v_limit);
  return jsonb_build_object('year', p_year, 'year_status', v_fy.status, 'tax_status', g->'status', 'regime', g->'regime', 'rate', coalesce(p_rate, (g->>'deferred_rate')::numeric), 'profit', g->'pre_tax_result',
    'base', v_base, 'capital', c->'capital', 'legal_before', c->'reserve', 'prior_losses', c->'prior_losses', 'other_tax', c->'other_tax', 'legal_auto', p_legal is null,
    'without', r0, 'limit', v_limit, 'limited_by', v_by, 'rounds', i, 'at_limit', r,
    'chosen', case when p_amount is not null then erp.ric_figures(c, round(p_amount, 2)) || jsonb_build_object('saving', (r0->>'tax')::numeric - (erp.ric_figures(c, round(p_amount, 2))->>'tax')::numeric, 'ok', round(p_amount, 2) <= v_limit) end);
end $function$
;
