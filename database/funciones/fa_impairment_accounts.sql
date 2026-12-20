-- =====================================================================
-- erp.fa_impairment_accounts · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0128_financial_assets   →   la vigente es la de 0128_financial_assets
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fa_impairment_accounts(p erp.financial_assets, OUT allowance uuid, OUT loss uuid, OUT reversal uuid)
 RETURNS record
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  allowance := case when p.instrument = 'equity'
    then erp.adjust_account(p.company_id, '296', 'Deterioro de valor de participaciones en el patrimonio neto a largo plazo')
    else erp.adjust_account(p.company_id, '297', 'Deterioro de valor de valores representativos de deuda a largo plazo') end;
  loss := erp.adjust_account(p.company_id, '696', 'Pérdidas por deterioro de participaciones y valores representativos de deuda a largo plazo');
  reversal := erp.adjust_account(p.company_id, '796', 'Reversión del deterioro de participaciones y valores representativos de deuda a largo plazo');
end $function$
;
