-- =====================================================================
-- erp.goods_margin · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.goods_margin(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date; v_count erp.goods_counts; v_rows jsonb; v_tot jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select * into v_count from erp.goods_counts c where c.company_id = p_company and c.year = p_year and c.month = p_month and c.status = 'posted';
  with mv as (   -- lo que se movió en el mes en cada cuenta (sin el cierre del ejercicio)
    select l.gl_account_id, sum(l.debit - l.credit) as d
    from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
    where j.company_id = p_company and j.status = 'posted' and j.entry_type in ('normal', 'opening')
      and j.posting_date between v_from and v_to
      and (v_count.entry_id is null or j.id <> v_count.entry_id)
    group by l.gl_account_id),
  st as (        -- saldo de las 300x hasta el final del mes (sin el recuento del mes): las existencias iniciales
    select l.gl_account_id, sum(l.debit - l.credit) as b
    from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
    join erp.fiscal_years fy on fy.id = j.fiscal_year_id and v_to between fy.starting_date and fy.ending_date
    where j.company_id = p_company and j.status = 'posted' and j.entry_type in ('normal', 'opening') and j.posting_date <= v_to
      and (v_count.entry_id is null or j.id <> v_count.entry_id)
    group by l.gl_account_id),
  f as (
    select g.*, coalesce(-(select d from mv where mv.gl_account_id = g.sales_account_id), 0) as sales,
           coalesce((select d from mv where mv.gl_account_id = g.purchase_account_id), 0) as purchases,
           coalesce(-(select d from mv where mv.gl_account_id = g.rebate_account_id), 0) as rebates,
           coalesce((select cl.initial_value from erp.goods_count_lines cl where cl.count_id = v_count.id and cl.family_id = g.id),
                    (select b from st where st.gl_account_id = g.stock_account_id), 0) as initial,
           (select cl.final_value from erp.goods_count_lines cl where cl.count_id = v_count.id and cl.family_id = g.id) as final,
           coalesce((select sum(s.amount) from erp.goods_shrinkage s where s.family_id = g.id and s.shrink_date between v_from and v_to), 0) as known
    from erp.goods_families g where g.company_id = p_company),
  c as (
    select f.*, erp.goods_theoretical_cost(f.sales, f.target_margin) as theoretical,
           case when f.final is not null then f.initial + f.purchases - f.rebates - f.final end as real_cost,
           case when f.final is not null then erp.goods_unknown_shrink(f.initial, f.purchases, erp.goods_theoretical_cost(f.sales, f.target_margin), f.known, f.final) end as unknown
    from f)
  select jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en, 'target_margin', c.target_margin,
           'sales', c.sales, 'theoretical_cost', c.theoretical, 'target_gross', c.sales - c.theoretical,
           'initial', c.initial, 'purchases', c.purchases, 'rebates', c.rebates, 'final', c.final, 'real_cost', c.real_cost,
           'margin', c.sales - c.real_cost,
           'margin_pct', case when c.sales > 0 and c.real_cost is not null then round((c.sales - c.real_cost) / c.sales * 100, 2) end,
           'known_shrink', c.known, 'unknown_shrink', c.unknown,
           'shrink_pct', case when c.sales > 0 and c.unknown is not null then round((c.known + c.unknown) / c.sales * 100, 2) end,
           'payment_days', c.payment_days) order by c.sort, c.code),
         jsonb_build_object('sales', coalesce(sum(c.sales), 0), 'theoretical_cost', coalesce(sum(c.theoretical), 0),
           'target_gross', coalesce(sum(c.sales - c.theoretical), 0),
           'initial', coalesce(sum(c.initial), 0), 'purchases', coalesce(sum(c.purchases), 0), 'rebates', coalesce(sum(c.rebates), 0),
           'final', case when v_count.id is not null then sum(c.final) end, 'real_cost', case when v_count.id is not null then sum(c.real_cost) end,
           'margin', case when v_count.id is not null then sum(c.sales - c.real_cost) end,
           'margin_pct', case when v_count.id is not null and sum(c.sales) > 0 then round(sum(c.sales - c.real_cost) / sum(c.sales) * 100, 2) end,
           'target_margin_pct', case when sum(c.sales) > 0 then round(sum(c.sales - c.theoretical) / sum(c.sales) * 100, 2) end,
           'known_shrink', coalesce(sum(c.known), 0), 'unknown_shrink', case when v_count.id is not null then sum(c.unknown) end,
           'shrink_pct', case when v_count.id is not null and sum(c.sales) > 0 then round(sum(c.known + c.unknown) / sum(c.sales) * 100, 2) end)
    into v_rows, v_tot
  from c;
  return jsonb_build_object('year', p_year, 'month', p_month, 'counted', v_count.id is not null, 'count_date', v_count.count_date,
    'families', coalesce(v_rows, '[]'::jsonb), 'totals', v_tot,
    'shrinkage', coalesce((select jsonb_agg(jsonb_build_object('date', s.shrink_date, 'family', g.code, 'name', g.name, 'name_en', g.name_en,
                 'amount', s.amount, 'reason', s.reason, 'note', s.note) order by s.shrink_date, g.sort)
                 from erp.goods_shrinkage s join erp.goods_families g on g.id = s.family_id
                 where s.company_id = p_company and s.shrink_date between v_from and v_to), '[]'::jsonb),
    'counted_months', coalesce((select jsonb_agg(jsonb_build_object('year', k.year, 'month', k.month) order by k.year, k.month)
                 from erp.goods_counts k where k.company_id = p_company and k.status = 'posted'), '[]'::jsonb),
    'last_count', (select jsonb_build_object('year', k.year, 'month', k.month) from erp.goods_last_count(p_company) k where k.id is not null),
    'month_open', coalesce((select p.status = 'open' from erp.accounting_periods p join erp.fiscal_years fy on fy.id = p.fiscal_year_id
                 where fy.company_id = p_company and fy.status = 'open' and v_to between p.starting_date and p.ending_date), false));
end $function$
;
