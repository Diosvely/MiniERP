-- =====================================================================
-- erp.tg_cash_account_default · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances   →   la vigente es la de 0103_treasury_accounts_transfers_advances
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tg_cash_account_default()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if new.account_type = 'posting' and new.account_no ~ '^57[0-5]' then
    insert into erp.cash_accounts (company_id, gl_account_id, kind)
    values (new.company_id, new.id, case when new.account_no ~ '^57[01]' then 'cash' else 'bank' end)
    on conflict (gl_account_id) do nothing;
  end if;
  return new;
end $function$
;
