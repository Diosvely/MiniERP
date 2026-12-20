-- =====================================================================
-- erp.fa_case_salsas · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets 0129_fixed_assets_leasing   →   la vigente es la de 0129_fixed_assets_leasing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_case_salsas(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_part uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.financial_assets where company_id = e) then return; end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '57200001') then return; end if;
  v_part := erp.fa_post_purchase(jsonb_build_object('company_id', e, 'code', 'PART-01', 'instrument', 'equity', 'category', 'cost',
    'name', 'Participación del 5 % en Envases Ficticios del Teide, S. L. (no cotiza)',
    'purchase_date', '2026-06-01', 'price', 3000, 'costs', 0, 'cash_account_no', '57200001'));
  perform erp.case_mark(e, 38);
  perform erp.fa_post_dividend(jsonb_build_object('asset_id', v_part, 'date', '2026-06-15', 'amount', 120, 'withholding_pct', 19,
    'pre_acquisition', true, 'profits_year', 2025, 'cash_account_no', '57200001'));
  perform erp.case_mark(e, 39);
  perform erp.fa_post_purchase(jsonb_build_object('company_id', e, 'code', 'BONO-29', 'instrument', 'debt', 'category', 'amortized_cost',
    'name', 'Bono a 3 años de Energía Ficticia del Atlántico, S. A.',
    'purchase_date', '2026-07-01', 'price', 4750, 'costs', 50, 'nominal', 5000, 'coupon_rate', 3, 'maturity_date', '2029-06-30',
    'cash_account_no', '57200001'));
  perform erp.case_mark(e, 40);
  perform erp.fa_post_purchase(jsonb_build_object('company_id', e, 'code', 'ACC-01', 'instrument', 'equity', 'category', 'trading',
    'name', 'Acciones de Puertos Ficticios de Canarias, S. A. (cotizan)',
    'purchase_date', '2026-10-01', 'quantity', 500, 'unit_price', 10, 'costs', 15, 'cash_account_no', '57200001'));
  perform erp.case_mark(e, 41);
  -- v0.90.0 · 43 a 47. El inmovilizado del segundo semestre (§3 del diseño v0.90.0)
  perform erp.af2_case_salsas(e);
end $function$
;
