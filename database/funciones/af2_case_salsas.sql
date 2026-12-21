-- =====================================================================
-- erp.af2_case_salsas · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0129_fixed_assets_leasing 0130_foreign_currency   →   la vigente es la de 0130_foreign_currency
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.af2_case_salsas(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  dealer_c uuid; dealer_d uuid; lessor uuid; f uuid; gas uuid; v_loan jsonb; v_inv jsonb; k int;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.loans where company_id = e and kind = 'leasing') then return; end if;
  if not exists (select 1 from erp.financial_assets where company_id = e and code = 'ACC-01') then return; end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '21800001') then
    perform erp.create_posting_account(e, '21800001', 'Furgoneta refrigerada (leasing)');
  end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '21300003') then
    perform erp.create_posting_account(e, '21300003', 'Carretilla elevadora de gasoil');
  end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '21300004') then
    perform erp.create_posting_account(e, '21300004', 'Carretilla elevadora eléctrica');
  end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '21300005') then
    perform erp.create_posting_account(e, '21300005', 'Maquinaria de Salsas del Barranco');
  end if;
  select partner_id into dealer_c from erp.create_partner(e, 'creditor', 'Carretillas Ficticias del Sur SL', 'B38108080');
  select partner_id into dealer_d from erp.create_partner(e, 'debtor',   'Carretillas Ficticias del Sur SL', 'B38108080');
  select partner_id into lessor   from erp.create_partner(e, 'creditor', 'Arrendamientos Financieros Ficticios SA', 'A38109096');

  -- 43. La carretilla de gasoil (usada), a crédito
  f := erp.case_invoice(e, 'purchase', dealer_c, '2026-06-01', 'CFS-0601', 'Carretilla elevadora de gasoil (usada)',
         '[{"account_no": "21300003", "amount": 9000, "tax_code": "IGIC7", "description": "Carretilla elevadora de gasoil (usada)"}]');
  select asset_id into gas from erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Carretilla elevadora de gasoil (usada)',
    'asset_account_no', '21300003', 'cost', 9000, 'useful_life_months', 60, 'start_date', '2026-06-01', 'acquisition_date', '2026-06-01', 'invoice_id', f));
  perform erp.case_mark(e, 43);

  -- 44. El leasing de la furgoneta (al tipo del contrato; la opción de compra es casi segura)
  v_loan := erp.loan_create(jsonb_build_object('company_id', e, 'kind', 'leasing', 'description', 'Furgoneta refrigerada (leasing)',
    'lender', 'Arrendamientos Financieros Ficticios SA', 'lender_type', 'bank', 'fair_value', 30000, 'instalment', 672.02,
    'periods', 48, 'frequency', 12, 'purchase_option', 1000, 'rate', 5, 'rate_basis', 'contract', 'start_date', '2026-07-01',
    'asset_account_no', '21800001', 'asset_name', 'Furgoneta refrigerada (leasing)', 'useful_life_months', 96,
    'classification', jsonb_build_object('transfers_ownership', false, 'option_certain', true, 'major_part', false,
                                         'term_months', 48, 'life_months', 96)));
  perform erp.case_mark(e, 44);

  -- 45. Las cuotas de julio a diciembre: la factura de la entidad y su pago
  for k in 1 .. 6 loop
    v_inv := erp.loan_instalment_invoice(jsonb_build_object('loan_id', v_loan->>'loan_id', 'partner_id', lessor,
      'external_document_no', 'AFF-2026-' || lpad(k::text, 2, '0'), 'tax_code', 'IGIC7'));
    perform erp.case_payment(e, 'payment', lessor, (v_inv->>'date')::date, (v_inv->>'invoice_id')::uuid);
  end loop;
  perform erp.case_mark(e, 45);

  -- 46. La compra de «Salsas del Barranco» (ficticia), a pagar en 2027
  perform erp.business_combination(jsonb_build_object('company_id', e, 'date', '2026-10-01', 'seller', 'Salsas del Barranco (ficticia)',
    'price', 15000, 'assets', jsonb_build_array(jsonb_build_object('name', 'Maquinaria de Salsas del Barranco', 'asset_account_no', '21300005',
      'fair_value', 11000, 'useful_life_months', 60))));
  perform erp.case_mark(e, 46);

  -- 47. La permuta de la carretilla (comercial: de gasoil a eléctrica cambian los costes y los flujos)
  perform erp.asset_exchange(jsonb_build_object('asset_id', gas, 'date', '2026-11-01', 'commercial', true, 'fair_value_given', 7000,
    'cash_paid', 6000, 'tax_code', 'IGIC7', 'new_name', 'Carretilla elevadora eléctrica (nueva)', 'new_asset_account_no', '21300004',
    'useful_life_months', 120, 'creditor_id', dealer_c, 'debtor_id', dealer_d, 'external_document_no', 'CFS-1101'));
  perform erp.case_mark(e, 47);
  -- v0.91.0 · 50 a 54. La moneda extranjera (§3 del diseño v0.91.0)
  perform erp.fx_case_salsas(e);
end $function$
;
