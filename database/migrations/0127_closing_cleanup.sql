-- =====================================================================
-- 0127 · v0.88.0 · CIERRE Y LIMPIEZA: pendientes resueltos (ADR 0099)
-- ---------------------------------------------------------------------
-- Diseño v0.88.0 (20-12-2026). Solo dos pendientes cambian el cálculo; el resto son textos (ADR 0099):
--   · AF-45, CIERRE DEL EJERCICIO · si el paso «financiación» del checklist está pendiente (intereses sin devengar,
--     préstamos sin reclasificar a corto o cuotas vencidas), erp.year_closing_preview añade el aviso
--     «financing_pending». Como todo aviso, erp.close_fiscal_year no cierra salvo con p_accept_warnings: un cierre no
--     pasa en silencio por encima de un préstamo sin reclasificar.
--   · AF-61, FACTORING CON RECURSO DEVUELTO · el factor nos devuelve la factura: 430 D / 432 H (y 5209 D / 572 H), no
--     la 4315. Una factura cedida no es un efecto: vuelve a ser un cliente; si el cobro es dudoso, después va a la 436
--     como cualquier cliente. La comisión repercutida también va a la 430, y el cobro posterior sale de la 430.
--     La comisión de devolución repercutida no lleva IVA (indemnización, art. 78.Tres.1.º LIVA; AF-60).
-- Pruebas: fase 111 (nueva) y fase 91 (la devolución del factoring, de 4315 a 430). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) AF-45 · El aviso de financiación pendiente al cerrar el ejercicio
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.year_closing_preview(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy       erp.fiscal_years;
  v_prev     erp.fiscal_years;
  v_next     erp.fiscal_years;
  v_done     erp.year_closings;
  v_checks   jsonb := '[]';
  v_n        int;
  v_txt      text;
  v_result   numeric;
  v_res_no   text := erp.result_account_no(p_company);
  v_pl       jsonb;
  v_close    jsonb;
  v_reg      jsonb;   -- v0.44.0: regularización de los grupos 8 y 9 (cuenta, saldo y su 13x)
begin
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then
    raise exception 'Fiscal year % does not exist', p_year;
  end if;
  select * into v_prev from erp.fiscal_years where company_id = p_company and year = p_year - 1;
  select * into v_next from erp.fiscal_years where company_id = p_company and year = p_year + 1;
  select * into v_done from erp.year_closings where fiscal_year_id = v_fy.id and status = 'posted';

  -- 1) COMPROBACIONES · error = impide cerrar · warning = hay que aceptarlo · info = solo informa
  if v_prev.id is not null and v_prev.status = 'open'
     and exists (select 1 from erp.journal_entries where fiscal_year_id = v_prev.id and status = 'posted') then
    v_checks := v_checks || jsonb_build_object('code', 'previous_year_open', 'severity', 'error', 'detail', p_year - 1);
  end if;

  select count(*) into v_n from erp.journal_entries where fiscal_year_id = v_fy.id and status = 'draft';
  if v_n > 0 then
    v_checks := v_checks || jsonb_build_object('code', 'draft_entries', 'severity', 'error', 'detail', v_n);
  end if;

  -- Trimestres de IVA / IGIC sin liquidar (después del cierre ya no se podrán contabilizar)
  select string_agg(x.tax || ' ' || x.q || 'T', ', ' order by x.tax, x.q) into v_txt
  from (select case s.tax_type when 'VAT' then 'IVA' else 'IGIC' end as tax, q
        from erp.tax_settlement_setup s cross join generate_series(1, 4) q
        where s.company_id = p_company
          and not exists (select 1 from erp.tax_settlements t
                          where t.company_id = p_company and t.tax_type = s.tax_type
                            and t.year = p_year and t.quarter = q and t.status = 'posted')) x;
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'unsettled_quarters', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- Saldos anómalos graves (p. ej. caja acreedora): se arrastrarían al año siguiente
  select string_agg(a.account_no, ', ' order by a.account_no) into v_txt
  from erp.balance_anomalies(p_company, p_year) a where a.severity = 'error';
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'anomalies', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.35.0 · Inmovilizado sin amortizar hasta el final del ejercicio (la amortización es un gasto del año: NRV 2.ª)
  select string_agg(a.code, ', ' order by a.code) into v_txt
  from erp.fixed_assets a
  where a.company_id = p_company and a.status = 'active' and a.start_date <= v_fy.ending_date
    and erp.asset_depr_at(a.id, v_fy.ending_date) > erp.asset_posted(a.id);
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'assets_not_depreciated', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.36.0 · Periodificaciones de un ejercicio anterior sin revertir (el gasto o el ingreso se quedaría en el balance)
  select string_agg(a.code, ', ' order by a.code) into v_txt
  from erp.accruals a
  where a.company_id = p_company and a.status = 'active' and a.cutoff_date < v_fy.starting_date;
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'accruals_unreversed', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.37.0 · Inventario sin contabilizar (hay existencias o compras de aprovisionamientos) y provisiones sin revisar
  if not exists (select 1 from erp.inventory_counts c where c.fiscal_year_id = v_fy.id and c.status = 'posted')
     -- (solo si la empresa tiene cuentas de existencias: una de servicios con alguna compra suelta no tiene almacén)
     and exists (select 1 from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^3[0-6]') then
    v_checks := v_checks || jsonb_build_object('code', 'inventory_not_counted', 'severity', 'warning', 'detail', p_year);
  end if;
  select string_agg(pv.code, ', ' order by pv.code) into v_txt
  from erp.provisions pv
  where pv.company_id = p_company and pv.status = 'active'
    and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date < v_fy.starting_date)
    and not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                    and m.movement_date between v_fy.starting_date and v_fy.ending_date);
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'provisions_not_reviewed', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.41.0 · Impuesto sobre Sociedades: va antes de la regularización (en modo estricto, sin él no se cierra)
  if v_fy.status = 'open' and erp.pre_tax_result(p_company, v_fy.id) <> 0
     and not exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then
    v_checks := v_checks || jsonb_build_object('code', 'corporate_tax_missing',
      'severity', case when (select control_mode from erp.companies where id = p_company) = 'strict' then 'error' else 'warning' end,
      'detail', p_year);
  end if;
  -- …y después de contabilizarlo, la 473 (retenciones y pagos a cuenta) tiene que quedar a cero
  if v_fy.status = 'open' and exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then
    select string_agg(g.account_no, ', ') into v_txt from (
      select g.account_no from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
      where e.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted' and e.entry_type not in ('closing_pl', 'closing')
        and g.account_no like '473%' group by g.account_no having sum(l.debit - l.credit) <> 0) g;
    if v_txt is not null then
      v_checks := v_checks || jsonb_build_object('code', 'withholdings_left', 'severity', 'warning', 'detail', v_txt);
    end if;
  end if;

  -- v0.42.0 · el resultado del año anterior sigue en la 129: la junta aún no lo ha repartido (Operaciones societarias)
  if v_fy.status = 'open' and erp.equity_bal(p_company, '129', v_fy.ending_date) <> 0 then
    v_checks := v_checks || jsonb_build_object('code', 'result_not_distributed', 'severity', 'warning',
      'detail', erp.equity_bal(p_company, '129', v_fy.ending_date));
  end if;

  -- v0.44.0 · subvenciones de capital sin imputar este año (Subvenciones): la parte del año iría al año siguiente
  if v_fy.status = 'open' and exists (select 1 from erp.grants g where g.company_id = p_company and g.kind = 'capital' and g.status = 'active') then
    declare gy jsonb := erp.grant_year_end_preview(p_company, v_fy.ending_date);
    begin
      if (gy->>'imputation_total')::numeric > 0 or (gy->>'tax_total')::numeric > 0 then
        v_checks := v_checks || jsonb_build_object('code', 'grants_not_imputed', 'severity', 'warning', 'detail', gy->>'imputation_total');
      end if;
    end;
  end if;

  -- v0.88.0 (AF-45) · el paso 9 del checklist («financiación») sigue pendiente: intereses sin devengar, préstamos sin
  --    reclasificar a corto o cuotas vencidas sin contabilizar. Es un aviso: se puede cerrar aceptándolo
  --    El detalle es el número de préstamos vivos (los mismos que cuenta el paso 9)
  select count(*) into v_n from erp.loans l where l.company_id = p_company and l.status = 'active' and l.start_date <= v_fy.ending_date;
  if v_fy.status = 'open' and v_n > 0 then
    declare pv jsonb := erp.loan_year_end_preview(p_company, v_fy.ending_date);
    begin
      if (pv->>'overdue')::int > 0 or (pv->>'accrual_total')::numeric <> 0 or (pv->>'reclassification_total')::numeric <> 0 then
        v_checks := v_checks || jsonb_build_object('code', 'financing_pending', 'severity', 'warning', 'detail', v_n);
      end if;
    end;
  end if;

  if not exists (select 1 from erp.gl_accounts where company_id = p_company and account_no = v_res_no) then
    v_checks := v_checks || jsonb_build_object('code', 'result_account_created', 'severity', 'info', 'detail', v_res_no);
  end if;
  if v_next.id is null then
    v_checks := v_checks || jsonb_build_object('code', 'next_year_created', 'severity', 'info', 'detail', p_year + 1);
  elsif v_next.status = 'closed' then
    v_checks := v_checks || jsonb_build_object('code', 'next_year_closed', 'severity', 'error', 'detail', p_year + 1);
  end if;

  -- 2) REGULARIZACIÓN: cada cuenta de gastos e ingresos se salda al lado contrario; la diferencia, a la 129
  select -coalesce(sum(b.balance), 0),
         coalesce(jsonb_agg(jsonb_build_object('account_no', b.account_no, 'account_name', b.account_name,
                    'debit', greatest(-b.balance, 0), 'credit', greatest(b.balance, 0)) order by b.account_no), '[]')
    into v_result, v_pl
  from erp.year_account_balances(v_fy.id) b
  where left(b.account_no, 1) in ('6', '7');
  if v_result <> 0 then
    v_pl := v_pl || jsonb_build_object('account_no', v_res_no, 'account_name', 'Resultado del ejercicio',
                      'debit', greatest(-v_result, 0), 'credit', greatest(v_result, 0));
  end if;

  -- 2b) v0.44.0 · REGULARIZACIÓN DE LOS GRUPOS 8 Y 9: cada cuenta se salda contra su 13x. La subcuenta 13x: la primera
  --     que haya o, si no, se crea al cerrar.
  --     v0.60.8 (AF-16): la 13x la decide erp.closing_equity_target (800/802/900/902 → 133; 810/812/910/912 → 1340;
  --     811/813/911/913 → 1341; 82/92 → 135; 84/94 → 13 del mismo tercer dígito; 83 → 130). Una cuenta 8 o 9 sin regla
  --     no se adivina: error group_89_without_rule (se regulariza a mano antes de cerrar)
  select string_agg(b.account_no, ', ' order by b.account_no) into v_txt
  from erp.year_account_balances(v_fy.id) b
  where left(b.account_no, 1) in ('8', '9') and b.balance <> 0 and erp.closing_equity_target(b.account_no) is null;
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'group_89_without_rule', 'severity', 'error', 'detail', v_txt);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('account_no', r.account_no, 'account_name', r.account_name, 'balance', r.balance,
                    'target', coalesce((select min(g.account_no) from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting'
                                         and g.account_no like r.tp || '%'),
                                       (select rpad(r.tp, posting_account_digits - 1, '0') || '1' from erp.companies where id = p_company)))
                  order by r.account_no), '[]')
    into v_reg
  from (select b.account_no, b.account_name, b.balance,
               erp.closing_equity_target(b.account_no) as tp
        from erp.year_account_balances(v_fy.id) b where left(b.account_no, 1) in ('8', '9')) r
  where r.tp is not null;
  v_pl := v_pl
    || (select coalesce(jsonb_agg(jsonb_build_object('account_no', x->>'account_no', 'account_name', x->>'account_name',
                  'debit', greatest(-(x->>'balance')::numeric, 0), 'credit', greatest((x->>'balance')::numeric, 0)) order by x->>'account_no'), '[]')
        from jsonb_array_elements(v_reg) x)
    || (select coalesce(jsonb_agg(jsonb_build_object('account_no', t.target, 'account_name', erp.closing_equity_name(t.target),
                  'debit', greatest(t.bal, 0), 'credit', greatest(-t.bal, 0)) order by t.target), '[]')
        from (select x->>'target' as target, sum((x->>'balance')::numeric) as bal from jsonb_array_elements(v_reg) x group by 1) t where t.bal <> 0);

  -- 3) CIERRE: saldos de balance (grupos 1 a 5) después de la regularización, saldados al lado contrario
  select coalesce(jsonb_agg(jsonb_build_object('account_no', c.account_no, 'account_name', c.account_name,
                    'debit', greatest(-c.balance, 0), 'credit', greatest(c.balance, 0)) order by c.account_no), '[]')
    into v_close
  from (
    select b.account_no, b.account_name,
           b.balance + case when b.account_no = v_res_no then -v_result else 0 end
                     + coalesce((select sum((x->>'balance')::numeric) from jsonb_array_elements(v_reg) x where x->>'target' = b.account_no), 0) as balance
    from erp.year_account_balances(v_fy.id) b
    where left(b.account_no, 1) between '1' and '5'
    union all   -- la 129 aún sin movimientos
    select v_res_no, 'Resultado del ejercicio', -v_result
    where v_result <> 0
      and not exists (select 1 from erp.year_account_balances(v_fy.id) b where b.account_no = v_res_no)
    union all   -- v0.44.0: la 13x aún sin movimientos
    select t.target, erp.closing_equity_name(t.target), t.bal
    from (select x->>'target' as target, sum((x->>'balance')::numeric) as bal from jsonb_array_elements(v_reg) x group by 1) t
    where t.bal <> 0 and not exists (select 1 from erp.year_account_balances(v_fy.id) b where b.account_no = t.target)
  ) c
  where c.balance <> 0;

  return jsonb_build_object(
    'year', p_year, 'status', v_fy.status,
    'closing_date', v_fy.ending_date, 'opening_date', v_fy.ending_date + 1,
    'checks', v_checks,
    'can_close', v_fy.status = 'open' and not exists (select 1 from jsonb_array_elements(v_checks) c where c->>'severity' = 'error'),
    'has_warnings', exists (select 1 from jsonb_array_elements(v_checks) c where c->>'severity' = 'warning'),
    'result', coalesce(v_done.result, v_result),
    'result_account_no', v_res_no,
    'closing_pl_lines', v_pl,
    'closing_lines', v_close,
    'closed', v_done.id is not null,
    'closing_id', v_done.id,
    'entries', case when v_done.id is null then null else jsonb_build_object(
       'closing_pl', (select entry_no from erp.journal_entries where id = v_done.closing_pl_entry_id),
       'closing',    (select entry_no from erp.journal_entries where id = v_done.closing_entry_id),
       'opening',    (select entry_no from erp.journal_entries where id = v_done.opening_entry_id)) end,
    'can_reopen', v_done.id is not null and coalesce(v_next.status, 'open') = 'open');
