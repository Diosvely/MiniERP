-- =====================================================================
-- erp.save_cash_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances   →   la vigente es la de 0103_treasury_accounts_transfers_advances
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_cash_account(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_acc     erp.gl_accounts;
  v_kind    text := coalesce(p->>'kind', 'bank');
  v_id      uuid;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to change this company'; end if;
  select * into v_acc from erp.gl_accounts where company_id = v_company and account_no = btrim(p->>'account_no') and account_type = 'posting';
  if not found then raise exception 'Account % does not exist', coalesce(p->>'account_no', ''); end if;
  if v_kind not in ('cash', 'bank', 'credit_line') then raise exception 'Invalid cash account type: %', v_kind; end if;
  if v_acc.account_no !~ (case v_kind when 'cash' then '^57[01]' when 'bank' then '^57[2-5]' else '^5201' end) then
    raise exception 'Account % cannot be a %', v_acc.account_no,
      case v_kind when 'cash' then 'cash account (570 or 571)' when 'bank' then 'bank account (572 to 575)' else 'credit line (5201)' end;
  end if;
  if coalesce((p->>'limit_amount')::numeric, 0) < 0 then raise exception 'The limit cannot be negative'; end if;
  insert into erp.cash_accounts (company_id, gl_account_id, kind, bank_name, iban, limit_amount, active)
  values (v_company, v_acc.id, v_kind, nullif(btrim(p->>'bank_name'), ''), nullif(upper(replace(p->>'iban', ' ', '')), ''),
          coalesce((p->>'limit_amount')::numeric, 0), coalesce((p->>'active')::boolean, true))
  on conflict (gl_account_id) do update set kind = excluded.kind, bank_name = excluded.bank_name, iban = excluded.iban,
    limit_amount = excluded.limit_amount, active = excluded.active
  returning id into v_id;
  return v_id;
end $function$
;
