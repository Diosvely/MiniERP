-- =====================================================================
-- erp.unreceived_purchases · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0160_refunds_and_locks   →   la vigente es la de 0160_refunds_and_locks
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.unreceived_purchases(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'balance', x.balance, 'accruals', coalesce(a.list, '[]'::jsonb),
                                      'other', x.balance - coalesce(a.total, 0)) order by x.account_no)
  from (select g.id, g.account_no, g.name, sum(l.credit - l.debit) as balance
        from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id and e.status = 'posted'
        join erp.gl_accounts g on g.id = l.gl_account_id
        where erp.can_read(p_company) and l.company_id = p_company and g.company_id = p_company and g.account_no like '4009%' and e.posting_date <= p_date
        group by g.id, g.account_no, g.name having sum(l.credit - l.debit) > 0) x
  left join lateral (
    select sum(c.amount) as total, jsonb_agg(jsonb_build_object('code', c.code, 'description', c.description, 'amount', c.amount,
             'cutoff_date', c.cutoff_date, 'reversed_on', c.reversal_date) order by c.code) as list
    from erp.accruals c
    where c.company_id = p_company and c.kind = 'accrued_expense' and c.balance_account_id = x.id and c.cutoff_date <= p_date
      and (c.status = 'active' or (c.status = 'reversed' and c.reversal_date > p_date))) a on true;
$function$
;
