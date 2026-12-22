-- =====================================================================
-- erp.construction_kpis · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.construction_kpis(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m jsonb; r jsonb; t record; v_result numeric; v_to date;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  m := erp.contracts_month(p_company, p_year, p_month); r := erp.retentions_list(p_company, v_to);
  select coalesce(sum(x.price), 0) as price, coalesce(sum(x.estimated), 0) as estimated, coalesce(sum(x.cost), 0) as cost, coalesce(sum(x.income), 0) as income,
         coalesce(sum(x.provision), 0) as provision, coalesce(sum(x.certified), 0) as certified, count(*) as n into t
  from jsonb_to_recordset(m->'contracts') x(price numeric, estimated numeric, cost numeric, income numeric, provision numeric, certified numeric, measure text)
  where x.measure = 'cost';   -- 0135
  -- el resultado del año hasta el mes (con la estructura)
  select coalesce(sum(l.credit - l.debit), 0) into v_result from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between make_date(p_year, 1, 1) and v_to and g.account_no ~ '^[67]';
  return jsonb_build_object('year', p_year, 'month', p_month, 'days', extract(day from v_to)::int, 'template', 'construction', 'counted', true,
    'facts', jsonb_build_object('n', t.n, 'price', t.price, 'income', t.income, 'result', v_result, 'done', m#>'{totals,done}',
      'contracts', (select coalesce(jsonb_agg(x - 'months' - 'revisions' - 'accounts' order by x->>'code'), '[]'::jsonb) from jsonb_array_elements(m->'contracts') x where x->>'measure' = 'cost')),
    'kpis', jsonb_build_array(
      jsonb_build_object('code', 'backlog', 'unit', 'eur', 'value', t.price - t.income, 'parts', jsonb_build_object('price', t.price, 'income', t.income)),
      jsonb_build_object('code', 'cost_to_finish', 'unit', 'eur', 'value', t.estimated - t.cost, 'parts', jsonb_build_object('estimated', t.estimated, 'cost', t.cost)),
      jsonb_build_object('code', 'expected_margin', 'unit', 'pct', 'value', case when t.price > 0 then round((t.price - t.estimated) / t.price * 100, 2) end,
        'parts', jsonb_build_object('price', t.price, 'estimated', t.estimated)),
      jsonb_build_object('code', 'actual_margin', 'unit', 'pct', 'value', case when t.income > 0 then round((t.income - t.cost - t.provision) / t.income * 100, 2) end,
        'parts', jsonb_build_object('income', t.income, 'cost', t.cost, 'provision', t.provision)),
      jsonb_build_object('code', 'to_certify', 'unit', 'eur', 'value', (m#>>'{totals,to_certify}')::numeric, 'parts', '{}'::jsonb),
      jsonb_build_object('code', 'over_certified', 'unit', 'eur', 'value', (m#>>'{totals,over_certified}')::numeric, 'parts', '{}'::jsonb),
      jsonb_build_object('code', 'retained_receivable', 'unit', 'eur', 'value', (r->>'receivable')::numeric, 'parts', '{}'::jsonb),
      jsonb_build_object('code', 'retained_payable', 'unit', 'eur', 'value', (r->>'payable')::numeric, 'parts', '{}'::jsonb)));
end $function$
;
