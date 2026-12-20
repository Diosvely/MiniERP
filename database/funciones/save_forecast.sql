-- =====================================================================
-- erp.save_forecast · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast   →   la vigente es la de 0125_management_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_forecast(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_cut date := (p->>'cutoff_date')::date; f jsonb; v_id uuid; n int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_cut is null then raise exception 'The cut-off date is required'; end if;
  f := erp.forecast_month(v_company, v_cut);
  insert into erp.forecast_runs (company_id, year, month, cutoff_date, result, budget_result, summary, created_by)
  values (v_company, (f->>'year')::int, (f->>'month')::int, v_cut, (f#>>'{rows,result,total}')::numeric,
          nullif(f#>>'{rows,result,budget}', '')::numeric, f - 'lines', auth.uid())
  returning id into v_id;
  insert into erp.forecast_lines (run_id, company_id, line_no, section, concept, account, product, quantity, amount, kind, source)
  select v_id, v_company, o, l->>'section', l->>'concept', l->>'account', l->>'product', nullif(l->>'quantity', '')::numeric,
         (l->>'amount')::numeric, l->>'kind', l->>'source'
  from jsonb_array_elements(f->'lines') with ordinality t(l, o);
  get diagnostics n = row_count;
  insert into erp.forecast_settings (company_id, cutoff_date) values (v_company, v_cut)
  on conflict (company_id) do update set cutoff_date = excluded.cutoff_date;
  return jsonb_build_object('id', v_id, 'lines', n, 'result', (f#>>'{rows,result,total}')::numeric);
end $function$
;
