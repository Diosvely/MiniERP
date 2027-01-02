-- =====================================================================
-- erp.stock_previous_balance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_previous_balance(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select case when p_company is not null and erp.can_read(p_company) then coalesce((
    select jsonb_agg(jsonb_build_object('account', b.account_no, 'balance', b.balance) order by b.account_no)
    from (select g.account_no, sum(l.debit - l.credit) as balance
          from erp.stock_settings s join erp.journal_entries e on e.company_id = s.company_id and e.status = 'posted' and e.entry_type <> 'closing'
            and (e.posting_date < s.start_date or (e.entry_type = 'opening' and e.posting_date = s.start_date))
            and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          join erp.journal_lines l on l.entry_id = e.id
          join erp.gl_accounts g on g.id = l.gl_account_id and g.account_no ~ '^3[12]'
          where s.company_id = p_company group by 1 having sum(l.debit - l.credit) <> 0) b
    join erp.gl_accounts a on a.company_id = p_company and a.account_no = b.account_no
    where (select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id and e.status = 'posted' and e.entry_type <> 'closing'
           where l.gl_account_id = a.id and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id))
          <> coalesce((select k.book from erp.stock_kardex_balance(p_company, 'infinity') k where k.acc = a.id), 0)), '[]') end;
$function$
;
