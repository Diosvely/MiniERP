-- =====================================================================
-- erp.save_intermediary · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_intermediary(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_name text := btrim(p->>'name');
  v_kind text := coalesce(nullif(btrim(p->>'kind'), ''), 'marketplace');
  v_pct numeric := coalesce(nullif(btrim(p->>'commission_pct'), '')::numeric, 0);
  v erp.payment_intermediaries; v_partner uuid; v_acc uuid; v_com uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Intermediary code: up to 8 letters or digits'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the intermediary'; end if;
  if v_kind not in ('marketplace', 'delivery', 'other') then raise exception 'Invalid kind of intermediary: %', v_kind; end if;
  if v_pct < 0 or v_pct >= 100 then raise exception 'The commission is a percentage from 0 to 99.999'; end if;
  select * into v from erp.payment_intermediaries where company_id = v_company and code = v_code;
  if v.id is not null then
    update erp.payment_intermediaries set name = v_name, kind = v_kind, commission_pct = v_pct where id = v.id;
    return jsonb_build_object('id', v.id, 'code', v_code, 'account_no', (select account_no from erp.gl_accounts where id = v.account_id));
  end if;
  select partner_id into v_partner from erp.create_partner(v_company, 'debtor', v_name, nullif(btrim(p->>'vat_no'), ''));
  select gl_account_id into v_acc from erp.business_partners where id = v_partner;
  v_com := erp.retail_account(v_company, p->>'commission_account_no', '623', left('Comisiones · ' || v_name, 60));
  insert into erp.payment_intermediaries (company_id, code, name, kind, commission_pct, partner_id, account_id, commission_account_id)
  values (v_company, v_code, v_name, v_kind, v_pct, v_partner, v_acc, v_com) returning * into v;
  return jsonb_build_object('id', v.id, 'code', v_code, 'account_no', (select account_no from erp.gl_accounts where id = v_acc));
end $function$
;
