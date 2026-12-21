-- =====================================================================
-- erp.retail_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.retail_account(p_company uuid, p_no text, p_prefix text, p_name text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.gl_accounts; v_no text;
begin
  v_no := nullif(btrim(p_no), '');
  if v_no is not null then
    select * into v from erp.gl_accounts where company_id = p_company and account_no = v_no;
    if found then
      if v.account_type <> 'posting' or v.account_no not like p_prefix || '%' then
        raise exception 'Account % must be a % subaccount', v_no, p_prefix;
      end if;
      return v.id;
    end if;
    if v_no not like p_prefix || '%' then raise exception 'Account % must be a % subaccount', v_no, p_prefix; end if;
    perform erp.create_posting_account(p_company, v_no, p_name);
    return (select id from erp.gl_accounts where company_id = p_company and account_no = v_no);
  end if;
  -- sin número: la siguiente subcuenta libre del grupo (cada familia, la suya)
  select coalesce(max(substr(g.account_no, length(p_prefix) + 1)::bigint), 0) + 1 into v_no
  from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like p_prefix || '%'
    and substr(g.account_no, length(p_prefix) + 1) ~ '^[0-9]+$';
  v_no := p_prefix || lpad(v_no, (select posting_account_digits from erp.companies where id = p_company) - length(p_prefix), '0');
  return erp.create_posting_account(p_company, v_no, p_name);
end $function$
;
