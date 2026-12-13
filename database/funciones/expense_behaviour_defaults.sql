-- =====================================================================
-- erp.expense_behaviour_defaults · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0114_contribution_margin 0115_budget   →   la vigente es la de 0115_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.expense_behaviour_defaults()
 RETURNS TABLE(scope text, prefix text, behavior text, label text, label_en text)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  values
    ('factory', '6',   'variable', 'Otros gastos de fábrica',                      'Other factory costs'),
    ('factory', '60',  'variable', 'Compras de materiales',                        'Purchases of materials'),
    ('factory', '621', 'fixed',    'Arrendamientos (alquiler de la nave)',         'Leases (factory rent)'),
    ('factory', '625', 'fixed',    'Primas de seguros',                            'Insurance premiums'),
    ('factory', '628', 'variable', 'Suministros (agua, energía)',                  'Utilities (water, energy)'),
    ('factory', '64',  'fixed',    'Gastos de personal (mano de obra)',            'Staff costs (labour)'),
    ('factory', '68',  'fixed',    'Amortizaciones',                               'Depreciation'),
    ('admin',   '6',   'fixed',    'Gastos de administración y venta',             'Administration and sales costs'),
    ('admin',   '624', 'variable', 'Transportes (portes de venta)',                'Transport (outbound freight)');
$function$
;
