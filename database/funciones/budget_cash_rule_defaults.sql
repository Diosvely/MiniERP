-- =====================================================================
-- erp.budget_cash_rule_defaults · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_cash_rule_defaults()
 RETURNS TABLE(concept text, sort integer, pay_rule text, days integer, pay_day integer, rate numeric, account text, party text, kind text)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  values
    ('sales',               1,  'days',       30,        null::int, 7.0,      '701',  'customers',       'collection'),
    ('purchases_food',      2,  'days',       60,        null,      0.0,      '601',  'suppliers',       'payment'),
    ('purchases_packaging', 3,  'days',       60,        null,      7.0,      '602',  'suppliers',       'payment'),
    ('purchases_other',     4,  'days',       60,        null,      7.0,      '601',  'suppliers',       'payment'),
    ('utilities',           5,  'days',       30,        null,      7.0,      '628',  'creditors',       'payment'),
    ('services',            6,  'days',       0,         null,      7.0,      '623',  'creditors',       'payment'),
    ('insurance',           7,  'days',       0,         null,      0.0,      '625',  'creditors',       'payment'),
    ('payroll_net',         8,  'month_end',  null::int, null,      0.0,      '640',  'staff',           'payment'),
    ('ss_employer',         9,  'next_month', null,      null,      32.03125, '642',  'social_security', 'payment'),
    ('ss_worker',           10, 'next_month', null,      null,      6.5,      '476',  'social_security', 'payment'),
    ('irpf',                11, 'quarter',    null,      20,        8.0,      '4751', 'tax_irpf',        'payment'),
    ('igic',                12, 'quarter',    null,      20,        0.0,      '4750', 'tax_igic',        'payment');
$function$
;
