-- =====================================================================
-- erp.budget_case_assumptions · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_case_assumptions(p_case text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case p_case
    when 'tajinaste_rojo' then '{
      "growth": 3, "card_share": 65, "card_fee": 0.4, "invoice_days": [1, 16], "tax_rate": 25,
      "payroll": {"ss_share": 24.242424, "worker": 6.5, "irpf": 12},
      "families": [{"code": "FRE", "shrinkage": 2.285714}, {"code": "PAN", "shrinkage": 4.285714}, {"code": "ALI", "shrinkage": 0.729167}, {"code": "BEB", "shrinkage": 0.370370}, {"code": "DRO", "shrinkage": 0.833333}],
      "fixed": [{"name": "Personal", "name_en": "Staff", "kind": "payroll", "amount": 33000, "growth": 2},
                {"name": "Alquiler del local", "name_en": "Shop rent", "amount": 7500, "growth": 2, "tax": 7, "withholding": 19},
                {"name": "Limpieza y seguridad", "name_en": "Cleaning and security", "amount": 13000, "growth": 2, "tax": 7},
                {"name": "Luz", "name_en": "Electricity", "amount": 4500, "growth": 2, "tax": 3},
                {"name": "Mantenimiento", "name_en": "Maintenance", "amount": 4000, "growth": 2, "tax": 7},
                {"name": "Publicidad", "name_en": "Advertising", "amount": 3000, "growth": 2, "tax": 7},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 3000, "growth": 0}]}'::jsonb
    when 'malpais_cosmetica' then '{
      "price": 40, "cost": 16, "resale": 75, "tax": 7, "ship_cost": 9.52, "ship_taxed": 4, "purchase_day": 2, "purchase_days": 30, "tax_rate": 25,
      "payroll": {"ss_share": 24, "worker": 6.35, "irpf": 15},
      "channels": [{"code": "WEB", "kind": "own", "growth": 5, "returns": 8, "taxed": 30, "returns_taxed": 25, "shipping": 6, "fee_pct": 1.4, "fee_fixed": 0.25},
                   {"code": "MKT", "kind": "marketplace", "growth": 5, "returns": 12, "taxed": 20, "returns_taxed": 0, "shipping": 0, "fee_pct": 15, "fee_fixed": 0}],
      "fixed": [{"name": "Publicidad de la web", "name_en": "Web advertising", "amount": 9000, "growth": 0, "tax": 7},
                {"name": "Personal", "name_en": "Staff", "kind": "payroll", "amount": 12000, "growth": 2},
                {"name": "Alquiler del almacén", "name_en": "Warehouse rent", "amount": 2000, "growth": 2, "tax": 7, "withholding": 19},
                {"name": "Programa de la tienda", "name_en": "Store software", "amount": 500, "growth": 2, "tax": 7},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 800, "growth": 2}]}'::jsonb
    when 'cardon_azul' then '{
      "occupancy": 86, "adr": 115, "fb": 55, "fb_cost": 30, "commission": 3.72, "amenities": 1, "credit_share": 51.63, "credit_days": 60, "deposits": 25000,
      "tax": 7, "food_tax": 3, "food_day": 31, "food_days": 30, "tax_rate": 25, "payroll": {"ss_share": 24, "worker": 6.35, "irpf": 15},
      "fixed": [{"name": "Personal", "name_en": "Staff", "kind": "payroll", "amount": 157000, "growth": 3},
                {"name": "Energía", "name_en": "Energy", "amount": 22000, "growth": 2, "tax": 3},
                {"name": "Comidas de personal", "name_en": "Staff meals", "amount": 240, "per": "day", "growth": 0, "tax": 3, "days": 30},
                {"name": "Lavandería", "name_en": "Laundry", "amount": 6000, "growth": 2, "tax": 7},
                {"name": "Publicidad", "name_en": "Advertising", "amount": 6000, "growth": 2, "tax": 7},
                {"name": "Materiales de mantenimiento", "name_en": "Maintenance materials", "amount": 5000, "growth": 2, "tax": 7},
                {"name": "Asesoría y oficina", "name_en": "Advisers and office", "amount": 4000, "growth": 2, "tax": 7},
                {"name": "Menaje y lencería", "name_en": "Tableware and linen", "amount": 2000, "growth": 2, "tax": 7},
                {"name": "Invitaciones a clientes", "name_en": "Guest invitations", "amount": 500, "growth": 2, "tax": 3, "days": 30},
                {"name": "Seguros", "name_en": "Insurance", "amount": 2000, "growth": 0, "below": true},
                {"name": "Tributos locales", "name_en": "Local taxes", "amount": 1000, "growth": 0, "below": true},
                {"name": "Intereses del préstamo", "name_en": "Loan interest", "amount": 8000, "growth": 0, "below": true},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 40000, "growth": 0, "below": true}]}'::jsonb
    when 'mareta_alta' then '{
      "fees": [{"code": "IGPYME", "growth": 3}, {"code": "IGAUTO", "growth": 0}], "fee_days": 14, "hours": 200, "rate": 55, "realization": 95, "hour_days": 14, "tax": 7,
      "outlays": 0, "outlay_days": 30, "tax_rate": 25, "payroll": {"ss_share": 24, "worker": 6.35, "irpf": 15},
      "fixed": [{"name": "Personal", "name_en": "Staff", "kind": "payroll", "amount": 22400, "growth": 3},
                {"name": "Alquiler del despacho", "name_en": "Office rent", "amount": 1800, "growth": 2, "tax": 7, "withholding": 19},
                {"name": "Otros gastos del despacho", "name_en": "Other office costs", "amount": 700, "growth": 2, "tax": 7},
                {"name": "Programa de gestión", "name_en": "Office software", "amount": 400, "growth": 2, "tax": 7},
                {"name": "Seguro de responsabilidad civil", "name_en": "Liability insurance", "amount": 300, "growth": 2},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 400, "growth": 2}]}'::jsonb
    when 'jable_oscuro' then '{
      "collect_days": 60, "retention": 5, "sub_retention": 5, "materials_day": 5, "materials_days": 30, "sub_day": 31, "sub_days": 30, "tax": 7, "tax_rate": 25,
      "payroll": {"ss_share": 24, "worker": 6.35, "irpf": 15},
      "new_contracts": [{"code": "OBRAC", "name": "Obra C (nueva)", "name_en": "Contract C (new)", "price": 600000, "cost": 510000, "from": 4, "to": 12, "tax": 0, "materials": 30, "subcontract": 40}],
      "fixed": [{"name": "Personal de oficina", "name_en": "Office staff", "kind": "payroll", "amount": 60000, "per": "year", "growth": 0},
                {"name": "Alquiler de la oficina", "name_en": "Office rent", "amount": 12000, "per": "year", "growth": 0, "tax": 7, "withholding": 19},
                {"name": "Comisión del aval", "name_en": "Guarantee fee", "amount": 500, "per": "year", "growth": 0},
                {"name": "Amortización", "name_en": "Depreciation", "kind": "depreciation", "amount": 24000, "per": "year", "growth": 0}]}'::jsonb
  end;
$function$
;
