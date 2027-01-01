-- =====================================================================
-- erp.provision_subaccount · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0156_solid_base 0157_pgc_cards   →   la vigente es la de 0157_pgc_cards
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.provision_subaccount(p_company uuid, p_prefix text, p_name text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_kind   text := case when p_prefix in ('141', '5291', '7951') then 'taxes' when p_prefix in ('142', '5292', '7952') then 'liabilities' else 'commercial' end;
  v_digits int := (select posting_account_digits from erp.companies where id = p_company);
  v_no text; v erp.gl_accounts;
begin
  for n in 1 .. power(10, least(v_digits - length(p_prefix), 4))::int - 1 loop
    v_no := rpad(p_prefix, v_digits - length(n::text), '0') || n;
    select * into v from erp.gl_accounts where company_id = p_company and account_no = v_no;
    if not found then return erp.create_posting_account(p_company, v_no, p_name); end if;
    if not exists (select 1 from erp.provisions p where p.company_id = p_company and p.kind <> v_kind and v.id in (p.provision_account_id, p.excess_account_id))
       and (v.name = p_name or exists (select 1 from erp.provisions p where p.company_id = p_company and p.kind = v_kind and v.id in (p.provision_account_id, p.excess_account_id))) then
      return v.id;
    end if;
  end loop;
  raise exception 'No free account % for provisions', p_prefix;
end $function$
;
