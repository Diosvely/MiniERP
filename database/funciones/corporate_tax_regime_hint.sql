-- =====================================================================
-- erp.corporate_tax_regime_hint · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0057_corporate_tax 0098_regime_hint_annualized 0100_regime_new_company_and_partner_guard   →   la vigente es la de 0100_regime_new_company_and_partner_guard
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.corporate_tax_regime_hint(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare v_fy erp.fiscal_years; v_basis_fy erp.fiscal_years; v_basis numeric; v_by int; v_start date; v_days int;
        v_annual boolean := false;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'No fiscal year % in this company', p_year; end if;
  -- La cifra del año anterior; sin año anterior (sociedad nueva), la de su primer período (art. 101.2 LIS)
  select * into v_basis_fy from erp.fiscal_years where company_id = p_company and year = p_year - 1;
  if not found then v_basis_fy := v_fy; end if;
  v_basis := erp.net_turnover(p_company, v_basis_fy.id); v_by := v_basis_fy.year;
  -- El período impositivo de ese año, si se guardó uno más corto (v0.60.9, AF-27); si está fuera del ejercicio, se
  -- ignora (v0.60.11, SEG-32)
  select r.period_start into v_start from erp.corporate_tax_returns r
  where r.company_id = p_company and r.fiscal_year_id = v_basis_fy.id and r.period_start is not null
  order by r.created_at desc limit 1;
  if v_start is not null and (v_start < v_basis_fy.starting_date or v_start > v_basis_fy.ending_date) then
    v_start := null;
  end if;
  v_days := least((v_basis_fy.ending_date - coalesce(v_start, v_basis_fy.starting_date)) + 1, 365);
  -- Menos de un año: se eleva al año (art. 101.2 LIS, 2.ª frase; v0.60.11, AF-33, también para la sociedad nueva)
  if v_days < 365 and v_basis <> 0 then
    v_basis := round(v_basis * 365 / v_days, 2);
    v_annual := true;
  end if;
  return jsonb_build_object('turnover', v_basis, 'basis_year', v_by, 'basis_days', v_days, 'annualized', v_annual,
    'suggested', case when v_basis < 1000000 then 'micro' when v_basis < 10000000 then 'erd' else 'general' end,
    'is_erd', v_basis < 10000000, 'is_micro', v_basis < 1000000);
end $function$
;
