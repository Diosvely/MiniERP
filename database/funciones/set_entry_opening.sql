-- =====================================================================
-- erp.set_entry_opening · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0108_opening_balance   →   la vigente es la de 0108_opening_balance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.set_entry_opening(p_entry uuid, p_opening boolean DEFAULT true)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v erp.journal_entries; v_fy erp.fiscal_years;
begin
  select * into v from erp.journal_entries where id = p_entry for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Entry not found (or no permission)'; end if;
  if v.status <> 'draft' then raise exception 'Only a draft can be marked as the opening entry'; end if;
  if not coalesce(p_opening, false) then
    if v.entry_type = 'opening' then update erp.journal_entries set entry_type = 'normal' where id = v.id; end if;
    return;
  end if;
  select * into v_fy from erp.fiscal_years where id = v.fiscal_year_id;
  if v.posting_date <> v_fy.starting_date then
    raise exception 'The opening entry is dated on the first day of the fiscal year (%)', v_fy.starting_date;
  end if;
  if exists (select 1 from erp.fiscal_years p join erp.journal_entries e on e.fiscal_year_id = p.id and e.status = 'posted'
             where p.company_id = v.company_id and p.year < v_fy.year) then
    raise exception 'The opening of this year comes from closing the previous one';
  end if;
  if exists (select 1 from erp.journal_entries e where e.fiscal_year_id = v.fiscal_year_id and e.entry_type = 'opening' and e.id <> v.id) then
    raise exception 'This fiscal year already has an opening entry';
  end if;
  if exists (select 1 from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
             where l.entry_id = v.id and left(g.account_no, 1) in ('6', '7')) then
    raise exception 'An opening entry carries balance sheet accounts only (no groups 6 and 7)';
  end if;
  update erp.journal_entries set entry_type = 'opening' where id = v.id;
end $function$
;
