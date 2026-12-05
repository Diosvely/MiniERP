-- =====================================================================
-- erp.fs_opening · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0108_opening_balance   →   la vigente es la de 0108_opening_balance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fs_opening(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date, p_drafts boolean DEFAULT false, p_model text DEFAULT 'pymes'::text)
 RETURNS TABLE(code text, parent text, sort integer, level integer, label text, label_en text, is_total boolean, amount numeric, amount_opening numeric, amount_close_prev numeric, opening_entries integer, prev_closed boolean)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
#variable_conflict use_column
declare
  v_open   jsonb;
  v_was    text := coalesce(nullif(current_setting('erp.fs_opening', true), ''), 'off');
  v_n      integer;
  v_closed boolean;
begin
  -- La apertura: el mismo Balance, solo con los asientos de apertura del ejercicio (completo, sin fecha)
  perform set_config('erp.fs_opening', 'on', true);
  select jsonb_object_agg(f.code, f.amount) into v_open
  from erp.financial_statement(p_company, p_year, 'balance', null, p_drafts, p_model) f;
  perform set_config('erp.fs_opening', v_was, true);

  select count(*)::int into v_n
  from erp.journal_entries e join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where fy.company_id = p_company and fy.year = p_year and e.entry_type = 'opening'
    and erp.counts_in_reports(e.status, e.id) and erp.can_report(p_company);
  select fy.status = 'closed' into v_closed from erp.fiscal_years fy
  where fy.company_id = p_company and fy.year = p_year - 1 and erp.can_report(p_company);

  -- Hoy (o a la fecha) y, en «anterior», el cierre del año anterior: lo de siempre del Balance
  return query
  select f.code, f.parent, f.sort, f.level, f.label, f.label_en, f.is_total,
         f.amount, coalesce((v_open ->> f.code)::numeric, 0), f.amount_prev, coalesce(v_n, 0), coalesce(v_closed, false)
  from erp.financial_statement(p_company, p_year, 'balance', p_to_date, p_drafts, p_model) f;
end $function$
;
