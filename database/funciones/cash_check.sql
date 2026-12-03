-- =====================================================================
-- erp.cash_check · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances 0104_treasury_forecast   →   la vigente es la de 0104_treasury_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cash_check(p_company uuid, p_account_no text, p_date date, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_acc erp.gl_accounts; v_ca erp.cash_accounts; v_bal numeric; v_after numeric; v_kind text; v_mode text;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed'; end if;
  select * into v_acc from erp.gl_accounts where company_id = p_company and account_no = p_account_no;
  if not found then return null; end if;
  select * into v_ca from erp.cash_accounts where gl_account_id = v_acc.id;
  select control_mode into v_mode from erp.companies where id = p_company;
  v_kind := coalesce(v_ca.kind, case when v_acc.account_no ~ '^57[01]' then 'cash' else 'bank' end);
  v_bal := erp.cash_balance(v_acc.id, p_date);
  v_after := v_bal - coalesce(p_amount, 0);
  return jsonb_build_object('balance', v_bal, 'after', v_after, 'kind', v_kind, 'limit', coalesce(v_ca.limit_amount, 0),
    'mode', v_mode,
    'blocked', v_kind = 'cash' and v_after < -0.005 and v_acc.block_inverse_balance and v_mode = 'strict',
    'warning', case when v_kind = 'cash' and v_after < -0.005 then 'cash_negative'
                    when v_kind <> 'cash' and v_after < -coalesce(v_ca.limit_amount, 0) - 0.005 then 'over_limit' end);
end $function$
;
