-- =====================================================================
-- erp.retention_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.retention_account(p_partner uuid, p_long boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare b erp.business_partners; g erp.gl_accounts; v uuid; v_no text; v_d text := case when p_long then '6' else '5' end; v_name text;
begin
  select * into b from erp.business_partners where id = p_partner;
  if b.id is null or not erp.can_write(b.company_id) then raise exception 'Partner not found (or no permission)'; end if;
  select account_id into v from erp.retention_accounts where partner_id = p_partner and is_long = p_long;
  if v is not null then return v; end if;
  select * into g from erp.gl_accounts where id = b.gl_account_id;
  if g.id is null then raise exception 'Partner % has no posting account', b.name; end if;
  v_name := left('Retención de garantía' || case when p_long then ' a largo plazo' else '' end || ' · ' || b.name, 100);
  v_no := overlay(g.account_no placing v_d from 4 for 1);
  if length(g.account_no) < 7 or substr(g.account_no, 4, 1) <> '0' or exists (select 1 from erp.gl_accounts where company_id = b.company_id and account_no = v_no) then
    v := erp.retail_account(b.company_id, null, left(g.account_no, 3) || v_d, v_name);
  else
    v := erp.create_posting_account(b.company_id, v_no, v_name);
  end if;
  insert into erp.retention_accounts (company_id, partner_id, is_long, account_id) values (b.company_id, p_partner, p_long, v);
  return v;
end $function$
;
