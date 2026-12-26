-- =====================================================================
-- erp.ffe_reserve · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.ffe_reserve(p_company uuid, p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare u erp.ffe_reserve_rules; m date; v_months jsonb; t record; v_bank numeric := 0; v_acc text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select * into u from erp.ffe_reserve_rules where company_id = p_company;
  m := date_trunc('month', coalesce(p_month, (select max(e.posting_date) from erp.journal_entries e where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal')))::date;
  if u.company_id is null or m is null then return jsonb_build_object('rule', null, 'month', m); end if;
  if m > u.start_month + interval '10 years' then raise exception 'The replacement reserve covers ten years at most'; end if;
  with k as (select date_trunc('month', e.posting_date)::date as mo,
      sum(l.credit - l.debit) filter (where g.account_no ~ '^7[05]') as rev,
      sum(l.debit) filter (where g.account_no ~ ('^(' || array_to_string(u.asset_prefixes, '|') || ')') and e.reversal_of is null and e.reversed_by is null) as spent,
      sum(l.credit - l.debit) filter (where g.account_no ~ ('^28(' || (select string_agg(substr(q, 2), '|') from unnest(u.asset_prefixes) q) || ')') and exists (select 1 from erp.journal_lines d join erp.gl_accounts h on h.id = d.gl_account_id where d.entry_id = e.id and h.account_no like '681%')) as dep
    from erp.journal_entries e join erp.journal_lines l on l.entry_id = e.id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal' and e.posting_date >= u.start_month and e.posting_date < m + interval '1 month' and g.account_no ~ '^(7[05]|2)'
    group by 1),
  z as (select s::date as mo, coalesce(k.rev, 0) as rev, round(greatest(coalesce(k.rev, 0), 0) * u.pct / 100, 2) as res, coalesce(k.spent, 0) as spent, coalesce(k.dep, 0) as dep from generate_series(u.start_month, m, interval '1 month') s left join k on k.mo = s::date)
  select jsonb_agg(jsonb_build_object('month', z.mo, 'revenue', z.rev, 'reserve', z.res, 'spent', z.spent, 'depreciation', z.dep) order by z.mo), coalesce(sum(z.rev), 0) as rev, coalesce(sum(z.res), 0) as res, coalesce(sum(z.spent), 0) as spent, coalesce(sum(z.dep), 0) as dep into t from z;
  if u.bank_account_id is not null then
    select g.account_no into v_acc from erp.gl_accounts g where g.id = u.bank_account_id;
    select coalesce(sum(case when x.to_account_id = u.bank_account_id then x.amount else -x.amount end), 0) into v_bank from erp.cash_transfers x
    where x.company_id = p_company and u.bank_account_id in (x.to_account_id, x.from_account_id) and x.transfer_date < m + interval '1 month' and x.cancel_entry_id is null;
  end if;
  return jsonb_build_object('rule', jsonb_build_object('pct', u.pct, 'start_month', u.start_month, 'asset_prefixes', to_jsonb(u.asset_prefixes)), 'month', m, 'months', coalesce(t.jsonb_agg, '[]'::jsonb),
    'this_month', t.jsonb_agg->-1, 'revenue', t.rev, 'reserve', t.res, 'spent', t.spent, 'balance', t.res - t.spent, 'depreciation', t.dep,
    'bank_account_no', v_acc, 'bank', v_bank, 'to_transfer', greatest(t.res - t.spent - v_bank, 0));
end $function$
;
