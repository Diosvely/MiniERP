-- =====================================================================
-- erp.fs_multi_year · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0109_horizontal_cycle_nof   →   la vigente es la de 0109_horizontal_cycle_nof
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fs_multi_year(p_company uuid, p_statement text, p_last_year integer, p_years integer DEFAULT 5, p_model text DEFAULT 'pymes'::text)
 RETURNS TABLE(year integer, code text, parent text, sort integer, level integer, label text, label_en text, is_total boolean, amount numeric)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
#variable_conflict use_column
declare y integer;
begin
  for y in
    select fy.year from erp.fiscal_years fy
    where fy.company_id = p_company and fy.year <= p_last_year and erp.can_report(p_company)
    order by fy.year desc limit greatest(1, least(coalesce(p_years, 5), 5))
  loop
    return query
    select y, f.code, f.parent, f.sort, f.level, f.label, f.label_en, f.is_total, f.amount
    from erp.financial_statement(p_company, y, p_statement, null, false, p_model) f;
  end loop;
end $function$
;
