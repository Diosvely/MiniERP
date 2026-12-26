-- =====================================================================
-- erp.save_usali_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_usali_account(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; g erp.gl_accounts; v_line text := nullif(btrim(p->>'line'), ''); v_section text := nullif(btrim(p->>'section'), '');
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into g from erp.gl_accounts x where x.company_id = v_company and x.account_no = btrim(p->>'account_no');
  if g.id is null or g.account_type <> 'posting' or g.account_no !~ '^[67]' then raise exception 'Choose an income or expense account of this company (groups 6 and 7)'; end if;
  if v_line is not null and (v_line = 'unassigned' or not exists (select 1 from erp.usali_lines() l where l.code = v_line)) then raise exception 'Unknown line of the USALI statement: %', v_line; end if;
  if v_section is not null and v_section not in ('labor', 'cogs', 'other') then raise exception 'Unknown kind of cost: %', v_section; end if;
  if v_section is not null and g.account_no like '7%' then raise exception 'An income account has no kind of cost: choose only its line'; end if;
  if v_line is null and v_section is null then
    delete from erp.account_usali_overrides o where o.company_id = v_company and o.gl_account_id = g.id;
  else
    insert into erp.account_usali_overrides (company_id, gl_account_id, usali_line, section) values (v_company, g.id, v_line, v_section)
    on conflict (company_id, gl_account_id) do update set usali_line = excluded.usali_line, section = excluded.section, updated_at = now();
  end if;
  return jsonb_build_object('account_no', g.account_no, 'line', v_line, 'section', v_section, 'manual', v_line is not null or v_section is not null);
end $function$
;
