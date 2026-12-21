-- =====================================================================
-- erp.settlements_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.settlements_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date; v_fy uuid;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select id into v_fy from erp.fiscal_years where company_id = p_company and v_to between starting_date and ending_date;
  return jsonb_build_object('year', p_year, 'month', p_month,
    'intermediaries', coalesce((select jsonb_agg(jsonb_build_object('code', i.code, 'name', i.name, 'kind', i.kind, 'commission_pct', i.commission_pct,
        'account_no', g.account_no, 'commission_account_no', c.account_no,
        'collected', (select coalesce(sum(di.amount), 0) from erp.daily_sales_intermediaries di join erp.daily_sales d on d.id = di.daily_sales_id
                      where di.intermediary_id = i.id and d.sale_date between v_from and v_to),
        'pending', erp.account_balance_in_year(i.account_id, v_fy, v_to),
        'pending_refunds', (select coalesce(sum(r.total), 0) from erp.sales_returns r left join erp.settlements s on s.id = r.settlement_id
                      where r.intermediary_id = i.id and r.return_date <= v_to and (s.id is null or s.settlement_date > v_to)))
        order by i.code)
      from erp.payment_intermediaries i join erp.gl_accounts g on g.id = i.account_id join erp.gl_accounts c on c.id = i.commission_account_id
      where i.company_id = p_company), '[]'::jsonb),
    'settlements', coalesce((select jsonb_agg(jsonb_build_object('date', s.settlement_date, 'code', i.code, 'name', i.name, 'gross', s.gross,
        'commission', s.commission, 'refunds', s.refunds, 'net', s.net, 'entry_no', j.entry_no,
        'lines', (select jsonb_agg(jsonb_build_object('account_no', g.account_no, 'name', g.name, 'name_en', g.name_en, 'description', l.description,
                    'debit', l.debit, 'credit', l.credit) order by l.line_no)
                  from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = s.entry_id)) order by s.settlement_date, i.code)
      from erp.settlements s join erp.payment_intermediaries i on i.id = s.intermediary_id join erp.journal_entries j on j.id = s.entry_id
      where s.company_id = p_company and s.settlement_date between v_from and v_to), '[]'::jsonb),
    'totals', (select jsonb_build_object('count', count(*), 'gross', coalesce(sum(s.gross), 0), 'commission', coalesce(sum(s.commission), 0),
        'refunds', coalesce(sum(s.refunds), 0), 'net', coalesce(sum(s.net), 0))
      from erp.settlements s where s.company_id = p_company and s.settlement_date between v_from and v_to));
end $function$
;
