-- =====================================================================
-- erp.pro_rata_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0020_pro_rata 0042_assets_integration 0162_pro_rata_cost 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.pro_rata_calc(p_company uuid, p_tax_type text, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_pr       erp.pro_rata;
  v_with     numeric;     -- operaciones con derecho a deducir
  v_total    numeric;     -- todas las operaciones (con derecho + exentas sin derecho)
  v_def      numeric;
  v_input    numeric;     -- cuotas soportadas del año
  v_deducted numeric;     -- deducido con la provisional
  v_should   numeric;
  v_adj      numeric;
  v_acc472   uuid;
  v_settled  boolean;
  v_now      numeric;     -- 0162: el ajuste que saldría hoy
  v_inv_tax  numeric; v_inv_ded numeric; v_inv numeric;   -- 0162: la parte de los bienes de inversión
  v_digits   int := (select posting_account_digits from erp.companies where id = p_company) - 1;
  v_end      text := case p_tax_type when 'VAT' then '1' else '2' end;
  v_done     boolean; v_old boolean; v_lines jsonb;
begin
  select * into v_pr from erp.pro_rata where company_id = p_company and tax_type = p_tax_type and year = p_year;
  if not found then
    raise exception 'The company has no % pro rata in %', p_tax_type, p_year;
  end if;

  -- Numerador y denominador: bases de las facturas EMITIDAS del año (sin IVA)
  select coalesce(sum(r.tax_base) filter (where r.rate_category <> 'exempt'), 0), coalesce(sum(r.tax_base), 0)
    into v_with, v_total
  from erp.v_invoice_register r
  where r.company_id = p_company and r.tax_type = p_tax_type and r.fiscal_year = p_year and r.invoice_type = 'sale'
    and r.rate_category not in ('retail_surcharge', 'intra_eu');
  -- 0163: las intracomunitarias, en el año en que nace el impuesto (art. 104.Seis LIVA) y sin los anticipos de bienes
  if p_tax_type = 'VAT' then
    select v_with + coalesce(sum(x.amount), 0), v_total + coalesce(sum(x.amount), 0) into v_with, v_total
    from erp.intra_eu_lines(p_company) x where x.op_key in ('E', 'S') and extract(year from x.posting_date) = p_year;
  end if;

  -- v0.35.0 · art. 104.Tres.2.º LIVA: las entregas de bienes de inversión no se computan en ningún término
  -- (las ventas de inmovilizado se facturan a su cuenta 20x / 21x / 22x)
  select v_with - coalesce(sum(l.amount * l.sign) filter (where c.rate_category <> 'exempt'), 0),
         v_total - coalesce(sum(l.amount * l.sign), 0)
    into v_with, v_total
  from erp.invoice_lines l
  join erp.invoices i on i.id = l.invoice_id
  join erp.fiscal_years fy on fy.id = i.fiscal_year_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  join erp.tax_codes c on c.code = l.tax_code
  where i.company_id = p_company and i.invoice_type = 'sale' and fy.year = p_year and c.tax_type = p_tax_type
    and left(g.account_no, 2) in ('20', '21', '22');
  -- 0162: sin operaciones no hay con qué calcular la definitiva. Se mantiene la provisional (antes, 100 %)
  v_def := case when v_total <= 0 then v_pr.provisional_pct else greatest(0, least(100, ceil(v_with / v_total * 100))) end;

  -- Cuotas soportadas del año y lo que se dedujo con la provisional
  select coalesce(sum(r.tax_amount), 0), coalesce(sum(r.deductible_amount), 0)
    into v_input, v_deducted
  from erp.v_invoice_register r
  where r.company_id = p_company and r.tax_type = p_tax_type and r.fiscal_year = p_year and r.invoice_type = 'purchase'
    and r.tax_amount <> 0 and r.surcharge_amount = 0 and (r.deductible or r.deductible_amount <> r.tax_amount);
  v_should := round(v_input * v_def / 100, 2);
  v_now := v_should - v_deducted;
  v_adj := coalesce(v_pr.regularization_amount, v_now);
  v_done := v_pr.entry_id is not null or v_pr.regularized_at is not null;
  v_old := v_done and (v_pr.definitive_pct is distinct from v_def or v_pr.regularization_amount is distinct from v_now);   -- 0162

  select s.input_account_id into v_acc472
  from erp.tax_setup s join erp.tax_codes c on c.code = s.tax_code
  where s.company_id = p_company and c.tax_type = p_tax_type and c.rate_category = 'standard' and s.input_account_id is not null
  limit 1;

  select exists (select 1 from erp.tax_settlements t where t.company_id = p_company and t.tax_type = p_tax_type
                 and t.year = p_year and t.quarter = 4 and t.status = 'posted') into v_settled;

  -- 0162: los bienes de inversión se ajustan en la 6342 / 6392, y lo demás en la 6341 / 6391 (PGC, quinta parte)
  if v_pr.entry_id is not null then
    select jsonb_agg(jsonb_build_object('account_no', g.account_no, 'debit', l.debit, 'credit', l.credit) order by l.line_no) into v_lines
    from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = v_pr.entry_id;
  else
    select coalesce(sum(round(r.tax_amount * k.base / (r.tax_base + r.moved_base), 2)), 0), coalesce(sum(round(r.deductible_amount * k.base / (r.tax_base + r.moved_base), 2)), 0)
      into v_inv_tax, v_inv_ded
    from erp.v_invoice_register r
    cross join lateral (select sum(l.sign * l.amount) as base from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id
                        where l.invoice_id = r.invoice_id and l.tax_code = r.tax_code and g.account_no ~ '^2[12]' and l.amount >= 3005.06) k
    where r.company_id = p_company and r.tax_type = p_tax_type and r.fiscal_year = p_year and r.invoice_type = 'purchase' and r.tax_base + r.moved_base <> 0
      and r.tax_amount <> 0 and r.surcharge_amount = 0 and (r.deductible or r.deductible_amount <> r.tax_amount) and k.base is not null;
    v_inv := round(v_inv_tax * v_def / 100, 2) - v_inv_ded;
    select coalesce(jsonb_agg(jsonb_build_object('account_no', x.acc, 'debit', greatest(x.amt, 0), 'credit', greatest(-x.amt, 0)) order by x.amt < 0, x.o), '[]'::jsonb) into v_lines
    from (values (1, (select account_no from erp.gl_accounts where id = v_acc472), v_adj),
                 (2, rpad(case when v_adj - v_inv < 0 then '6341' else '6391' end, v_digits, '0') || v_end, v_inv - v_adj),
                 (3, rpad(case when v_inv < 0 then '6342' else '6392' end, v_digits, '0') || v_end, -v_inv)) x(o, acc, amt)
    where x.amt <> 0;
  end if;

  return jsonb_build_object(
    'tax_type', p_tax_type, 'year', p_year,
    'provisional_pct', v_pr.provisional_pct,
    'operations_with_right', v_with, 'operations_total', v_total,
    'definitive_pct', coalesce(v_pr.definitive_pct, v_def),
    'input_tax', v_input, 'deducted', v_deducted, 'should_deduct', v_should,
    'adjustment', v_adj,
    'lines', v_lines,
    'current_pct', v_def, 'current_adjustment', v_now, 'outdated', v_old, 'no_operations', v_total <= 0,   -- 0162
    'regularized', v_done,
    'entry_no', (select entry_no from erp.journal_entries where id = v_pr.entry_id),
    'q4_settled', v_settled,
    'next_year_pct', (select provisional_pct from erp.pro_rata where company_id = p_company and tax_type = p_tax_type and year = p_year + 1));
end $function$
;
