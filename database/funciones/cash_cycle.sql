-- =====================================================================
-- erp.cash_cycle · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0109_horizontal_cycle_nof 0112_process_costing_wip   →   la vigente es la de 0112_process_costing_wip
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cash_cycle(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_fy    erp.fiscal_years;
  v_to    date;
  v_days  integer;
  v_open  boolean;
  a       record;
  -- saldos medios (activo en positivo, pasivo en positivo) y movimientos del periodo
  merch numeric := 0; mp numeric := 0; wip numeric := 0; fg numeric := 0; cust numeric := 0; supp numeric := 0;
  cons_merch numeric := 0; cons_mp numeric := 0; purch numeric := 0; prod numeric := 0; var71 numeric := 0; sales numeric := 0;
  nof_a numeric := 0; nof_p numeric := 0; inv_now numeric := 0; cust_now numeric := 0; supp_now numeric := 0;
  v_avg numeric;
  industrial boolean;
  pm_a numeric; pm_f numeric; pm_v numeric; pm_c numeric; pm_p numeric; cogs numeric;
  fm numeric;
  b jsonb;
  d numeric;
begin
  if not erp.can_report(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then return null; end if;
  v_to := least(coalesce(p_to_date, v_fy.ending_date), v_fy.ending_date);
  v_days := v_to - v_fy.starting_date + 1;
  v_open := exists (select 1 from erp.journal_entries e where e.fiscal_year_id = v_fy.id and e.entry_type = 'opening' and e.status = 'posted');

  for a in select * from erp.cycle_accounts(p_company, p_year, v_to) loop
    v_avg := case when v_open then (a.opening + a.closing) / 2 else a.closing end;
    -- existencias de cada fase (las fases no suman el deterioro, la 39; en las NOF sí resta, porque entra con el prefijo 3)
    if a.account_no like '30%' then merch := merch + v_avg; end if;
    if a.account_no ~ '^3[12]' then mp := mp + v_avg; end if;
    if a.account_no ~ '^3[34]' then wip := wip + v_avg; end if;
    if a.account_no like '35%' then fg := fg + v_avg; end if;
    -- clientes (sin anticipos de clientes ni envases) y proveedores (sin anticipos ni envases)
    if a.account_no ~ '^43[0-6]' then cust := cust + v_avg; cust_now := cust_now + a.closing; end if;
    if a.account_no ~ '^40[0-5]' then supp := supp - v_avg; supp_now := supp_now - a.closing; end if;
    -- movimientos del periodo (los gastos en positivo, las ventas en positivo)
    if a.account_no ~ '^(600|6060|6080|6090|610)' then cons_merch := cons_merch + a.flow; end if;
    if a.account_no ~ '^(60[12]|606[12]|608[12]|609[12]|61[12])' then cons_mp := cons_mp + a.flow; end if;
    if a.account_no like '60%' then purch := purch + a.flow; end if;
    if a.account_no ~ '^(60[12]|606[12]|608[12]|609[12]|61[12]|607|62|64|68)' then prod := prod + a.flow; end if;
    if a.account_no like '71%' then var71 := var71 + a.flow; end if;
    if a.account_no like '70%' then sales := sales - a.flow; end if;
    -- NOF a la fecha (H3): activo y pasivo corriente de la explotación, sin tesorería
    if a.account_no ~ '^(3|407|43[0-6]|44|460|47[0-3]|490)' then nof_a := nof_a + a.closing; end if;
    if a.account_no ~ '^(40[0-5]|41|438|465|466|47[5-7])' then nof_p := nof_p - a.closing; end if;
    if a.account_no like '3%' then inv_now := inv_now + a.closing; end if;
  end loop;

  industrial := abs(mp) + abs(wip) + abs(fg) + abs(cons_mp) > 0;
  cogs := prod + var71;                                   -- coste de ventas: producción ± variación de existencias (71)
  d := v_days::numeric;
  pm_a := case when industrial then case when cons_mp > 0 then round(mp / cons_mp * d, 1) end
               else case when cons_merch > 0 then round(merch / cons_merch * d, 1) end end;
  pm_f := case when industrial and prod > 0 then round(wip / prod * d, 1) end;
  pm_v := case when industrial and cogs > 0 then round(fg / cogs * d, 1) end;
  pm_c := case when sales > 0 then round(cust / sales * d, 1) end;
  pm_p := case when purch > 0 then round(supp / purch * d, 1) end;

  select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance', v_to) f;
  fm := coalesce((b->>'AC')::numeric, 0) - coalesce((b->>'PC')::numeric, 0);

  return jsonb_build_object(
    'to_date', v_to, 'days', v_days, 'with_opening', v_open, 'industrial', industrial,
    'pm_storage', pm_a, 'pm_production', pm_f, 'pm_sale', pm_v, 'pm_collection', pm_c, 'pm_payment', pm_p,
    'pmm_economic', case when pm_c is not null then coalesce(pm_a, 0) + coalesce(pm_f, 0) + coalesce(pm_v, 0) + pm_c end,
    'pmm_financial', case when pm_c is not null then coalesce(pm_a, 0) + coalesce(pm_f, 0) + coalesce(pm_v, 0) + pm_c - coalesce(pm_p, 0) end,
    'avg', jsonb_build_object('merch', merch, 'mp', mp, 'wip', wip, 'fg', fg, 'customers', cust, 'suppliers', supp),
    'flows', jsonb_build_object('cons_merch', cons_merch, 'cons_mp', cons_mp, 'purchases', purch, 'production', prod,
                                'cogs', cogs, 'sales', sales),
    'nof_assets', nof_a, 'nof_liabilities', nof_p, 'nof', nof_a - nof_p, 'fm', fm, 'fm_minus_nof', fm - (nof_a - nof_p),
    'inventory', inv_now, 'customers', cust_now, 'suppliers', supp_now);
end $function$
;
