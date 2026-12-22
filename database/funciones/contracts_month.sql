-- =====================================================================
-- erp.contracts_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contracts_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_c jsonb; v_t jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'name', c.name, 'name_en', c.name_en, 'customer', bp.name, 'price', c.price,
      'start_date', c.start_date, 'end_date', c.end_date, 'tax_code', c.tax_code, 'retention_pct', c.retention_pct, 'warranty_months', c.warranty_months,
      'certification_amount', c.certification_amount, 'measure', c.measure, 'customer_promoter', c.customer_promoter, 'building_work', c.building_work,   -- 0135
      'status', c.status, 'closed_on', c.closed_on,
      'estimated', f.estimated, 'first_estimate', f.first_estimate, 'cost', f.cost, 'cost_month', f.cost_month,
      'progress', erp.contract_progress(f.cost, f.estimated), 'income', f.income, 'income_month', f.income_month, 'certified', f.certified,
      'certified_month', f.certified_month, 'balance', f.balance, 'provision', f.provision, 'provision_move', f.provision_move,
      'expected_margin', case c.measure when 'cost' then c.price - f.estimated end, 'expected_margin_pct', case c.measure when 'cost' then round((c.price - f.estimated) / c.price * 100, 2) end,
      'actual_margin', case c.measure when 'cost' then f.income - f.cost - f.provision end, 'cost_to_finish', f.estimated - f.cost, 'backlog', c.price - f.income,
      'done', f.done, 'later', f.later, 'to_post', f.to_post, 'over', f.cost > f.estimated,
      'retained', coalesce((select sum(r.amount - r.released) from erp.retentions r where r.contract_id = c.id and r.side = 'sale'
        and r.posting_date <= (make_date(p_year, p_month, 1) + interval '1 month')::date - 1), 0),
      'revisions', (select jsonb_agg(jsonb_build_object('date', r.revision_date, 'cost', r.estimated_cost, 'margin', case c.measure when 'cost' then c.price - r.estimated_cost end) order by r.revision_date)
        from erp.contract_revisions r where r.contract_id = c.id),
      'months', coalesce((select jsonb_agg(jsonb_build_object('year', m.year, 'month', m.month, 'estimated', m.estimated_cost, 'cost', m.cost,
          'income', m.income, 'income_month', m.income_month, 'certified', m.certified, 'balance', m.balance, 'provision', m.provision,
          'provision_move', m.provision_move) order by m.year, m.month) from erp.contract_months m where m.contract_id = c.id), '[]'::jsonb),
      'accounts', (select jsonb_agg(g.account_no || ' · ' || g.name order by g.account_no) from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id
        where ad.department_id = c.department_id and g.account_no like '6%' and g.account_no not like '69%')) order by c.code), '[]'::jsonb),
    jsonb_build_object('income_month', coalesce(sum(f.income_month), 0), 'to_certify', coalesce(sum(greatest(f.balance, 0)), 0),
      'over_certified', coalesce(sum(greatest(-f.balance, 0)), 0), 'provision', coalesce(sum(f.provision), 0), 'backlog', coalesce(sum(c.price - f.income), 0),
      'to_post', coalesce(sum(f.to_post) filter (where c.status = 'open'), 0), 'done', coalesce(bool_and(f.done) filter (where c.status = 'open'), false),
      'later', coalesce(bool_or(f.later), false))
    into v_c, v_t
  from erp.contract_figures(p_company, p_year, p_month) f join erp.contracts c on c.id = f.contract_id join erp.business_partners bp on bp.id = c.partner_id;
  return jsonb_build_object('year', p_year, 'month', p_month, 'contracts', v_c, 'totals', v_t,
    'any', exists (select 1 from erp.contracts where company_id = p_company),
    -- el último mes calculado: la pantalla se abre en él
    'last', (select jsonb_build_object('year', x.year, 'month', x.month) from erp.contract_months x where x.company_id = p_company order by x.year desc, x.month desc limit 1));
end $function$
;