end $function$
;


-- ---------------------------------------------------------------------
-- 2) AF-61 · La cuenta del impagado: 4315 para letras y pagarés; la del cliente (430) para una factura cedida
-- ---------------------------------------------------------------------
create or replace function erp.bill_unpaid_account(v erp.bills) returns uuid
language sql security definer set search_path = erp, public as $$
  select case when v.instrument = 'factoring' then bp.gl_account_id
              else erp.bill_account(v.company_id, erp.bill_root(v.direction, bp.partner_type), 'unpaid') end
  from erp.business_partners bp where bp.id = v.partner_id;
$$;
revoke all on function erp.bill_unpaid_account(erp.bills) from public, anon, authenticated;

-- ---------- Impagado (con descontados y factoring con recurso) ----------
--   en cartera: 4315 D / 4310 H · en gestión: 4315 D / 4312 H · descontado: 4315 D / 4311 H y 5208 D / 572 H ·
--   cedido con recurso y devuelto: 430 D / 432 H y 5209 D / 572 H (AF-61). La comisión de devolución: 626 D / 572 H, o
--   repercutida al cliente, sin IVA (AF-60): a la misma cuenta del impagado / 572 H
create or replace function erp.bill_unpaid(p_bill uuid, p_date date, p_fee numeric default 0, p_charge boolean default false)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v      erp.bills;
  v_pn   text;
  v_fee  numeric := round(coalesce(p_fee, 0), 2);
  v_bank uuid;
  v_debt numeric := 0;
  v_kind text;
  v_e    record;
