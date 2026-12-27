-- =====================================================================
-- 0149 · RIC: la devolución, al tipo del año en que se incumple · v1.11.1 (AF-151, ADR 0120)
-- ---------------------------------------------------------------------
-- Si una parte de la RIC no cumple, la cantidad que redujo la base vuelve a la base imponible del ejercicio en que se incumple
-- (Ley 19/1994, artículo 27.16). Hasta ahora erp.ric_status la calculaba con el tipo del año de la dotación. Con el 25 % da lo mismo;
-- en una empresa de reducida dimensión, no: el tipo baja cada año (23 % en 2026, 20 % en 2029).
-- Solo cambia la función que calcula la propuesta: ningún asiento ya hecho. Re-ejecutable. Prueba: fase 129.
-- =====================================================================

create or replace function erp.ric_status(p_company uuid, p_date date, p_plan boolean default false, p_skip uuid[] default '{}', p_late_rate numeric default null)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare a erp.ric_allocations; i record; v_out jsonb := '[]'; v_inv jsonb; v_alerts jsonb; v_done numeric; v_planned numeric; v_pending numeric; v_d numeric; v_use date; v_keep date; v_last date;
  v_nbv numeric; v_by date; v_new erp.ric_investments; v_state text; v_lost numeric; v_breach numeric; v_not_inv numeric; v_when date; v_op uuid; v_reg numeric; v_bal numeric; v_held numeric := 0; v_short numeric; v_used numeric;
  v_ret erp.corporate_tax_returns; v_brk erp.corporate_tax_returns; v_year int; v_quota numeric; v_rate numeric; v_from date; v_to date; v_int numeric; v_prop jsonb; v_light text;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_date is null then raise exception 'Choose the date'; end if;
  if p_late_rate not between 0 and 100 then raise exception 'The late payment interest goes from 0 to 100'; end if;
  -- el saldo de la reserva: si falta, se ha repartido o usado antes de tiempo
  -- (suma los movimientos de todos los años, estén cerrados o no; la apertura solo cuenta si es la del primer año)
  select coalesce(sum(l.credit - l.debit), 0) into v_bal
  from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id join erp.fiscal_years f on f.id = e.fiscal_year_id
  where e.company_id = p_company and e.status = 'posted' and e.posting_date <= p_date and e.entry_type not in ('closing', 'closing_pl')
    and (e.entry_type <> 'opening' or not exists (select 1 from erp.fiscal_years b where b.company_id = p_company and b.year < f.year))
    and exists (select 1 from erp.ric_allocations x where x.company_id = p_company and g.account_no like x.account_prefix || '%');
  for a in select * from erp.ric_allocations x where x.company_id = p_company and make_date(x.year, 12, 31) <= p_date order by x.year loop
    v_inv := '[]'; v_alerts := '[]'; v_done := 0; v_planned := 0; v_d := 0; v_lost := 0; v_last := null; v_when := null; v_used := 0;
    for i in select x.*, f.code as asset_code, f.name as asset_name, f.cost as asset_cost, f.status as asset_status, f.disposal_date from erp.ric_investments x left join erp.fixed_assets f on f.id = x.asset_id
             where x.allocation_id = a.id order by coalesce(x.in_service_date, x.planned_date), x.created_at, x.id loop
      v_use := coalesce(i.in_service_date, i.planned_date); v_keep := (v_use + interval '5 years')::date; v_nbv := null; v_by := null; v_new := null;
      v_state := case when i.in_service_date is null and i.id = any (coalesce(p_skip, '{}')) then 'skipped'
                      when i.replaces_id is not null then 'replacement'
                      when v_use > a.deadline then 'late'
                      when i.in_service_date is not null and v_use <= p_date then 'done'
                      when i.in_service_date is null and p_plan and v_use <= p_date then 'as_planned' else 'planned' end;
      if i.asset_status = 'disposed' and i.disposal_date <= p_date and i.disposal_date < v_keep and v_state in ('done', 'replacement') then
        -- la baja antes de los 5 años: otro bien, en 6 meses, por el valor neto contable que tenía
        v_nbv := round(erp.asset_net_value_at(i.asset_id, i.disposal_date) * i.amount / i.asset_cost, 2); v_by := (i.disposal_date + interval '6 months')::date;
        select n.* into v_new from erp.ric_investments n where n.replaces_id = i.id and n.in_service_date <= least(v_by, p_date) and n.amount >= v_nbv order by n.in_service_date limit 1;
        if v_new.id is null and p_date <= v_by then v_alerts := v_alerts || jsonb_build_object('code', 'replace', 'what', i.description, 'date', v_by, 'amount', v_nbv);
        elsif v_new.id is null then
          v_alerts := v_alerts || jsonb_build_object('code', 'not_replaced', 'what', i.description, 'date', v_by, 'amount', v_nbv);
          v_when := least(v_when, v_by); v_lost := v_lost + case when v_state = 'replacement' then coalesce((select o.amount from erp.ric_investments o where o.id = i.replaces_id), 0) else i.amount end;
        end if;
      end if;
      if v_state = 'done' then v_done := v_done + i.amount; end if;
      if v_state = 'as_planned' then v_planned := v_planned + i.amount; end if;
      if v_state in ('done', 'as_planned') and i.kind = 'D' then v_d := v_d + i.amount; end if;
      if v_state in ('done', 'as_planned', 'replacement') then v_last := greatest(v_last, v_keep); end if;
      if v_state = 'late' then v_alerts := v_alerts || jsonb_build_object('code', 'late', 'what', i.description, 'date', v_use, 'amount', i.amount); end if;
      v_inv := v_inv || jsonb_build_object('id', i.id, 'description', i.description, 'kind', i.kind, 'amount', i.amount, 'planned_date', i.planned_date, 'in_service_date', i.in_service_date, 'state', v_state,
        'keep_until', v_keep, 'kept', v_state in ('done', 'as_planned', 'replacement') and p_date >= v_keep, 'asset_id', i.asset_id, 'asset_code', i.asset_code, 'asset_name', i.asset_name, 'replaces_id', i.replaces_id,
        'disposed_on', case when v_by is not null then i.disposal_date end, 'net_value', v_nbv, 'replace_by', v_by, 'replaced_by', v_new.description);
    end loop;
    v_pending := greatest(a.amount - v_done - v_planned, 0);
    v_not_inv := case when p_date >= a.deadline then v_pending else 0 end;
    if v_not_inv > 0 then v_when := least(v_when, a.deadline); v_alerts := v_alerts || jsonb_build_object('code', 'not_invested', 'date', a.deadline, 'amount', v_pending);
    elsif v_pending > 0 and p_date > (a.deadline - interval '1 year')::date then v_alerts := v_alerts || jsonb_build_object('code', 'hurry', 'date', a.deadline, 'amount', v_pending); end if;
    select coalesce(sum(z.amount), 0) into v_reg from erp.ric_regularizations z join erp.journal_entries e on e.id = z.entry_id where z.allocation_id = a.id and e.reversed_by is null and z.reg_date <= p_date;
    -- la reserva tiene que seguir en el balance mientras dure el mantenimiento
    v_op := erp.ric_distribution_of(a.id);
    if v_op is not null and (select o.op_date from erp.equity_operations o where o.id = v_op) <= p_date and (v_pending > 0 or v_last is null or p_date < v_last) then
      v_held := v_held + a.amount - v_reg; v_short := greatest(v_held - v_bal, 0);
      if v_short > 0 then
        v_used := least(v_short, a.amount - v_reg); v_held := v_held - v_used; v_when := least(v_when, p_date);
        v_alerts := v_alerts || jsonb_build_object('code', 'reserve_used', 'date', p_date, 'amount', v_used);
      end if;
    end if;
    v_breach := least(a.amount, v_not_inv + v_lost + v_used) - v_reg; v_prop := null;
    if v_breach > 0 then
      select r.* into v_ret from erp.corporate_tax_returns r join erp.fiscal_years f on f.id = r.fiscal_year_id where f.company_id = p_company and f.year = a.year and r.status = 'posted';
      if v_ret.id is not null then
        -- AF-151: lo que se redujo vuelve a la base imponible del ejercicio en que se incumple (Ley 19/1994, art. 27.16), así que
        -- tributa al tipo de ese año. Si ese año ya tiene su impuesto contabilizado, con su régimen y su base; si no, con los de la dotación.
        v_year := extract(year from v_when)::int;
        select r.* into v_brk from erp.corporate_tax_returns r join erp.fiscal_years f on f.id = r.fiscal_year_id where f.company_id = p_company and f.year = v_year and r.status = 'posted';
        if v_brk.id is null then v_brk := v_ret; end if;
        v_quota := (erp.corporate_tax_quota(v_year, v_brk.regime, (v_brk.result->>'taxable_base')::numeric + v_reg + v_breach, (v_brk.result->>'period_days')::int)->>'quota')::numeric
                 - (erp.corporate_tax_quota(v_year, v_brk.regime, (v_brk.result->>'taxable_base')::numeric + v_reg, (v_brk.result->>'period_days')::int)->>'quota')::numeric;
        v_rate := coalesce(p_late_rate, a.late_rate); v_from := make_date(a.year + 1, 7, 25); v_to := make_date(extract(year from v_when)::int + 1, 7, 25);
        v_int := round(v_quota * v_rate / 100 * (v_to - v_from) / 365, 2);
        v_prop := jsonb_build_object('amount', v_breach, 'breach_date', v_when, 'quota', v_quota, 'late_rate', v_rate, 'from', v_from, 'to', v_to, 'days', v_to - v_from, 'interest', v_int, 'total', v_quota + v_int,
          'lines', jsonb_build_array(jsonb_build_object('account', '633', 'debit', v_quota, 'credit', 0), jsonb_build_object('account', '669', 'debit', v_int, 'credit', 0), jsonb_build_object('account', '4752', 'debit', 0, 'credit', v_quota + v_int))
            || case when v_op is not null and v_breach > v_used then jsonb_build_array(jsonb_build_object('account', a.account_prefix, 'debit', v_breach - v_used, 'credit', 0), jsonb_build_object('account', '113', 'debit', 0, 'credit', v_breach - v_used)) else '[]'::jsonb end);
      end if;
    end if;
    v_light := case when v_breach > 0 then 'red' when jsonb_array_length(v_alerts) > 0 and v_reg = 0 then 'amber' else 'green' end;
    v_out := v_out || jsonb_build_object('id', a.id, 'year', a.year, 'amount', a.amount, 'limit', a.limit_amount, 'dividend', a.dividend, 'legal_reserve', a.legal_reserve, 'tax_saving', a.tax_saving, 'profit', a.profit,
      'deadline', a.deadline, 'days_left', greatest(a.deadline - p_date, 0), 'done', v_done, 'as_planned', v_planned, 'invested', least(v_done + v_planned, a.amount), 'pending', v_pending,
      'invested_pct', round(100 * least(v_done + v_planned, a.amount) / a.amount, 2), 'securities', v_d, 'securities_limit', round(a.amount * 0.50, 2), 'keep_until', case when v_pending = 0 then v_last end,
      'taxed', exists (select 1 from erp.corporate_tax_returns r join erp.fiscal_years f on f.id = r.fiscal_year_id where f.company_id = p_company and f.year = a.year and r.status = 'posted'),
      'closed', exists (select 1 from erp.fiscal_years f where f.company_id = p_company and f.year = a.year and f.status = 'closed'), 'distributed', v_op is not null,
      'regularized', v_reg, 'late_rate', a.late_rate, 'light', v_light, 'alerts', v_alerts, 'investments', v_inv, 'regularize', v_prop);
  end loop;
  return jsonb_build_object('date', p_date, 'plan', p_plan, 'reserve_balance', v_bal, 'allocations', v_out);
end $$;
