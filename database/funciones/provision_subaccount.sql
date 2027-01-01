-- =====================================================================
-- erp.provision_subaccount · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0156_solid_base   →   la vigente es la de 0156_solid_base
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.provision_subaccount(p_company uuid, p_prefix text, p_name text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_id uuid := erp.adjust_account(p_company, p_prefix, p_name); v erp.gl_accounts; v_no text;
begin
  select * into v from erp.gl_accounts where id = v_id;
  if (p_prefix = '5292' and v.name = 'Provisión a corto plazo para impuestos')
     or (p_prefix = '7952' and v.name = 'Exceso de provisión para impuestos') then
    v_no := left(v.account_no, -1) || '2';
    select id into v_id from erp.gl_accounts where company_id = p_company and account_no = v_no;
    if v_id is null then v_id := erp.create_posting_account(p_company, v_no, p_name); end if;
  end if;
  return v_id;
end $function$
;