begin
  v := erp.open_bill(p_bill, p_date);
  if v.direction <> 'receivable' then raise exception 'Only receivable bills can be unpaid'; end if;
  if v.status not in ('portfolio', 'collection', 'discounted', 'factored') then
    raise exception 'This bill is not pending (status %)', v.status;
  end if;
  if p_date < v.due_date then raise exception 'A bill is unpaid only from its due date (%)', v.due_date; end if;
  if v_fee < 0 then raise exception 'The bank fee cannot be negative'; end if;
  if v_fee > 0 and v.status = 'portfolio' then raise exception 'Bank fees only apply to bills sent to the bank'; end if;
  select bp.name into v_pn from erp.business_partners bp where bp.id = v.partner_id;
  select r.bank_account_id into v_bank from erp.bill_remittances r where r.id = v.remittance_id;
  if v.status in ('discounted', 'factored') then
    v_debt := v.amount;                                   -- el banco nos carga lo que adelantó
    v_kind := case v.status when 'discounted' then 'discount' else 'factoring' end;
  end if;

  select * into v_e from erp.bill_post(v.company_id, p_date,
    'Impagado ' || case v.instrument when 'factoring' then 'factoring ' || v.bill_no else erp.bill_label(v.instrument, v.bill_no) end
    || ' · ' || v_pn, v.bill_no, jsonb_build_array(
      jsonb_build_object('a', erp.bill_unpaid_account(v), 'd', v.amount + case when p_charge then v_fee else 0 end, 'p', v.partner_id),
      jsonb_build_object('a', erp.bill_bank_account(v.company_id, null, 'fee'), 'd', case when p_charge then 0 else v_fee end),
      jsonb_build_object('a', case when v_kind is not null then erp.bill_bank_account(v.company_id, v_kind, 'debt') end, 'd', v_debt),
      jsonb_build_object('a', erp.bill_state_account(v, v.status), 'c', v.amount, 'p', v.partner_id),
      jsonb_build_object('a', v_bank, 'c', v_fee + v_debt)));

  update erp.bills set status = 'unpaid', expenses = case when p_charge then v_fee else 0 end where id = v.id;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, fee, charged, cash_account_id)
  values (v.id, v.company_id, 'unpaid', p_date, v.status, 'unpaid', v_e.entry_id, v_fee, coalesce(p_charge, false) and v_fee > 0, v_bank);
  return v_e.entry_no;
