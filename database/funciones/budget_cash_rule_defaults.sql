-- =====================================================================
-- erp.budget_cash_rule_defaults · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget 0125_management_forecast   →   la vigente es la de 0125_management_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash_rule_defaults()
 RETURNS TABLE(concept text, sort integer, pay_rule text, days integer, pay_day integer, rate numeric, account text, party text, kind text)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  values
    ('sales',               1,  'days',       30,        null::int, 7.0,      '701',  'customers',       'collection'),
    ('purchases_fresh',     2,  'days',       30,        null,      0.0,      '601',  'suppliers',       'payment'),
    ('purchases_food',      3,  'days',       60,        null,      0.0,      '601',  'suppliers',       'payment'),
    ('purchases_packaging', 4,  'days',       60,        null,      7.0,      '602',  'suppliers',       'payment'),
    ('purchases_other',     5,  'days',       60,        null,      7.0,      '601',  'suppliers',       'payment'),
    ('utilities',           6,  'days',       30,        null,      7.0,      '628',  'creditors',       'payment'),
    ('services',            7,  'days',       0,         null,      7.0,      '623',  'creditors',       'payment'),
    ('insurance',           8,  'days',       0,         null,      0.0,      '625',  'creditors',       'payment'),
    ('payroll_net',         9,  'month_end',  null::int, null,      0.0,      '640',  'staff',           'payment'),
    ('ss_employer',         10, 'next_month', null,      null,      32.03125, '642',  'social_security', 'payment'),
    ('ss_worker',           11, 'next_month', null,      null,      6.5,      '476',  'social_security', 'payment'),
    ('irpf',                12, 'quarter',    null,      20,        8.0,      '4751', 'tax_irpf',        'payment'),
    ('igic',                13, 'quarter',    null,      20,        0.0,      '4750', 'tax_igic',        'payment');
$function$
;
