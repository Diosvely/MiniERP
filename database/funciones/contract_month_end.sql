-- =====================================================================
-- erp.contract_month_end · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contract_month_end(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_to date; v_fy erp.fiscal_years; x record; k erp.contracts; v_entry uuid; v_n int; v_ids int[] := '{}'; v_lab text;
  v_a numeric; v_l numeric; v_i numeric; v_dot numeric; v_rev numeric; v_inc numeric := 0; v_mov numeric := 0; v_ct int := 0;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_to := (make_date(p_year, p_month, 1) + interval '1 month')::date - 1;
  v_fy := erp.open_year_of(p_company, v_to);
  v_lab := lpad(p_month::text, 2, '0') || '/' || p_year;
  if (select status from erp.accounting_periods where fiscal_year_id = v_fy.id and v_to between starting_date and ending_date) <> 'open' then
    raise exception 'The month % is closed: reopen it first', v_lab;
  end if;
  perform pg_advisory_xact_lock(hashtext('contracts/' || p_company));
  if exists (select 1 from erp.contract_months m where m.company_id = p_company and (m.year, m.month) > (p_year, p_month)) then
    raise exception 'A later month already has its contracts calculated';
  end if;
  for x in select f.* from erp.contract_figures(p_company, p_year, p_month) f join erp.contracts c on c.id = f.contract_id
           where c.status = 'open' order by c.code loop
    select * into k from erp.contracts where id = x.contract_id;
    if x.cost > x.estimated and k.measure = 'hours' then   -- 0135
      raise exception 'Contract % already has % hours of the % estimated: revise its hours first', k.code, x.cost, x.estimated;
    end if;
    if x.cost > x.estimated then
      raise exception 'Contract % has already spent % of the % estimated: revise its cost first', k.code, x.cost, x.estimated;
    end if;
    -- cuánto se mueve cada cuenta. La 4309 ya bajó con las certificaciones: antes = ingreso apuntado − certificado + pasivo apuntado
    v_l := greatest(-x.balance, 0) - greatest(-x.posted_balance, 0);
    v_a := greatest(x.balance, 0) - (x.posted_income - x.certified + greatest(-x.posted_balance, 0));
    v_i := x.income - x.posted_income;
    v_dot := greatest(x.provision_move, 0) - greatest(x.posted_move, 0);
    v_rev := greatest(-x.provision_move, 0) - greatest(-x.posted_move, 0);
    v_entry := null; v_n := 0;
    if v_a <> 0 or v_l <> 0 or v_i <> 0 or v_dot <> 0 or v_rev <> 0 then
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
      values (p_company, v_fy.id, v_to, 'Grado de avance de ' || v_lab || ' · ' || k.name, k.code || '-' || p_year || '-' || lpad(p_month::text, 2, '0'))
      returning id into v_entry;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
      select v_entry, p_company, row_number() over (order by q.o), q.acc, greatest(q.d, 0), greatest(-q.d, 0), q.txt
      from (values (1, k.asset_account_id, v_a, 'Hecho y sin certificar'), (2, k.liability_account_id, -v_l, 'Certificado de más: se debe obra al cliente'),
                   (3, k.income_account_id, -v_i, 'Ingreso por el avance del mes'), (4, k.expense_account_id, v_dot, 'Pérdida prevista del contrato'),
                   (5, k.provision_account_id, v_rev - v_dot, 'Provisión por contrato con pérdidas'), (6, k.reversal_account_id, -v_rev, 'La pérdida ya está en los costes: se devuelve la provisión')
           ) q(o, acc, d, txt) where q.d <> 0;
      v_ids := v_ids || erp.post_entry(v_entry);
    end if;
    insert into erp.contract_months (company_id, contract_id, year, month, estimated_cost, cost, income, income_month, certified, balance, provision, provision_move, entry_ids)
    values (p_company, k.id, p_year, p_month, x.estimated, x.cost, x.income, x.income_month, x.certified, x.balance, x.provision, x.provision_move,
            case when v_entry is null then '{}' else array[v_entry] end)
    on conflict (contract_id, year, month) do update set estimated_cost = excluded.estimated_cost, cost = excluded.cost, income = excluded.income,
      income_month = excluded.income_month, certified = excluded.certified, balance = excluded.balance, provision = excluded.provision,
      provision_move = excluded.provision_move, entry_ids = erp.contract_months.entry_ids || excluded.entry_ids, updated_at = now();
    v_inc := v_inc + x.income_month; v_mov := v_mov + x.provision_move; v_ct := v_ct + 1;
  end loop;
  if v_ct = 0 then raise exception 'There is no open contract in that month'; end if;
  return jsonb_build_object('contracts', v_ct, 'income', v_inc, 'provision_move', v_mov, 'entries', to_jsonb(v_ids));
end $function$
;