end $$;

-- ---------- Cobrar un impagado: 57 D / 4315 H (la factura cedida devuelta, 57 D / 430 H), con los gastos repercutidos ----------
create or replace function erp.recover_bill(p_bill uuid, p_date date, p_cash_account_no text)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v erp.bills; v_cash erp.gl_accounts; v_pn text; v_e record;
begin
  v := erp.open_bill(p_bill, p_date);
  if v.status <> 'unpaid' then raise exception 'Only unpaid bills can be recovered'; end if;
  v_cash := erp.bill_cash(v.company_id, p_cash_account_no);
  select bp.name into v_pn from erp.business_partners bp where bp.id = v.partner_id;
  select * into v_e from erp.bill_post(v.company_id, p_date,
    'Cobro del impagado ' || case v.instrument when 'factoring' then 'factoring ' || v.bill_no else erp.bill_label(v.instrument, v.bill_no) end
    || ' · ' || v_pn, v.bill_no, jsonb_build_array(
      jsonb_build_object('a', v_cash.id, 'd', v.amount + v.expenses),
      jsonb_build_object('a', erp.bill_unpaid_account(v), 'c', v.amount + v.expenses, 'p', v.partner_id)));
  update erp.bills set status = 'recovered' where id = v.id;
  insert into erp.bill_events (bill_id, company_id, event, event_date, from_status, to_status, entry_id, cash_account_id)
  values (v.id, v.company_id, 'recover', p_date, 'unpaid', 'recovered', v_e.entry_id, v_cash.id);
  return v_e.entry_no;
end $$;
