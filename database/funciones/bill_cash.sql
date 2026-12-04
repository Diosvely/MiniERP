-- =====================================================================
-- erp.bill_cash · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_cash(p_company uuid, p_no text)
 RETURNS erp.gl_accounts
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.gl_accounts;
begin
  select * into v from erp.gl_accounts where company_id = p_company and account_no = btrim(p_no) and account_type = 'posting';
  if not found or left(v.account_no, 2) <> '57' then raise exception 'Choose a cash or bank account (57)'; end if;
  if v.blocked then raise exception 'Account % is blocked', v.account_no; end if;
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v.id and not ca.active) then
    raise exception 'Cash account % is closed', v.account_no;
  end if;
  return v;
end $function$
;
