-- =====================================================================
-- erp.stock_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_rows jsonb; v_accounts jsonb; v_mats jsonb; v_centers jsonb; v_fin numeric; v_fin_rows jsonb;
  v_pur numeric; v_cons numeric; v_diff numeric; v_var numeric; v_sm erp.stock_months; v_start date; v_spent numeric; v_credits numeric; v_bought jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  select start_date into v_start from erp.stock_settings where company_id = p_company;
  if v_start is null then raise exception 'Warehouse not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  select * into v_sm from erp.stock_months where company_id = p_company and year = p_year and month = p_month;

  -- por material: la valoración guardada (la del método de cada año)
  with mats as (select m.*, erp.stock_period_totals(erp.stock_rows(m.id), v_from, v_to) as t
                from erp.materials m where m.company_id = p_company)
  select jsonb_agg(jsonb_build_object('code', code, 'name', name, 'name_en', name_en, 'unit', unit, 'stock_account', stock_account,
                     'purchase_account', purchase_account) || t order by sort, code)
  into v_mats from mats;

  -- por cuenta de existencias: inicial, final y la variación (el asiento)
  select jsonb_agg(jsonb_build_object('stock_account', a.acc, 'variation_account', '61' || substr(a.acc, 2, 1),
           'opening', a.op, 'closing', a.cl, 'variation', a.cl - a.op) order by a.acc),
         coalesce(sum(a.cl - a.op), 0), coalesce(sum(a.pur), 0), coalesce(sum(a.cons), 0), coalesce(sum(a.dif), 0),
         coalesce(sum(a.sp), 0), coalesce(sum(a.cr), 0)
  into v_accounts, v_var, v_pur, v_cons, v_diff, v_spent, v_credits
  from (select x->>'stock_account' as acc, sum((x->>'opening_value')::numeric) as op, sum((x->>'closing_value')::numeric) as cl,
               sum((x->>'purchases')::numeric) as pur, sum((x->>'consumption')::numeric) as cons, sum((x->>'differences')::numeric) as dif,
               sum((x->>'spent')::numeric) as sp, sum((x->>'credits')::numeric) as cr
        from jsonb_array_elements(coalesce(v_mats, '[]')) x group by 1) a;

  -- las compras de la contabilidad del mes en las cuentas de compras de los materiales (0166: y sus 606, 608 y 609)
  select jsonb_agg(jsonb_build_object('account', f.account_no, 'amount', f.amount) order by f.account_no), coalesce(sum(f.amount), 0)
  into v_fin_rows, v_fin
  from (select g.account_no, sum(l.debit - l.credit) as amount
        from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
          and e.posting_date between v_from and v_to
          and exists (select 1 from erp.materials m where m.company_id = p_company and erp.stock_purchase_account(g.account_no) = m.purchase_account)
        group by g.account_no) f;

  -- 0166 · el cuadre, cuenta por cuenta: lo de la contabilidad frente a lo que entró en el kárdex
  select coalesce(jsonb_agg(jsonb_build_object('account', k.acc, 'financial', k.fin, 'kardex', k.kar, 'difference', k.fin - k.kar) order by k.acc), '[]')
  into v_bought
  from (select z.acc, sum(z.fin) as fin, sum(z.kar) as kar from (
          select erp.stock_purchase_account(y->>'account') as acc, (y->>'amount')::numeric as fin, 0::numeric as kar from jsonb_array_elements(coalesce(v_fin_rows, '[]')) y
          union all select y->>'purchase_account', 0, (y->>'purchases')::numeric from jsonb_array_elements(coalesce(v_mats, '[]')) y) z
        group by z.acc having sum(z.fin) <> 0 or sum(z.kar) <> 0) k;

  -- el consumo de los vales por centro (lo que leen los costes)
  select jsonb_agg(jsonb_build_object('center', c.code, 'name', c.name, 'name_en', c.name_en, 'account', x.acc, 'amount', x.amount) order by c.sort, c.code, x.acc)
  into v_centers
  from (select m.center_id, ma.purchase_account as acc, sum(case m.kind when 'issue' then m.amount else -m.amount end) as amount
        from erp.stock_moves m join erp.materials ma on ma.id = m.material_id
        where m.company_id = p_company and m.kind in ('issue', 'return') and m.move_date between v_from and v_to
        group by 1, 2) x join erp.cost_centers c on c.id = x.center_id;

  return jsonb_build_object('year', p_year, 'month', p_month, 'from', v_from, 'to', v_to, 'start_date', v_start,
    'active', v_from >= date_trunc('month', v_start)::date,
    'method', erp.stock_method(p_company, p_year),
    'status', case when v_sm.status = 'closed' then 'closed' else 'open' end,
    'entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date) from erp.journal_entries e where e.id = v_sm.entry_id),
    'materials', coalesce(v_mats, '[]'), 'accounts', coalesce(v_accounts, '[]'), 'centers', coalesce(v_centers, '[]'),
    'purchases_financial', v_fin, 'purchases_financial_rows', coalesce(v_fin_rows, '[]'), 'purchases_kardex', v_pur,
    'purchases_check', v_bought, 'credits', v_credits, 'spent_credits', v_spent,
    'variation', v_var, 'consumption', v_cons, 'differences', v_diff,
    'check', jsonb_build_object('left', v_fin - v_var, 'right', v_cons + v_diff - v_spent, 'difference', v_fin - v_var - v_cons - v_diff + v_spent,
                                'balanced', v_fin - v_var = v_cons + v_diff - v_spent
                                            and not exists (select 1 from jsonb_array_elements(v_bought) y where (y->>'difference')::numeric <> 0)),
    'previous_closed', not exists (
      select 1 from generate_series(date_trunc('month', v_start)::date, v_from - interval '1 month', interval '1 month') g
      where not exists (select 1 from erp.stock_months s where s.company_id = p_company and s.status = 'closed'
                        and s.year = extract(year from g)::int and s.month = extract(month from g)::int)));
end $function$
;
