-- =====================================================================
-- erp.budget_working_capital · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_working_capital(p_budget uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budgets; v_date date; v_cash numeric; v_p jsonb; v_assets numeric; v_liab numeric;
begin
  select * into b from erp.budgets where id = p_budget;
  if not found or not erp.can_read(b.company_id) then raise exception 'Budget not found (or no permission)'; end if;
  v_date := coalesce(p_date, (date_trunc('month', coalesce(b.cash_opening_date, make_date(b.year, 1, 1))) + interval '3 month' - interval '1 day')::date);
  if b.cash_opening_date is not null and v_date < b.cash_opening_date then
    raise exception 'The cash budget starts on % (the starting cash): choose a later date', to_char(b.cash_opening_date, 'DD-MM-YYYY');
  end if;
  v_cash := case when b.cash_opening_date is null then 0 else erp.budget_cash_at(b.id, v_date) end;
  select coalesce(jsonb_object_agg(z.party, z.amount), '{}') into v_p
  from (select l.party, sum(l.amount) as amount from erp.budget_cash_lines l
        where l.budget_id = b.id and l.cash_date > v_date
          and (make_date(b.year, l.accrual_month, 1) + interval '1 month' - interval '1 day')::date <= v_date
        group by l.party) z;
  v_assets := coalesce((v_p->>'customers')::numeric, 0) + greatest(v_cash, 0);
  v_liab := coalesce((v_p->>'suppliers')::numeric, 0) + coalesce((v_p->>'creditors')::numeric, 0) + coalesce((v_p->>'staff')::numeric, 0)
          + coalesce((v_p->>'tax_igic')::numeric, 0) + coalesce((v_p->>'tax_irpf')::numeric, 0)
          + coalesce((v_p->>'social_security')::numeric, 0) + greatest(-v_cash, 0);
  return jsonb_build_object('budget_id', b.id, 'year', b.year, 'status', b.status, 'date', v_date,
    'opening', jsonb_build_object('date', b.cash_opening_date, 'amount', b.cash_opening, 'missing', b.cash_opening_date is null),
    'assets', jsonb_build_object('customers', coalesce((v_p->>'customers')::numeric, 0), 'cash', greatest(v_cash, 0)),
    'liabilities', jsonb_build_object('suppliers', coalesce((v_p->>'suppliers')::numeric, 0),
              'creditors', coalesce((v_p->>'creditors')::numeric, 0), 'staff', coalesce((v_p->>'staff')::numeric, 0),
              'tax_igic', coalesce((v_p->>'tax_igic')::numeric, 0), 'tax_irpf', coalesce((v_p->>'tax_irpf')::numeric, 0),
              'social_security', coalesce((v_p->>'social_security')::numeric, 0), 'financing_need', greatest(-v_cash, 0)),
    'total_assets', v_assets, 'total_liabilities', v_liab, 'net', v_assets - v_liab,
    'treasury', v_cash, 'tax_quarter', (extract(month from v_date)::int - 1) / 3 + 1);
end $function$
;
