-- =====================================================================
-- 0165 · v1.21.10 · CADA BIEN CON SU FACTURA Y LEASING CON IMPUESTO NO DEDUCIBLE (auditoría 07, ADR 0141)
-- ---------------------------------------------------------------------
--   1. El impuesto no deducible de una cuota de leasing es gasto del año (631), no menos deuda (ICAC, BOICAC 143, consulta 4).
--      La comprobación de financiación mira la deuda que dice el cuadro, no lo que apuntó el asiento.
--   2. Un abono anterior a la puesta en uso entra una sola vez en el coste (PGC, NRV 2.ª). La reversión de un deterioro tiene como
--      tope el valor que tendría el bien sin deteriorar, con sus cambios de vida útil (NRV 2.ª, apartado 2.2).
--   3. Cada bien guarda su línea de compra y de venta. Un abono que puede ser de varios bienes pide elegir cuál.
--   4. Una factura que descuenta un anticipo del 100 % puede sumar cero, en compras y en ventas.
-- No cambia ningún asiento registrado. Va después de la 0164. Pruebas: fase 147. Re-ejecutable.
-- =====================================================================

alter table erp.fixed_assets add column if not exists invoice_line_no integer;
alter table erp.fixed_assets add column if not exists disposal_line_no integer;
alter table erp.invoice_lines add column if not exists corrected_line_no integer;
alter table erp.invoice_lines add column if not exists credited_asset uuid;
comment on column erp.fixed_assets.invoice_line_no is 'Línea de la factura de compra de la que sale el bien (ADR 0141)';
comment on column erp.fixed_assets.disposal_line_no is 'Línea de la factura de venta con la que se dio de baja (ADR 0141)';
comment on column erp.invoice_lines.corrected_line_no is 'En una rectificativa, la línea de la factura original que corrige (ADR 0141)';
comment on column erp.invoice_lines.credited_asset is 'En una rectificativa de compra, el bien que se eligió. El ajuste de su coste está en asset_events (ADR 0141)';

-- Las fichas que ya existen: solo cuando no hay duda, porque su factura tiene una única línea en esa cuenta
update erp.fixed_assets a set invoice_line_no = (select min(l.line_no) from erp.invoice_lines l where l.invoice_id = a.invoice_id and l.gl_account_id = a.asset_account_id)
where a.invoice_id is not null and a.invoice_line_no is null
  and (select count(*) from erp.invoice_lines l where l.invoice_id = a.invoice_id and l.gl_account_id = a.asset_account_id) = 1;
update erp.fixed_assets a set disposal_line_no = (select min(l.line_no) from erp.invoice_lines l where l.invoice_id = a.disposal_invoice_id and l.gl_account_id = a.asset_account_id)
where a.disposal_invoice_id is not null and a.disposal_line_no is null
  and (select count(*) from erp.invoice_lines l where l.invoice_id = a.disposal_invoice_id and l.gl_account_id = a.asset_account_id) = 1;

create or replace view erp.v_fixed_assets with (security_invoker = true) as
SELECT a.id,
    a.company_id,
    a.code,
    a.name,
    a.class_code,
    c.name AS class_name,
    c.name_en AS class_name_en,
    c.max_pct,
    ga.account_no AS asset_account_no,
    ga.name AS asset_account_name,
    gd.account_no AS depreciation_account_no,
    ge.account_no AS expense_account_no,
    a.acquisition_date,
    a.start_date,
    a.cost,
    a.residual_value,
    a.useful_life_months,
    round((1200.0 / (a.useful_life_months)::numeric), 2) AS annual_pct,
    COALESCE(d.posted, (0)::numeric) AS accumulated,
    ((a.cost - COALESCE(d.posted, (0)::numeric)) - erp.asset_impairment_at(a.id, 'infinity'::date)) AS net_book_value,
    d.last_period,
    a.status,
    a.disposal_date,
    a.disposal_price,
    i.invoice_no,
    i.external_document_no,
    ie.entry_no AS invoice_entry_no,
    fy.year AS invoice_year,
    di.invoice_no AS disposal_invoice_no,
    de.entry_no AS disposal_entry_no,
    dfy.year AS disposal_year,
    erp.asset_impairment_at(a.id, 'infinity'::date) AS impairment,
    ( SELECT COALESCE(jsonb_agg(jsonb_build_object('kind', ev.kind, 'date', ev.event_date, 'amount', ev.amount, 'recoverable', ev.recoverable, 'entry_no', ee.entry_no, 'year', efy.year, 'invoice_no', COALESCE(ei.external_document_no, ei.invoice_no)) ORDER BY ev.event_date, ev.created_at), '[]'::jsonb) AS "coalesce"
           FROM (((erp.asset_events ev
             LEFT JOIN erp.journal_entries ee ON ((ee.id = ev.entry_id)))
             LEFT JOIN erp.fiscal_years efy ON ((efy.id = ee.fiscal_year_id)))
             LEFT JOIN erp.invoices ei ON ((ei.id = ev.invoice_id)))
          WHERE (ev.asset_id = a.id)) AS events,
    a.invoice_id,
    a.invoice_line_no,
    a.disposal_invoice_id,
    a.disposal_line_no
   FROM (((((((((((erp.fixed_assets a
     JOIN erp.gl_accounts ga ON ((ga.id = a.asset_account_id)))
     JOIN erp.gl_accounts gd ON ((gd.id = a.depreciation_account_id)))
     JOIN erp.gl_accounts ge ON ((ge.id = a.expense_account_id)))
     LEFT JOIN erp.depreciation_classes c ON ((c.code = a.class_code)))
     LEFT JOIN LATERAL ( SELECT sum(x.amount) AS posted,
            max(x.period_end) AS last_period
           FROM erp.asset_depreciations x
          WHERE (x.asset_id = a.id)) d ON (true))
     LEFT JOIN erp.invoices i ON ((i.id = a.invoice_id)))
     LEFT JOIN erp.journal_entries ie ON ((ie.id = i.entry_id)))
     LEFT JOIN erp.fiscal_years fy ON ((fy.id = ie.fiscal_year_id)))
     LEFT JOIN erp.invoices di ON ((di.id = a.disposal_invoice_id)))
     LEFT JOIN erp.journal_entries de ON ((de.id = a.disposal_entry_id)))
     LEFT JOIN erp.fiscal_years dfy ON ((dfy.id = de.fiscal_year_id)));

-- ---------- 2 · Lo amortizado a una fecha, con o sin los deterioros ----------
CREATE OR REPLACE FUNCTION erp.asset_depr_calc(p_asset uuid, p_date date, p_impairment boolean)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  a      erp.fixed_assets;
  e      record;
  v_t    date;        -- inicio del tramo
  v_d    numeric;     -- amortizado al inicio del tramo
  v_rem  numeric;     -- lo que queda por amortizar al inicio del tramo
  v_at   numeric;
  v_life int; v_res numeric;   -- 0137: la vida y el residual vigentes en cada tramo
begin
  select * into a from erp.fixed_assets where id = p_asset;
  if not found or p_date < a.start_date then return 0; end if;
  select c.old_life_months, c.old_residual into v_life, v_res from erp.asset_estimate_changes c where c.asset_id = a.id order by c.effective_date limit 1;
  v_life := coalesce(v_life, a.useful_life_months); v_res := coalesce(v_res, a.residual_value);
  if not exists (select 1 from erp.asset_events x where x.asset_id = a.id and x.event_date <= p_date)
     and not exists (select 1 from erp.asset_estimate_changes c where c.asset_id = a.id and c.effective_date <= p_date) then
    return erp.asset_accumulated_at(erp.asset_cost_at(a.id, p_date), v_res, v_life, a.start_date, p_date);
  end if;
  v_t := a.start_date - 1; v_d := 0;      -- el día antes de empezar: 0 meses transcurridos
  v_rem := erp.asset_cost_at(a.id, a.start_date) - v_res;   -- 0165: lo abonado hasta ese día ya está en el coste inicial
  for e in
    select x.event_date as d, x.created_at as at, 0 as ord, case x.kind when 'impairment' then -x.amount else x.amount end as delta, null::int as life
    from erp.asset_events x where x.asset_id = a.id and x.event_date <= p_date
      and case x.kind when 'cost_adjustment' then x.event_date > a.start_date else p_impairment end   -- 0165
    union all
    select c.effective_date - 1, c.created_at, 1, c.old_residual - c.new_residual, c.new_life_months
    from erp.asset_estimate_changes c where c.asset_id = a.id and c.effective_date <= p_date
    order by 1, 3, 2
  loop
    v_at := erp.asset_tranche_at(v_life, a.start_date, v_t, v_d, v_rem, e.d);
    v_rem := v_rem - (v_at - v_d) + e.delta;
    v_d := v_at; v_t := e.d; v_life := coalesce(e.life, v_life);
  end loop;
  return erp.asset_tranche_at(v_life, a.start_date, v_t, v_d, v_rem, p_date);
end $function$
;

create or replace function erp.asset_depr_at(p_asset uuid, p_date date) returns numeric language sql stable set search_path to 'erp', 'public' as $$
  select erp.asset_depr_calc(p_asset, p_date, true);
$$;

-- ---------- 3 · Qué bienes puede corregir una rectificativa ----------
-- Una fila por línea de la factura en una cuenta de inmovilizado, con el bien que salió de ella (en una venta, el que se dio de baja)
create or replace function erp.credit_asset_options(p_invoice uuid)
returns table(line_no integer, account_no text, description text, amount numeric, asset_id uuid, asset_code text, asset_name text)
language sql stable set search_path to 'erp', 'public' as $$
  with i as (select * from erp.invoices where id = p_invoice),
  l as (select x.line_no, x.gl_account_id, g.account_no, coalesce(x.description, '') as description, x.amount from erp.invoice_lines x join erp.gl_accounts g on g.id = x.gl_account_id
        where x.invoice_id = p_invoice and g.account_no ~ '^2[012]' and x.advance_invoice_id is null),
  f as (select a.id, a.code, a.name, a.cost, a.asset_account_id, case i.invoice_type when 'purchase' then a.invoice_line_no else a.disposal_line_no end as n
        from erp.fixed_assets a cross join i where case i.invoice_type when 'purchase' then a.invoice_id else a.disposal_invoice_id end = p_invoice)
  select l.line_no, l.account_no, l.description, l.amount, f.id, f.code, f.name from l left join f on f.n = l.line_no and f.asset_account_id = l.gl_account_id
  union all   -- fichas antiguas que no saben de qué línea salieron
  select null, g.account_no, '', f.cost, f.id, f.code, f.name from f join erp.gl_accounts g on g.id = f.asset_account_id where f.n is null
  order by 1 nulls last, 6;
$$;

-- Lo que queda de una línea de venta después de sus rectificativas
create or replace function erp.sale_line_left(p_invoice uuid, p_line integer) returns numeric language sql stable set search_path to 'erp', 'public' as $$
  select l.amount * l.sign + coalesce((select sum(k.amount * k.sign) from erp.invoice_lines k join erp.invoices c on c.id = k.invoice_id
           where c.corrected_invoice_id = l.invoice_id and c.document_kind = 'credit_memo' and k.gl_account_id = l.gl_account_id
             and (k.corrected_line_no = l.line_no or (k.corrected_line_no is null and (select count(*) from erp.invoice_lines z where z.invoice_id = l.invoice_id and z.gl_account_id = l.gl_account_id) = 1))), 0)
  from erp.invoice_lines l where l.invoice_id = p_invoice and l.line_no = p_line;
$$;

create or replace function erp.tg_invoice_line_asset_cost() returns trigger language plpgsql security definer set search_path to 'erp', 'public' set jit to 'off' as $function$
declare v_inv erp.invoices; v_orig erp.invoices; a erp.fixed_assets; v_delta numeric; v_acc text; v_lines int; v_line int; v_ids uuid[];
begin
  if coalesce(current_setting('erp.deleting_company', true), '') = 'on' then return new; end if;
  select * into v_inv from erp.invoices where id = new.invoice_id;
  if v_inv.document_kind <> 'credit_memo' or v_inv.corrected_invoice_id is null or new.advance_invoice_id is not null then return new; end if;
  select g.account_no into v_acc from erp.gl_accounts g where g.id = new.gl_account_id;
  if v_acc !~ '^2[012]' then return new; end if;
  select * into v_orig from erp.invoices where id = v_inv.corrected_invoice_id;
  select count(*), min(l.line_no) into v_lines, v_line from erp.invoice_lines l
  where l.invoice_id = v_orig.id and l.gl_account_id = new.gl_account_id and l.advance_invoice_id is null;
  if new.corrected_line_no is not null then
    if not exists (select 1 from erp.invoice_lines l where l.invoice_id = v_orig.id and l.line_no = new.corrected_line_no and l.gl_account_id = new.gl_account_id) then
      raise exception 'Invoice % has no line % on account %', coalesce(v_orig.external_document_no, v_orig.invoice_no), new.corrected_line_no, v_acc;
    end if;
    v_line := new.corrected_line_no;
  elsif v_lines <> 1 then v_line := null;
  end if;

  if v_inv.invoice_type = 'sale' then
    -- 0165: una venta que ya dio de baja un bien no se abona por detrás: el coste volvería al balance sin su bien
    select array_agg(x.id order by x.code) into v_ids from erp.fixed_assets x
    where x.disposal_invoice_id = v_orig.id and x.asset_account_id = new.gl_account_id and (v_line is null or coalesce(x.disposal_line_no, v_line) = v_line);
    if v_ids is not null then
      select * into a from erp.fixed_assets where id = v_ids[1];
      raise exception 'Asset % was disposed with invoice %: undo the disposal before crediting the sale', a.code, v_orig.invoice_no;
    end if;
    if v_line is null and v_lines > 1 then
      raise exception 'Invoice % has several lines on account %: choose which one the credit memo corrects', v_orig.invoice_no, v_acc;
    end if;
    return new;
  end if;

  if new.credited_asset is not null then
    select array_agg(x.id) into v_ids from erp.fixed_assets x where x.id = new.credited_asset and x.invoice_id = v_orig.id and x.asset_account_id = new.gl_account_id;
    if v_ids is null then raise exception 'The asset chosen does not come from invoice %', coalesce(v_orig.external_document_no, v_orig.invoice_no); end if;
  else
    select array_agg(x.id) into v_ids from erp.fixed_assets x
    where x.invoice_id = v_orig.id and x.asset_account_id = new.gl_account_id and (v_line is null or x.invoice_line_no = v_line or (x.invoice_line_no is null and v_lines = 1));
  end if;
  if v_ids is null then return new; end if;   -- sin ficha todavía: el coste se propone ya con el abono
  if cardinality(v_ids) > 1 or (v_line is null and new.credited_asset is null) then
    raise exception 'Invoice % has several lines on account %: choose which one the credit memo corrects', coalesce(v_orig.external_document_no, v_orig.invoice_no), v_acc;
  end if;
  select * into a from erp.fixed_assets where id = v_ids[1];
  v_delta := round(new.amount * new.sign, 2)   -- 0162: con su impuesto no deducible, que también baja de la cuenta
             + coalesce((select c.nondeductible from erp.v_invoice_line_costs c where c.invoice_id = new.invoice_id and c.line_no = new.line_no), 0);
  if a.status <> 'active' then raise exception 'Asset % is disposed: its purchase can no longer be credited', a.code; end if;
  if exists (select 1 from erp.asset_depreciations d where d.asset_id = a.id and d.period_end > v_inv.posting_date) then
    raise exception 'Asset % is already depreciated after %: cancel that depreciation first', a.code, v_inv.posting_date;
  end if;
  if exists (select 1 from erp.asset_events x where x.asset_id = a.id and x.event_date > v_inv.posting_date) then
    raise exception 'Asset % has a later impairment or adjustment', a.code;
  end if;
  if a.cost + v_delta <= a.residual_value then
    raise exception 'The credit memo leaves asset % without depreciable cost: retire it in Fixed assets instead', a.code;
  end if;
  insert into erp.asset_events (asset_id, company_id, kind, event_date, amount, invoice_id)
  values (a.id, a.company_id, 'cost_adjustment', v_inv.posting_date, v_delta, v_inv.id);
  update erp.fixed_assets set cost = cost + v_delta where id = a.id;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION erp.reverse_asset_impairment(p jsonb)
 RETURNS TABLE(entry_no integer, amount numeric, net_book_value numeric, capped boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  a       erp.fixed_assets;
  v_date  date := (p->>'reversal_date')::date;
  v_rec   numeric := round((p->>'recoverable_value')::numeric, 2);
  v_nbv   numeric;
  v_max   numeric;
  v_amt   numeric;
  v_no    text;
  v_entry uuid;
  v_n     int;
begin
  select * into a from erp.fixed_assets where id = (p->>'asset_id')::uuid;
  if not found then raise exception 'Asset not found'; end if;
  if not erp.can_write(a.company_id) then raise exception 'No permission to register fixed assets in this company'; end if;
  -- v0.90.0 (0129): el deterioro del fondo de comercio no se revierte nunca (PGC, NRV 6.ª, apartado 2)
  if (select account_no from erp.gl_accounts where id = a.asset_account_id) like '204%' then
    raise exception 'Goodwill impairment is never reversed';
  end if;
  perform erp.asset_event_check(a, v_date);
  if erp.asset_impairment_at(a.id, v_date) <= 0 then raise exception 'Asset % has no impairment to reverse', a.code; end if;
  if v_rec is null or v_rec < 0 then raise exception 'Give the new recoverable value'; end if;
  v_nbv := erp.asset_net_value_at(a.id, v_date);
  -- valor neto sin deterioro: coste − la amortización del plan original a esa fecha
  v_max := least(erp.asset_impairment_at(a.id, v_date),
                 (erp.asset_cost_at(a.id, v_date) - erp.asset_depr_calc(a.id, v_date, false)) - v_nbv);   -- 0165: con sus cambios de vida y de coste
  v_amt := least(v_rec - v_nbv, v_max);
  if v_amt <= 0 then raise exception 'No reversal: the recoverable value (%) is not above the net book value (%)', v_rec, v_nbv; end if;
  v_no := (select account_no from erp.gl_accounts where id = a.asset_account_id);
  v_entry := erp.adjust_post(a.company_id, v_date, 'Reversión del deterioro de ' || a.code || ' · ' || a.name, null,
    erp.asset_impairment_account(a.company_id, v_no, 'allowance'), erp.asset_impairment_account(a.company_id, v_no, 'reversal'), v_amt);
  insert into erp.asset_events (asset_id, company_id, kind, event_date, amount, recoverable, entry_id)
  values (a.id, a.company_id, 'reversal', v_date, v_amt, v_rec, v_entry);
  perform set_config('erp.asset_engine', 'on', true);
  v_n := erp.adjust_finish(v_entry);
  perform set_config('erp.asset_engine', 'off', true);
  entry_no := v_n; amount := v_amt; net_book_value := v_nbv + v_amt; capped := v_rec - v_nbv > v_max;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.create_fixed_asset(p jsonb)
 RETURNS TABLE(asset_id uuid, code text, warnings jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_acc     erp.gl_accounts;
  v_class   erp.depreciation_classes;
  v_life    int := (p->>'useful_life_months')::int;
  v_start   date := (p->>'start_date')::date;
  v_acq     date := coalesce((p->>'acquisition_date')::date, (p->>'start_date')::date);
  v_cost    numeric := round((p->>'cost')::numeric, 2);
  v_res     numeric := round(coalesce((p->>'residual_value')::numeric, 0), 2);
  v_code    text;
  v_id      uuid;
  v_warn    jsonb := '[]';
  v_pct     numeric;
  v_line    int := nullif(p->>'invoice_line_no', '')::int;   -- 0165
  v_lines   int;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register fixed assets in this company'; end if;
  if coalesce(btrim(p->>'name'), '') = '' then raise exception 'The asset needs a name'; end if;
  select * into v_acc from erp.gl_accounts
  where company_id = v_company and account_no = p->>'asset_account_no' and account_type = 'posting';
  if not found or left(v_acc.account_no, 2) not in ('20', '21', '22') then
    raise exception 'Choose the asset account (20x, 21x or 22x)';
  end if;
  if left(v_acc.account_no, 3) in ('210', '220') then
    raise exception 'Land is not depreciated (NRV 2.ª): account % cannot be a depreciable asset', v_acc.account_no;
  end if;
  if v_cost is null or v_cost <= 0 then raise exception 'The cost must be greater than zero'; end if;
  if v_res < 0 or v_res >= v_cost then raise exception 'The residual value must be between zero and the cost'; end if;
  if v_life is null or v_life <= 0 then raise exception 'The useful life must be at least one month'; end if;
  if v_start is null then raise exception 'The start date (when the asset is ready for use) is required'; end if;
  if v_start < v_acq then raise exception 'The start date cannot be earlier than the acquisition date'; end if;
  if p->>'invoice_id' is not null and not exists (select 1 from erp.invoices i where i.id = (p->>'invoice_id')::uuid
       and i.company_id = v_company and i.invoice_type = 'purchase' and i.document_kind = 'invoice') then
    raise exception 'The invoice must be a received invoice of this company';
  end if;
  -- 0165: el bien sale de una línea de esa factura, en su misma cuenta
  if p->>'invoice_id' is not null then
    select count(*), coalesce(v_line, case when count(*) = 1 then min(l.line_no) end) into v_lines, v_line from erp.invoice_lines l
    where l.invoice_id = (p->>'invoice_id')::uuid and l.gl_account_id = v_acc.id and l.advance_invoice_id is null and (v_line is null or l.line_no = v_line);
    if v_lines = 0 then raise exception 'That invoice has no line on account %', v_acc.account_no; end if;
  end if;

  -- Coeficiente fiscal (LIS art. 12.1.a): el contable puede ser distinto; si supera el máximo o queda por debajo del
  -- mínimo (1 / período máximo), la diferencia se ajusta en el Impuesto sobre Sociedades
  if p->>'class_code' is not null then
    select * into v_class from erp.depreciation_classes where depreciation_classes.code = p->>'class_code';
    if not found then raise exception 'Unknown depreciation class: %', p->>'class_code'; end if;
    v_pct := round(1200.0 / v_life, 2);
    if v_pct > v_class.max_pct then
      v_warn := v_warn || jsonb_build_object('code', 'above_tax_max', 'rate', v_pct, 'max', v_class.max_pct);
    end if;
    if v_life > v_class.max_years * 12 then
      v_warn := v_warn || jsonb_build_object('code', 'below_tax_min', 'years', round(v_life / 12.0, 1), 'max_years', v_class.max_years);
    end if;
  end if;

  select 'INM-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.fixed_assets where company_id = v_company;
  insert into erp.fixed_assets (company_id, code, name, class_code, asset_account_id, depreciation_account_id, expense_account_id,
                                acquisition_date, start_date, cost, residual_value, useful_life_months, invoice_id, invoice_line_no)
  values (v_company, v_code, btrim(p->>'name'), p->>'class_code', v_acc.id,
          erp.asset_account_pair(v_company, v_acc.account_no, 'depreciation'), erp.asset_account_pair(v_company, v_acc.account_no, 'expense'),
          v_acq, v_start, v_cost, v_res, v_life, (p->>'invoice_id')::uuid, v_line)
  returning id into v_id;
  asset_id := v_id; code := v_code; warnings := v_warn;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.dispose_asset(p jsonb)
 RETURNS TABLE(entry_no integer, net_book_value numeric, result numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  a        erp.fixed_assets;
  v_date   date := (p->>'disposal_date')::date;
  v_inv    erp.invoices;
  v_price  numeric := 0;
  v_fy     uuid;
  v_entry  uuid;
  v_catch  numeric;
  v_acc    numeric;
  v_nbv    numeric;
  v_res    numeric;
  v_digits int;
  v_no     int;
  v_line   int := 0;
  v_imp    numeric;
  v_sline  int := nullif(p->>'invoice_line_no', '')::int;   -- 0165
  v_slines int;
begin
  select * into a from erp.fixed_assets where id = (p->>'asset_id')::uuid;
  if not found then raise exception 'Asset not found'; end if;
  if not erp.can_write(a.company_id) then raise exception 'No permission to register fixed assets in this company'; end if;
  if a.status <> 'active' then raise exception 'Asset % is already disposed', a.code; end if;
  if v_date is null then raise exception 'The disposal date is required'; end if;
  if v_date < a.start_date then raise exception 'The disposal date cannot be earlier than the start date'; end if;
  if exists (select 1 from erp.asset_events x where x.asset_id = a.id and x.event_date > v_date) then
    raise exception 'Asset % has a later impairment or adjustment', a.code;
  end if;
  if exists (select 1 from erp.asset_depreciations d where d.asset_id = a.id and d.period_end > v_date) then
    raise exception 'Asset % is already depreciated after %: cancel that depreciation first', a.code, v_date;
  end if;
  select id into v_fy from erp.fiscal_years where company_id = a.company_id and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;

  -- Factura de venta: emitida, de esta empresa, y con su línea en la cuenta del activo (eso es el precio)
  if p->>'invoice_id' is not null then
    select * into v_inv from erp.invoices i where i.id = (p->>'invoice_id')::uuid and i.company_id = a.company_id;
    if not found or v_inv.invoice_type <> 'sale' then raise exception 'The sale must be an issued invoice of this company'; end if;
    -- 0165: el precio es el de la línea de este bien, menos lo que se haya abonado
    select count(*), coalesce(v_sline, min(l.line_no)) into v_slines, v_sline from erp.invoice_lines l
    where l.invoice_id = v_inv.id and l.gl_account_id = a.asset_account_id and l.advance_invoice_id is null and (v_sline is null or l.line_no = v_sline);
    if v_slines = 0 then raise exception 'Invoice % has no line on the asset account', v_inv.invoice_no; end if;
    if v_slines > 1 then raise exception 'Invoice % sells several assets on that account: choose the line of this one', v_inv.invoice_no; end if;
    if exists (select 1 from erp.fixed_assets x where x.disposal_invoice_id = v_inv.id and coalesce(x.disposal_line_no, v_sline) = v_sline and x.asset_account_id = a.asset_account_id) then
      raise exception 'Invoice % is already used for another disposal', v_inv.invoice_no;
    end if;
    if exists (select 1 from erp.invoice_lines k join erp.invoices c on c.id = k.invoice_id where c.corrected_invoice_id = v_inv.id and k.gl_account_id = a.asset_account_id and k.corrected_line_no is null)
       and (select count(*) from erp.invoice_lines l where l.invoice_id = v_inv.id and l.gl_account_id = a.asset_account_id) > 1 then
      raise exception 'Invoice % has a credit memo that does not say which asset it corrects', v_inv.invoice_no;
    end if;
    v_price := erp.sale_line_left(v_inv.id, v_sline);
    if v_price <= 0 then raise exception 'The sale of this asset in invoice % is fully credited', v_inv.invoice_no; end if;
    if v_inv.fiscal_year_id <> v_fy then
      raise exception 'Invoice % is posted in another fiscal year (%): the sale and the disposal go together', v_inv.invoice_no, to_char(v_inv.posting_date, 'DD/MM/YYYY');
    end if;
  end if;

  v_catch := erp.asset_depr_at(a.id, v_date) - erp.asset_posted(a.id);
  v_acc := erp.asset_posted(a.id) + greatest(v_catch, 0);
  v_imp := erp.asset_impairment_at(a.id, v_date);                -- v0.37.0: deterioro acumulado
  v_nbv := a.cost - v_acc - v_imp;
  v_res := v_price - v_nbv;
  v_digits := (select posting_account_digits from erp.companies where id = a.company_id);

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (a.company_id, v_fy, v_date, left(case when v_inv.id is null then 'Baja de ' else 'Venta de ' end || a.code || ' · ' || a.name, 250),
          v_inv.invoice_no)
  returning id into v_entry;
  if v_catch > 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
      (v_entry, a.company_id, 1, a.expense_account_id, v_catch, 0, 'Amortización hasta la baja'),
      (v_entry, a.company_id, 2, a.depreciation_account_id, 0, v_catch, 'Amortización hasta la baja');
    v_line := 2;
    insert into erp.asset_depreciations (asset_id, company_id, period_end, amount, entry_id)
    values (a.id, a.company_id, v_date, v_catch, v_entry);
  end if;
  if v_acc > 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_line + 1, a.depreciation_account_id, v_acc, 0, 'Cancelación de la amortización acumulada');
    v_line := v_line + 1;
  end if;
  if v_imp > 0 then   -- v0.37.0: se cancela el deterioro acumulado (29x)
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_line + 1,
            erp.asset_impairment_account(a.company_id, (select account_no from erp.gl_accounts where id = a.asset_account_id), 'allowance'),
            v_imp, 0, 'Cancelación del deterioro');
    v_line := v_line + 1;
  end if;
  if a.cost - v_price <> 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_line + 1, a.asset_account_id,
            greatest(v_price - a.cost, 0), greatest(a.cost - v_price, 0), 'Baja del activo');
    v_line := v_line + 1;
  end if;
  if v_res <> 0 then
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, a.company_id, v_line + 1,
            erp.asset_result_account(a.company_id, (select account_no from erp.gl_accounts where id = a.asset_account_id), v_res),
            greatest(-v_res, 0), greatest(v_res, 0), case when v_res < 0 then 'Pérdida' else 'Beneficio' end || ' en la baja');
  end if;
  perform set_config('erp.asset_engine', 'on', true);
  v_no := erp.post_entry(v_entry);
  perform set_config('erp.asset_engine', 'off', true);

  update erp.fixed_assets set status = 'disposed', disposal_date = v_date, disposal_price = v_price,
                              disposal_invoice_id = v_inv.id, disposal_line_no = v_sline, disposal_entry_id = v_entry
  where id = a.id;
  entry_no := v_no; net_book_value := v_nbv; result := v_res;
  -- v0.44.0: lo que queda de sus subvenciones de capital, a resultados (NRV 18.ª)
  perform erp.grant_impute_rest(jsonb_build_object('grant_id', g.id, 'date', v_date))
  from erp.grants g
  where g.asset_id = a.id and g.kind = 'capital' and g.status = 'active' and (erp.grant_position(g.id)->>'unconditional')::boolean;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.cancel_disposal(p_asset uuid, p_date date DEFAULT NULL::date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.fixed_assets; v_no int;
begin
  select * into a from erp.fixed_assets where id = p_asset;
  if not found then raise exception 'Asset not found'; end if;
  if not erp.can_write(a.company_id) then raise exception 'No permission to register fixed assets in this company'; end if;
  if a.status <> 'disposed' then raise exception 'Asset % is not disposed', a.code; end if;
  -- v0.90.0 (0129): una permuta no se deshace desde aquí: también hay dos facturas y la ficha del bien recibido
  if exists (select 1 from erp.asset_operations o where o.kind = 'exchange' and o.given_asset_id = a.id) then
    raise exception 'Asset % was exchanged: an exchange cannot be undone from the asset (it also has two invoices)', a.code;
  end if;
  -- v0.44.0: primero se deshace la imputación de sus subvenciones que hizo la baja
  perform erp.grant_cancel(g.id) from erp.grants g
  where g.asset_id = a.id and g.status = 'imputed'
    and (select v.kind from erp.grant_events v where v.grant_id = g.id and v.status = 'posted' order by v.seq desc limit 1) = 'disposal';
  perform set_config('erp.asset_engine', 'on', true);
  v_no := erp.reverse_entry(a.disposal_entry_id, coalesce(p_date, a.disposal_date), 'Baja anulada');
  perform set_config('erp.asset_engine', 'off', true);
  delete from erp.asset_depreciations where entry_id = a.disposal_entry_id;
  update erp.fixed_assets set status = 'active', disposal_date = null, disposal_price = null,
                              disposal_invoice_id = null, disposal_line_no = null, disposal_entry_id = null
  where id = a.id;
  return v_no;
end $function$
;

-- ---------- 1 · El impuesto no deducible de una cuota de leasing, a su cuenta de gasto ----------
create or replace function erp.nondeductible_rows(p_work jsonb, p_code text, p_amount numeric, p_whole boolean, p_account uuid)
returns table(gl_account_id uuid, share numeric) language sql immutable set search_path to 'erp', 'public' as $$
  select p_account, p_amount where p_whole and p_account is not null and p_amount <> 0
  union all
  select d.gl_account_id, d.share from erp.nondeductible_split(p_work, p_code, p_amount, p_whole) d where not (p_whole and p_account is not null);
$$;

CREATE OR REPLACE FUNCTION erp.invoice_entry_lines(p jsonb)
 RETURNS TABLE(line_no integer, gl_account_id uuid, account_no text, account_name text, debit numeric, credit numeric, tax_code text, tax_base numeric, line_role text, src_line integer, amount numeric, sign integer, description text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_company   uuid := (p->>'company_id')::uuid;
  v_type      text := p->>'invoice_type';
  v_kind      text := coalesce(p->>'document_kind', 'invoice');
  v_partner   erp.business_partners;
  v_pacc      erp.gl_accounts;
  v_work      jsonb := '[]'::jsonb;   -- líneas ya validadas (sin tablas temporales)
  v_total     numeric := 0;
  v_n         int := 0;
  v_signed    numeric;
  v_sign      int;
  r           record;
  t           record;
  a           erp.gl_accounts;
  s           erp.tax_setup;
  tc          erp.tax_codes;
  v_comp      erp.companies;
  v_wh_code   text := nullif(btrim(p->>'withholding_code'), '');
  v_wh        erp.withholding_codes;
  v_whs       erp.withholding_setup;
  v_base_total numeric := 0;
  v_wh_amt    numeric := 0;
  v_nd        boolean;              -- compras de un comerciante en recargo de equivalencia: nada es deducible
  v_re        numeric;
  v_side_acc  uuid;
  v_posting   date := coalesce(nullif(p->>'posting_date', ''), p->>'invoice_date')::date;
  v_pr        numeric;              -- prorrata provisional del año (null = deducción total)
  v_ded       numeric;
  v_adv_nd    numeric;              -- 0162: impuesto no deducible que sale de la cuenta del anticipo
  v_whole     boolean := coalesce(current_setting('erp.loan_engine', true), '') = 'on';   -- 0162: la cuota de un leasing
  v_nd_acc    uuid := nullif(current_setting('erp.loan_nd_account', true), '')::uuid;   -- 0165: la cuenta de su impuesto no deducible
  u           record;
  v_adv_for   text := erp.invoice_advance_for(p);   -- 0163: el anticipo intracomunitario, de bienes o de servicios
  v_con_acc   uuid;                 -- 0134: la 4309 del contrato que se certifica
  v_ret_amt   numeric := 0;         -- 0134: retención de garantía
  v_outlay    numeric := 0;         -- 0135: suplidos
  v_job_acc   text := coalesce(current_setting('erp.job_engine', true), '');   -- 0135: la 4309 del trabajo que factura erp.bill_hours
begin
  -- 0134 · v0.95.0: el contrato y la retención de garantía (también los que hereda una rectificativa)
  p := erp.contract_invoice_payload(p);
  if v_type = 'sale' and nullif(p->>'contract_id', '') is not null then
    select k.asset_account_id into v_con_acc from erp.contracts k where k.id = (p->>'contract_id')::uuid;
  end if;
  if v_type is null or v_type not in ('purchase', 'sale') then
    raise exception 'Invalid invoice type: %', v_type;
  end if;
  if v_kind not in ('invoice', 'credit_memo') then
    raise exception 'Invalid document kind: %', v_kind;
  end if;

  -- Tercero: proveedor/acreedor en compras, cliente/deudor en ventas
  select * into v_partner from erp.business_partners bp
  where bp.id = nullif(p->>'partner_id', '')::uuid and bp.company_id = v_company;
  if not found then
    raise exception 'Choose the partner of the invoice';
  end if;
  if v_type = 'purchase' and v_partner.partner_type not in ('vendor', 'creditor') then
    raise exception 'A received invoice needs a vendor (400) or creditor (410), not a %', v_partner.partner_type;
  end if;
  if v_type = 'sale' and v_partner.partner_type not in ('customer', 'debtor') then
    raise exception 'An issued invoice needs a customer (430) or debtor (440), not a %', v_partner.partner_type;
  end if;
  if v_partner.blocked then
    raise exception 'Partner % is blocked', v_partner.name;
  end if;
  select * into v_pacc from erp.gl_accounts g where g.id = v_partner.gl_account_id;
  if v_pacc.id is null then
    raise exception 'Partner % has no posting account', v_partner.name;
  end if;

  select * into v_comp from erp.companies c where c.id = v_company;
  v_nd := v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'purchase';

  -- Retención IRPF (opcional): debe existir y estar configurada en la empresa
  if v_wh_code is not null then
    select * into v_wh from erp.withholding_codes w where w.code = v_wh_code;
    if not found then
      raise exception 'Unknown withholding code %', v_wh_code;
    end if;
    select * into v_whs from erp.withholding_setup ws where ws.company_id = v_company and ws.withholding_code = v_wh_code;
    if not found or v_whs.blocked then
      raise exception 'Withholding % is not set up for this company (Taxes tab)', v_wh_code;
    end if;
  end if;

  if jsonb_array_length(coalesce(p->'lines', '[]'::jsonb)) = 0 then
    raise exception 'The invoice has no lines';
  end if;

  -- 0) Validar y resolver cada línea
  for r in
    select x.ord::int as n, btrim(x.l->>'account_no') as acc_no, x.l->>'amount' as amount_txt,
           x.l->>'tax_code' as code, nullif(btrim(x.l->>'description'), '') as descr,
           nullif(x.l->>'advance_invoice_id', '')::uuid as adv,   -- 0103: la línea que descuenta un anticipo
           coalesce((x.l->>'outlay')::boolean, false) as outlay, coalesce((x.l->>'discount')::boolean, false) as discount,   -- 0135
           coalesce((x.l->>'related_diff')::int, 0) as rel   -- 0137: la diferencia con el valor razonable
    from jsonb_array_elements(p->'lines') with ordinality as x(l, ord)
  loop
    -- 0135 · suplido: ni cuenta, ni impuesto, ni base. Solo cuánto se le pide al cliente de lo que se pagó por él
    if r.outlay then
      if v_type <> 'sale' or v_kind <> 'invoice' or erp.invoice_is_advance(p) then raise exception 'Line %: outlays go only in an ordinary issued invoice', r.n; end if;
      if upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR')) <> 'EUR' then raise exception 'Line %: an outlay needs an invoice in euros in this lab', r.n; end if;
      if coalesce(nullif(r.amount_txt, '')::numeric, 0) <= 0 then raise exception 'Line %: the amount must be greater than zero', r.n; end if;
      v_outlay := v_outlay + round(r.amount_txt::numeric, 2);
      continue;
    end if;
    select * into a from erp.gl_accounts g where g.company_id = v_company and g.account_no = r.acc_no;
    if not found and r.rel <> 0 then   -- 0137: en la vista previa la 113 puede no existir aún (se crea al registrar)
      a.id := null; a.account_no := r.acc_no; a.name := 'Reservas voluntarias'; a.account_type := 'posting'; a.template_account := '113';
    elsif not found then
      raise exception 'Line %: account % does not exist', r.n, coalesce(r.acc_no, '');
    end if;
    if a.account_type <> 'posting' then
      raise exception 'Line %: account % is a heading account', r.n, a.account_no;
    end if;
    -- Regla contable: compras a grupos 2 (inmovilizado) o 6 (gastos); ventas al grupo 7 (ingresos)
    -- v0.42.0: también la 113 (gastos de constitución o de ampliación de capital, que van contra reservas: NRV 9.ª)
    -- v0.43.0: la cuota de un leasing (desde Financiación): 174 / 524 (principal) y 527 / 528 (intereses devengados)
    -- v0.62.0 · ANTICIPOS (H-007): la factura de anticipo va a la 438 (de clientes) o a la 407 (a proveedores), con su
    --   impuesto (el cobro anticipado devenga el IVA: art. 75.Dos LIVA); la factura final lo descuenta con una línea
    --   a esa misma cuenta, en negativo, que señala la factura de anticipo
    if erp.invoice_is_advance(p) then
      -- 0105 · AF-51: el anticipo de una compra de inmovilizado va a la 239 (material) o la 209 (intangible)
      if not erp.advance_account_ok(v_type, a.account_no) then
        raise exception 'Line %: an advance invoice goes to account % (advances)', r.n, case v_type when 'sale' then '438' else '407/239/209' end;
      end if;
      -- 0105 · SEG-34: una factura de anticipo no descuenta otro anticipo
      if r.adv is not null then
        raise exception 'Line %: an advance invoice cannot deduct another advance', r.n;
      end if;
      if v_kind = 'credit_memo' and r.n = 1 then   -- 0160: solo se rectifica lo que queda sin descontar
        perform erp.check_advance_credit(nullif(p->>'corrected_invoice_id', '')::uuid,
                                         (select coalesce(sum(round(nullif(x->>'amount', '')::numeric, 2)), 0) from jsonb_array_elements(p->'lines') x));
      end if;
    elsif r.adv is not null and v_kind = 'credit_memo' then
      -- 0160: la rectificativa de la factura final devuelve el anticipo que esa factura descontó
      perform erp.check_advance_return(nullif(p->>'corrected_invoice_id', '')::uuid, r.adv, a.account_no, r.code,
                                       (select coalesce(sum(round(nullif(x->>'amount', '')::numeric, 2)), 0) from jsonb_array_elements(p->'lines') x
                                        where nullif(x->>'advance_invoice_id', '')::uuid = r.adv), r.n);
    elsif r.adv is not null then
      -- 0159: se mira la suma de todas las líneas de ese anticipo, no cada una suelta
      perform erp.check_advance_line(v_company, v_type, v_partner.id, r.adv, a.account_no, r.code,
                                     (select coalesce(sum(round(nullif(x->>'amount', '')::numeric, 2)), 0) from jsonb_array_elements(p->'lines') x
                                      where nullif(x->>'advance_invoice_id', '')::uuid = r.adv), r.n);
      perform erp.check_advance_date(v_type, r.adv, v_posting, r.n);
    end if;
    if v_type = 'purchase' and a.account_no ~ '^(174|524|527|528)' and coalesce(current_setting('erp.loan_engine', true), '') <> 'on' then
      raise exception 'Line %: account % belongs to a finance lease: register the instalment invoice from Financing', r.n, a.account_no;
    end if;
    if v_type = 'purchase' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) not in ('2', '6') and a.account_no not like '113%'
       and not (a.account_no ~ '^(174|524|527|528)' and coalesce(current_setting('erp.loan_engine', true), '') = 'on') then
      raise exception 'Line %: account % is not valid in a received invoice (use group 6 or 2, or 113 for incorporation or capital increase costs)', r.n, a.account_no;
    end if;
    -- 0134: la certificación de un contrato no es ingreso (lo pone el avance): reduce lo pendiente de certificar (4309)
    if v_con_acc is not null and r.adv is null and not erp.invoice_is_advance(p) and a.id <> v_con_acc then
      raise exception 'Line %: a certification goes to the account of its contract (%), not to %', r.n,
        (select g.account_no from erp.gl_accounts g where g.id = v_con_acc), a.account_no;
    end if;
    -- v0.35.0: la venta de un inmovilizado se factura a su cuenta (20x / 21x / 22x); la baja la hace el módulo
    if v_type = 'sale' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) <> '7' and left(a.account_no, 2) not in ('20', '21', '22')
       and r.rel = 0                         -- 0137
       and a.id is distinct from v_con_acc   -- 0134
       and a.id::text <> v_job_acc           -- 0135: el trabajo en curso, solo desde erp.bill_hours
       -- 0133 · AF-138: el depósito de la apertura (su IGIC se declaró al cobrarlo), solo desde la salida de una estancia
       and not (a.account_no like '438%' and coalesce(current_setting('erp.stay_engine', true), '') = 'on') then
      raise exception 'Line %: account % is not valid in an issued invoice (use group 7, or the asset account to sell a fixed asset)', r.n, a.account_no;
    end if;
    if coalesce(nullif(r.amount_txt, '')::numeric, 0) <= 0 then
      raise exception 'Line %: the amount must be greater than zero', r.n;
    end if;

    select * into tc from erp.tax_codes c where c.code = r.code;
    if not found then
      raise exception 'Line %: choose a tax code', r.n;
    end if;
    select * into s from erp.tax_setup ts where ts.company_id = v_company and ts.tax_code = r.code;
    if not found or s.blocked then
      raise exception 'Line %: tax code % is not set up for this company (Taxes tab)', r.n, r.code;
    end if;

    -- Operaciones sin cuota: cada causa tiene sus condiciones (lo que comprobaría un inspector)
    if tc.rate_category in ('export', 'intra_eu') and v_type <> 'sale' then
      raise exception 'Line %: % (export / intra-EU supply) is only for issued invoices', r.n, r.code;
    end if;
    if tc.rate_category = 'intra_eu' and v_partner.tax_territory <> 'eu' then
      raise exception 'Line %: an intra-EU supply (%) needs a customer from another EU country', r.n, r.code;
    end if;
    if tc.rate_category = 'export' and v_comp.tax_territory = 'mainland' and v_partner.tax_territory = 'eu' then
      raise exception 'Line %: a sale of goods to another EU country is an intra-EU supply, not an export', r.n;
    end if;
    if tc.rate_category in ('export', 'not_subject') and v_partner.tax_territory = v_comp.tax_territory then
      raise exception 'Line %: % is only for partners outside the company tax territory (%)', r.n, r.code, v_comp.tax_territory;
    end if;

    -- Inversión del sujeto pasivo y adquisición intracomunitaria: solo en compras
    if tc.rate_category in ('reverse_charge', 'intra_eu_acquisition') and v_type <> 'purchase' then
      raise exception 'Line %: % (reverse charge) is only for received invoices', r.n, r.code;
    end if;
    -- 0163: la entrega de bienes solo está exenta si el cliente ha dado su NIF-IVA de otro Estado (Ley 37/1992, art. 25.Uno)
    if tc.rate_category = 'intra_eu' and v_kind = 'invoice' and not erp.valid_eu_vat(v_partner.vat_registration_no)
       and erp.eu_nature(v_type, a.account_no, coalesce(v_adv_for, (select i.advance_for from erp.invoices i where i.id = r.adv))) = 'goods' then
      raise exception 'Line %: an exempt intra-EU supply of goods needs the EU VAT number of the customer, with its country prefix (now: %)', r.n, coalesce(v_partner.vat_registration_no, '—');
    end if;
    -- 0134: la venta con inversión del sujeto pasivo, solo en facturas emitidas y a un empresario (con su NIF)
    if tc.rate_category = 'reverse_charge_sale' and v_type <> 'sale' then
      raise exception 'Line %: % (sale under the reverse charge) is only for issued invoices', r.n, r.code;
    end if;
    if tc.rate_category = 'reverse_charge_sale' and nullif(btrim(v_partner.vat_registration_no), '') is null then
      raise exception 'Line %: a sale under the reverse charge needs a business customer with its tax ID', r.n;
    end if;
    if tc.rate_category = 'intra_eu_acquisition' and v_partner.tax_territory <> 'eu' then
      raise exception 'Line %: an intra-EU acquisition (%) needs a vendor from another EU country', r.n, r.code;
    end if;
    if tc.rate_category in ('reverse_charge', 'intra_eu_acquisition') and v_comp.vat_regime = 'equivalence_surcharge' then
      raise exception 'Line %: reverse charge is not available for a retailer under the equivalence surcharge in this lab', r.n;
    end if;
    -- Recargo de equivalencia: el minorista vende con el IVA incluido en el precio (no lo liquida)
    if tc.rate_category = 'retail_surcharge' and not (v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'sale') then
      raise exception 'Line %: % is only for sales of a retailer under the equivalence surcharge', r.n, r.code;
    end if;
    if v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'sale' and tc.rate_pct > 0 then
      raise exception 'Line %: a retailer under the equivalence surcharge records its sales with VAT included (code VAT_RE_INC)', r.n;
    end if;
    if v_type = 'sale' and v_partner.equivalence_surcharge and tc.equivalence_surcharge_pct is not null
       and s.surcharge_account_id is null then
      raise exception 'Line %: the equivalence surcharge account for % is not set up (Taxes: run the setup again)', r.n, r.code;
    end if;

    -- Regla del lado: reducen las cuentas 606/608/609 · 706/708/709 y todas las líneas de una rectificativa
    v_sign := case when r.rel <> 0 then r.rel * case when v_kind = 'credit_memo' then -1 else 1 end   -- 0137
                   when v_kind = 'credit_memo' and r.adv is not null then 1   -- 0160: devolver un anticipo va al revés que descontarlo
                   when v_kind = 'credit_memo'
                     or a.template_account in ('606', '608', '609', '706', '708', '709')
                     or (v_type = 'sale' and a.account_no like '438%' and not erp.invoice_is_advance(p))   -- 0133
                     or (r.discount and v_job_acc <> '')   -- 0135: el descuento sobre la tarifa
                     or r.adv is not null then -1 else 1 end;   -- 0103: descontar un anticipo también reduce

    v_work := v_work || jsonb_build_object(
      'n', r.n, 'gl_account_id', a.id, 'account_no', a.account_no, 'account_name', a.name,
      'amount', round(r.amount_txt::numeric, 2), 'tax_code', r.code, 'sign', v_sign, 'rate', tc.rate_pct,
      'description', r.descr,
      'cat', tc.rate_category, 're_pct', tc.equivalence_surcharge_pct, 'ttype', tc.tax_type,
      'adv', v_type = 'purchase' and r.adv is not null, 'adv_id', r.adv,   -- 0162
      'waits', erp.eu_line_waits(p, tc.rate_category, r.adv),   -- 0163: se declara con la entrega
      'in_acc', s.input_account_id, 'out_acc', s.output_account_id, 're_acc', s.surcharge_account_id);
  end loop;

  -- 0135 · suplidos: no más de lo pendiente de ese cliente, y siempre con algo propio que facturar
  if v_outlay > 0 then
    if jsonb_array_length(v_work) = 0 then raise exception 'An invoice needs at least one line of its own besides the outlays'; end if;
    if v_outlay > erp.outlay_pending(v_company, v_partner.id, v_posting) then
      raise exception 'Only % of outlays is pending with %: you cannot invoice %', erp.outlay_pending(v_company, v_partner.id, v_posting), v_partner.name, v_outlay;
    end if;
  end if;

  -- 1) Líneas de base: compras aumentan al DEBE · ventas aumentan al HABER
  for r in select * from jsonb_to_recordset(v_work)
             as w(n int, gl_account_id uuid, account_no text, account_name text, amount numeric,
                  tax_code text, sign int, description text) order by n
  loop
    v_n := v_n + 1;
    v_signed := r.sign * r.amount;
    v_total := v_total + v_signed;
    line_no := v_n; gl_account_id := r.gl_account_id; account_no := r.account_no; account_name := r.account_name;
    debit  := case when (v_type = 'purchase') = (v_signed > 0) then abs(v_signed) else 0 end;
    credit := case when (v_type = 'purchase') = (v_signed > 0) then 0 else abs(v_signed) end;
    tax_code := r.tax_code; tax_base := null; line_role := 'base';
    src_line := r.n; amount := r.amount; sign := r.sign; description := r.description;
    return next;
  end loop;

  v_base_total := v_total;   -- base imponible neta de la factura (con signo)

  -- 2) Cuotas: una por tipo, sobre la base neta de la factura, redondeada a céntimos
  for t in
    select w.tax_code as code, max(w.rate) as rate, max(w.re_pct) as re_pct, max(w.cat) as cat, max(w.ttype) as ttype,
           coalesce(sum(w.sign * w.amount) filter (where not w.waits), 0) as base,   -- 0163
           (array_agg(w.in_acc))[1] as in_acc, (array_agg(w.out_acc))[1] as out_acc, (array_agg(w.re_acc))[1] as re_acc
    from jsonb_to_recordset(v_work) as w(n int, tax_code text, rate numeric, re_pct numeric, cat text, ttype text, sign int,
                                         amount numeric, in_acc uuid, out_acc uuid, re_acc uuid, gl_account_id uuid, waits boolean)
    group by w.tax_code order by w.tax_code
  loop
    v_signed := round(t.base * t.rate / 100, 2);
    src_line := null; amount := null; sign := null; description := null;
    tax_code := t.code; tax_base := t.base;

    -- 0162: el anticipo llevaba dentro su impuesto no deducible. Al descontarlo, pasa al coste de lo comprado
    if v_type = 'purchase' then
      select coalesce(sum(erp.advance_nondeductible(q.adv_id, t.code, q.amt)), 0) into v_adv_nd from (
        select w.adv_id, sum(-w.sign * w.amount) as amt from jsonb_to_recordset(v_work) as w(tax_code text, sign int, amount numeric, adv boolean, adv_id uuid)
        where w.adv and w.tax_code = t.code group by w.adv_id) q;
      if v_adv_nd <> 0 and exists (select 1 from jsonb_to_recordset(v_work) as w(tax_code text, adv boolean) where w.tax_code = t.code and not w.adv) then
        for u in
          select z.acc, z.share, z.what, g.account_no as no, g.name as nm from (
            select 1 as o, d.gl_account_id as acc, d.share, 'advance_cost' as what from erp.nondeductible_split(v_work, t.code, v_adv_nd, false) d
            union all
            select 2, w.gl_account_id, -sum(erp.advance_nondeductible(w.adv_id, t.code, w.amt)), 'advance_nd' from (
              select x.gl_account_id, x.adv_id, sum(-x.sign * x.amount) as amt from jsonb_to_recordset(v_work) as x(gl_account_id uuid, tax_code text, sign int, amount numeric, adv boolean, adv_id uuid)
              where x.adv and x.tax_code = t.code group by 1, 2) w group by 2) z
          join erp.gl_accounts g on g.id = z.acc where z.share <> 0 order by z.o, g.account_no
        loop
          v_n := v_n + 1;
          line_no := v_n; gl_account_id := u.acc; account_no := u.no; account_name := u.nm;
          debit := greatest(u.share, 0); credit := greatest(-u.share, 0);
          tax_base := null; line_role := u.what;
          return next;
        end loop;
        tax_base := t.base;
      end if;
    end if;

    if v_signed = 0 then
      -- tipo 0 % o sin cuota: no hay apunte, pero sí base para el libro registro
      line_no := null; gl_account_id := null; account_no := null; account_name := null;
      debit := 0; credit := 0; line_role := 'tax_exempt';
      return next;
      continue;
    end if;

    -- Prorrata: en las compras solo se deduce el porcentaje provisional del año; el resto es más coste
    v_pr := null;
    if v_type = 'purchase' and not v_nd then
      select pr.provisional_pct into v_pr from erp.pro_rata pr
      where pr.company_id = v_company and pr.tax_type = t.ttype and pr.year = extract(year from v_posting);
    end if;
    v_ded := case when v_pr is null then v_signed else round(v_signed * v_pr / 100, 2) end;

    if t.cat in ('reverse_charge', 'intra_eu_acquisition') then
      -- ISP / adquisición intracomunitaria: la EMPRESA se repercute y se soporta la cuota.
      -- 472 al Debe y 477 al Haber por el mismo importe; el proveedor no la cobra (no suma al total)
      if v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.in_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.in_acc;
        debit  := case when v_ded > 0 then v_ded else 0 end;
        credit := case when v_ded > 0 then 0 else -v_ded end;
        line_role := 'tax';
        return next;
      end if;
      -- parte no deducible por la prorrata: a las cuentas de la compra
      for u in select d.share, d.gl_account_id as acc, g.account_no as no, g.name as nm
               from erp.nondeductible_rows(v_work, t.code, v_signed - v_ded, v_whole, v_nd_acc) with ordinality d(gl_account_id, share, o) join erp.gl_accounts g on g.id = d.gl_account_id order by d.o
      loop   -- 0162: cada cuenta, con su parte (PGC, NRV 12.ª)
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := u.acc; account_no := u.no; account_name := u.nm;
        debit := greatest(u.share, 0); credit := greatest(-u.share, 0);
        line_role := 'tax_nd';
        return next;
      end loop;
      v_n := v_n + 1;
      line_no := v_n; gl_account_id := t.out_acc;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.out_acc;
      debit  := case when v_signed > 0 then 0 else -v_signed end;
      credit := case when v_signed > 0 then v_signed else 0 end;
      line_role := 'tax_rc';
      return next;
      continue;
    end if;

    v_total := v_total + v_signed;
    if v_pr is not null or v_nd then
      -- Prorrata: 472 por la parte deducible y las cuentas de la compra por el resto. En recargo de equivalencia, todo es coste
      if v_nd then v_ded := 0; end if;   -- 0162
      if v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.in_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.in_acc;
        debit  := case when v_ded > 0 then v_ded else 0 end;
        credit := case when v_ded > 0 then 0 else -v_ded end;
        line_role := 'tax';
        return next;
      end if;
      for u in select d.share, d.gl_account_id as acc, g.account_no as no, g.name as nm
               from erp.nondeductible_rows(v_work, t.code, v_signed - v_ded, v_whole, v_nd_acc) with ordinality d(gl_account_id, share, o) join erp.gl_accounts g on g.id = d.gl_account_id order by d.o
      loop   -- 0162: cada cuenta, con su parte (PGC, NRV 12.ª)
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := u.acc; account_no := u.no; account_name := u.nm;
        debit := greatest(u.share, 0); credit := greatest(-u.share, 0);
        line_role := 'tax_nd';
        return next;
      end loop;
    else
      -- Cuota normal
      v_side_acc := case when v_type = 'purchase' then t.in_acc else t.out_acc end;
      v_n := v_n + 1;
      line_no := v_n; gl_account_id := v_side_acc;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = v_side_acc;
      debit  := case when (v_type = 'purchase') = (v_signed > 0) then abs(v_signed) else 0 end;
      credit := case when (v_type = 'purchase') = (v_signed > 0) then 0 else abs(v_signed) end;
      line_role := 'tax';
      return next;
    end if;

    -- Recargo de equivalencia: lo cobra el mayorista al minorista (477 recargo) y el minorista lo paga sin deducirlo
    if t.re_pct is not null and (v_nd or (v_type = 'sale' and v_partner.equivalence_surcharge)) then
      v_re := round(t.base * t.re_pct / 100, 2);
      if v_re <> 0 then
        v_total := v_total + v_re;
        if v_nd then
          for u in select d.share, d.gl_account_id as acc, g.account_no as no, g.name as nm
                   from erp.nondeductible_rows(v_work, t.code, v_re, v_whole, v_nd_acc) with ordinality d(gl_account_id, share, o) join erp.gl_accounts g on g.id = d.gl_account_id order by d.o
          loop   -- 0162: cada cuenta, con su parte (PGC, NRV 12.ª)
            v_n := v_n + 1;
            line_no := v_n; gl_account_id := u.acc; account_no := u.no; account_name := u.nm;
            debit := greatest(u.share, 0); credit := greatest(-u.share, 0);
            line_role := 'surcharge_nd';
            return next;
          end loop;
          continue;
        end if;
        v_side_acc := t.re_acc;
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := v_side_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = v_side_acc;
        debit  := case when (v_type = 'purchase') = (v_re > 0) then abs(v_re) else 0 end;
        credit := case when (v_type = 'purchase') = (v_re > 0) then 0 else abs(v_re) end;
        line_role := 'surcharge';
        return next;
      end if;
    end if;
  end loop;

  -- 3) Retención IRPF sobre la base imponible (sin el impuesto):
  --    compras → 4751 al HABER (la empresa la retiene y la ingresa en Hacienda: modelos 111 / 115)
  --    ventas  → 473 al DEBE (el cliente nos la retiene: es un pago a cuenta de nuestro impuesto)
  if v_wh_code is not null then
    v_wh_amt := round(v_base_total * v_wh.rate_pct / 100, 2);
    if v_wh_amt <> 0 then
      v_n := v_n + 1;
      line_no := v_n;
      gl_account_id := case v_type when 'purchase' then v_whs.payable_account_id else v_whs.receivable_account_id end;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g
      where g.id = case v_type when 'purchase' then v_whs.payable_account_id else v_whs.receivable_account_id end;
      debit  := case when (v_type = 'purchase') = (v_wh_amt > 0) then 0 else abs(v_wh_amt) end;
      credit := case when (v_type = 'purchase') = (v_wh_amt > 0) then abs(v_wh_amt) else 0 end;
      tax_code := v_wh_code; tax_base := v_base_total; line_role := 'withholding';
      src_line := null; amount := null; sign := null; description := null;
      return next;
    end if;
  end if;

  -- 0134 · 3 bis) Retención de garantía sobre la base: se queda en su subcuenta (4305 / 4306 · 4005 / 4006) hasta que acaba la garantía
  if nullif(p->>'retention_pct', '') is not null then
    v_ret_amt := round(v_base_total * (p->>'retention_pct')::numeric / 100, 2);
    if v_ret_amt <> 0 then
      v_n := v_n + 1;
      line_no := v_n;
      select ra.account_id into gl_account_id from erp.retention_accounts ra
      where ra.partner_id = v_partner.id and ra.is_long = (p->>'retention_long')::boolean;
      -- en la vista previa puede no existir aún: se crea al registrar la primera factura con retención
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = gl_account_id;
      account_no := coalesce(account_no, left(v_pacc.account_no, 3) || case when (p->>'retention_long')::boolean then '6' else '5' end || '…');
      account_name := coalesce(account_name, 'Retención de garantía · ' || v_partner.name);
      debit  := case when (v_type = 'purchase') = (v_ret_amt > 0) then 0 else abs(v_ret_amt) end;
      credit := case when (v_type = 'purchase') = (v_ret_amt > 0) then abs(v_ret_amt) else 0 end;
      tax_code := null; tax_base := null; line_role := 'retention';
      src_line := null; amount := null; sign := null; description := null;
      return next;
    end if;
  end if;
  v_wh_amt := v_wh_amt + v_ret_amt;   -- 0134: al tercero, ni una ni otra

  -- 0135 · 3 ter) Suplidos: se recupera lo pagado por el cliente (440 H). Suma a lo que se le cobra, no al total de la factura
  if v_outlay > 0 then
    v_n := v_n + 1;
    line_no := v_n;
    select o.account_id into gl_account_id from erp.outlays o where o.company_id = v_company limit 1;
    select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = gl_account_id;
    debit := 0; credit := v_outlay; tax_code := null; tax_base := null; line_role := 'outlay';
    src_line := null; amount := null; sign := null; description := 'Suplidos';
    return next;
    v_wh_amt := v_wh_amt - v_outlay;
  end if;

  -- 4) Tercero: lado contrario, por el total menos la retención (lo que realmente se paga o se cobra)
  if v_total = 0 and not exists (select 1 from jsonb_array_elements(v_work) x where x->>'adv_id' is not null) then
    raise exception 'The invoice total is zero';
  end if;
  if v_kind = 'invoice' and v_total < 0 then
    raise exception 'The invoice total is negative: register it as a credit memo';
  end if;
  -- 0165: con un anticipo del 100 % ya está todo cobrado o pagado. El asiento no necesita al tercero
  if v_total - v_wh_amt = 0 then return; end if;
  v_n := v_n + 1;
  line_no := v_n; gl_account_id := v_pacc.id; account_no := v_pacc.account_no; account_name := v_pacc.name;
  debit  := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then 0 else abs(v_total - v_wh_amt) end;
  credit := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then abs(v_total - v_wh_amt) else 0 end;
  tax_code := null; tax_base := null; line_role := 'partner';
  src_line := null; amount := null; sign := null; description := null;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.loan_instalment_invoice(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  l erp.loans; x jsonb; v_date date; v_post date; v_lines jsonb := '[]'; v_tax text := nullif(btrim(p->>'tax_code'), '');
  v_inv uuid; v_no text; v_entry_no int; v_entry uuid; v_desc text;
begin
  select * into l from erp.loans where id = (p->>'loan_id')::uuid;
  if not found then raise exception 'Loan not found'; end if;
  if not erp.can_write(l.company_id) then raise exception 'No permission to post loans in this company'; end if;
  if l.kind <> 'leasing' then raise exception 'Only a finance lease instalment is registered as an invoice: post the loan payment instead'; end if;
  if l.status <> 'active' then raise exception 'The loan is not active (%)', l.status; end if;
  if v_tax is null then raise exception 'Choose the tax code of the instalment (the leasing company charges VAT / IGIC)'; end if;
  x := erp.loan_next_instalment(l.id);
  v_date := coalesce((p->>'invoice_date')::date, (x->>'due_date')::date);
  v_post := coalesce((p->>'posting_date')::date, v_date);
  perform erp.loan_check(l.company_id, v_post);
  if v_post < (select max(event_date) from erp.loan_events where loan_id = l.id and status = 'posted') then
    raise exception 'The date is earlier than the last posting of this loan';
  end if;
  v_desc := 'Cuota ' || (x->>'n') || '/' || l.periods || case when (x->>'purchase_option')::numeric > 0 then ' y opción de compra' else '' end
            || ' · ' || l.description;
  if (x->>'short_part')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', x->>'short_account_no', 'amount', x->'short_part', 'tax_code', v_tax, 'description', 'Principal');
  end if;
  if (x->>'long_part')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', x->>'long_account_no', 'amount', x->'long_part', 'tax_code', v_tax, 'description', 'Principal (largo plazo)');
  end if;
  if (x->>'accrued_used')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', x->>'accrued_account_no', 'amount', x->'accrued_used', 'tax_code', v_tax, 'description', 'Intereses devengados');
  end if;
  if (x->>'interest_expense')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', x->>'interest_account_no', 'amount', x->'interest_expense', 'tax_code', v_tax, 'description', 'Intereses');
  end if;
  -- 0165: se devenga después del alta, así que es gasto del año: ni más coste del bien ni menos deuda (ICAC, BOICAC 143, consulta 4)
  perform set_config('erp.loan_nd_account', erp.loan_account(l.company_id, null, '631', 'Otros tributos', '^631')::text, true);
  perform set_config('erp.loan_engine', 'on', true);
  select r.invoice_id, r.invoice_no, r.entry_no into v_inv, v_no, v_entry_no
  from erp.post_invoice(jsonb_build_object('company_id', l.company_id, 'invoice_type', 'purchase', 'document_kind', 'invoice',
    'partner_id', p->'partner_id', 'external_document_no', p->'external_document_no', 'invoice_date', v_date, 'posting_date', v_post,
    'description', coalesce(nullif(btrim(p->>'description'), ''), v_desc), 'lines', v_lines)) r;
  perform set_config('erp.loan_engine', 'off', true);
  perform set_config('erp.loan_nd_account', '', true);
  select entry_id into v_entry from erp.invoices where id = v_inv;
  insert into erp.loan_events (loan_id, company_id, kind, event_date, n, amount, interest, accrued_used, short_part, long_part, entry_id, invoice_id)
  values (l.id, l.company_id, 'payment', v_post, (x->>'n')::int, (x->>'payment')::numeric, (x->>'interest_expense')::numeric,
          (x->>'accrued_used')::numeric, (x->>'short_part')::numeric, (x->>'long_part')::numeric, v_entry, v_inv);
  if (x->>'n')::int = l.periods then update erp.loans set status = 'repaid' where id = l.id; end if;
  return x || jsonb_build_object('invoice_id', v_inv, 'invoice_no', v_no, 'entry_no', v_entry_no, 'date', v_post);
end $function$
;

CREATE OR REPLACE FUNCTION erp.loan_cancel(p_loan uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare l erp.loans; ev erp.loan_events; inv erp.invoices; v_cm uuid; a erp.fixed_assets;
begin
  select * into l from erp.loans where id = p_loan;
  if not found then raise exception 'Loan not found'; end if;
  if not erp.can_write(l.company_id) then raise exception 'No permission to change loans in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('loans/' || l.company_id));
  select * into ev from erp.loan_events where loan_id = p_loan and status = 'posted' order by seq desc limit 1;
  if not found then raise exception 'The loan is already cancelled'; end if;
  if exists (select 1 from erp.fiscal_years f where f.company_id = l.company_id and ev.event_date between f.starting_date and f.ending_date and f.status = 'closed') then
    raise exception 'The year of this posting is closed: reopen it first';
  end if;
  if ev.invoice_id is not null then
    -- v0.43.0 (0063): la cuota del leasing es una factura; se deshace con su rectificativa completa (mismas líneas)
    select * into inv from erp.invoices where id = ev.invoice_id;
    -- 0165: el impuesto no deducible vuelve a la cuenta a la que fue: la 631, o la deuda en las cuotas de antes
    perform set_config('erp.loan_nd_account', coalesce((select jl.gl_account_id::text from erp.journal_lines jl join erp.gl_accounts g on g.id = jl.gl_account_id
      where jl.entry_id = inv.entry_id and g.account_no like '631%' limit 1), ''), true);
    perform set_config('erp.loan_engine', 'on', true);
    select x.invoice_id into v_cm from erp.post_invoice(jsonb_build_object(
      'company_id', inv.company_id, 'invoice_type', 'purchase', 'document_kind', 'credit_memo', 'partner_id', inv.partner_id,
      'invoice_date', inv.posting_date, 'posting_date', inv.posting_date, 'external_document_no', inv.external_document_no || '-ANUL',
      'corrected_invoice_id', inv.id, 'description', 'Anulación de la cuota · ' || l.description,
      'lines', (select jsonb_agg(jsonb_build_object('account_no', g.account_no, 'amount', il.amount, 'tax_code', il.tax_code,
                                                    'description', il.description) order by il.line_no)
                from erp.invoice_lines il join erp.gl_accounts g on g.id = il.gl_account_id where il.invoice_id = inv.id))) x;
    perform set_config('erp.loan_engine', 'off', true);
    perform set_config('erp.loan_nd_account', '', true);
    update erp.loan_events set status = 'cancelled', cancel_invoice_id = v_cm where id = ev.id;
  else
    if ev.kind = 'start' and l.asset_id is not null then
      -- v0.43.0 (0063): sin amortizaciones ni deterioros, la ficha del activo se borra con el alta
      select * into a from erp.fixed_assets where id = l.asset_id;
      if a.status <> 'active' or exists (select 1 from erp.asset_depreciations d where d.asset_id = a.id)
         or exists (select 1 from erp.asset_events x where x.asset_id = a.id) then
        raise exception 'Asset % already has depreciation or other postings: undo them in Fixed assets first', a.code;
      end if;
      update erp.loans set asset_id = null where id = l.id;
      delete from erp.fixed_assets where id = a.id;
    end if;
    if ev.entry_id is not null then perform erp.adjust_reverse(ev.entry_id, ev.event_date, 'Deshacer ' || l.code); end if;
    update erp.loan_events set status = 'cancelled' where id = ev.id;
  end if;
  update erp.loans set status = case when ev.kind = 'start' then 'cancelled' else 'active' end where id = l.id;
  return jsonb_build_object('code', l.code, 'kind', ev.kind, 'n', ev.n, 'date', ev.event_date,
    'credit_memo_no', (select invoice_no from erp.invoices where id = v_cm));
end $function$
;

CREATE OR REPLACE FUNCTION erp.post_invoice(p jsonb)
 RETURNS TABLE(invoice_id uuid, invoice_no text, entry_no integer)
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  v_company   uuid := (p->>'company_id')::uuid;
  v_type      text := p->>'invoice_type';
  v_kind      text := coalesce(p->>'document_kind', 'invoice');
  v_date      date := (p->>'invoice_date')::date;
  v_posting   date := coalesce((p->>'posting_date')::date, (p->>'invoice_date')::date);
  v_ext       text := nullif(btrim(p->>'external_document_no'), '');
  v_desc      text := nullif(btrim(p->>'description'), '');
  v_corr      uuid := nullif(p->>'corrected_invoice_id', '')::uuid;
  v_corr_ref  text := nullif(btrim(p->>'corrected_reference'), '');
  v_partner   erp.business_partners;
  v_fy        erp.fiscal_years;
  v_entry     uuid;
  v_inv       uuid;
  v_no        text;
  v_seq       int;
  v_prefix    text;
  v_base      numeric;
  v_tax       numeric;
  v_entry_no  int;
  v_lines     jsonb;
  v_taxes     jsonb;
  c           erp.invoices;
  v_wh_code   text := nullif(btrim(p->>'withholding_code'), '');
  v_wh_base   numeric;
  v_wh_amt    numeric;
  v_surcharge numeric;
  -- 0130 · moneda extranjera
  v_cur       text;
  v_rate      numeric;
  v_base_fc   numeric;
  v_ret       numeric;   -- 0134: retención de garantía
  v_outlay    numeric;   -- 0135: suplidos
  v_operation date := nullif(p->>'operation_date', '')::date;   -- 0158: cuándo se entregó o se cobró el anticipo
  v_no_year   int;       -- 0158: el año del número
  v_cause     text := nullif(p->>'correction_cause', '');     -- 0161: rectificativa recibida
  v_received  date := nullif(p->>'received_on', '')::date;
  v_adv_for   text;                                            -- 0163
begin
  -- 0158 · v1.21.3: una emitida se contabiliza en la fecha de la operación, así su impuesto cae en ese periodo
  p := erp.operation_invoice_payload(p);
  if v_operation is not null then v_posting := v_operation; end if;
  -- 0130 · v0.91.0: en divisa, cada línea se pasa a euros al tipo del día (importe en divisa / tipo, al céntimo) y desde
  -- ahí todo sigue igual: el IGIC o el IVA se calcula sobre la base en euros. En euros no cambia nada (tipo 1).
  -- 0137 · v0.98.0: con parte vinculada, las líneas van a valor razonable y la diferencia a reservas (113)
  p := erp.related_invoice_payload(p);
  if p ? 'related_price' then perform erp.related_account(v_company); end if;
  p := erp.fx_invoice_payload(p);
  v_cur := p->>'currency_code'; v_rate := (p->>'fx_rate')::numeric;
  if not erp.can_write(v_company) then
    raise exception 'No permission to register invoices in this company';
  end if;
  if v_date is null then
    raise exception 'The invoice date is required';
  end if;
  if v_operation is null and v_posting < v_date then
    raise exception 'The posting date cannot be earlier than the invoice date';
  end if;
  if v_type = 'purchase' and v_ext is null then
    raise exception 'Enter the vendor invoice number';
  end if;

  if (v_cause is not null or v_received is not null) and (v_type <> 'purchase' or v_kind <> 'credit_memo') then   -- 0161
    raise exception 'Only a received credit memo has a cause and a reception date';
  end if;
  if v_received < v_date then
    raise exception 'A credit memo cannot be received before its own date';
  end if;
  if v_cause is not null and v_cause not in ('return_discount', 'bad_debt', 'law_error', 'insolvency', 'other') then
    raise exception 'Invalid cause of the credit memo: %', v_cause;
  end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;

  -- Rectificativa: debe identificar la factura que corrige (del mismo tercero y tipo)
  if v_kind = 'credit_memo' then
    if v_corr is null and v_corr_ref is null then
      raise exception 'A credit memo must identify the invoice it corrects';
    end if;
    if v_corr is not null then
      select * into c from erp.invoices where id = v_corr;
      if c.id is null or c.company_id <> v_company or c.partner_id <> v_partner.id
         or c.invoice_type <> v_type or c.document_kind <> 'invoice' then
        raise exception 'The corrected invoice must be an invoice of the same partner';
      end if;
      if not p ? 'related_price' and exists (select 1 from erp.related_party_operations o where o.invoice_id = v_corr) then   -- 0137
        raise exception 'Invoice % is with a related party: tick the box and write the fair value here too', c.invoice_no;
      end if;
      if c.currency_code <> v_cur then   -- 0130
        raise exception 'The credit memo must be in the currency of the invoice it corrects (%)', c.currency_code;
      end if;
    end if;
  end if;

  select * into v_fy from erp.fiscal_years
  where company_id = v_company and v_posting between starting_date and ending_date;
  if v_fy.id is null then
    raise exception 'No fiscal year for date %', v_posting;
  end if;

  -- 0134 · v0.95.0: el contrato y la retención de garantía, con su subcuenta creada si es la primera vez
  p := erp.contract_invoice_payload(p);
  if nullif(p->>'retention_pct', '') is not null then
    perform erp.retention_account(v_partner.id, (p->>'retention_long')::boolean);
  end if;

  -- 0159: cada anticipo que se descuenta queda reservado hasta acabar. Dos facturas a la vez no pueden gastar el mismo saldo
  perform pg_advisory_xact_lock(hashtext('advance/' || q.id)) from (
    select distinct x->>'advance_invoice_id' as id from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) x
    where nullif(x->>'advance_invoice_id', '') is not null
    union select v_corr::text where v_corr is not null   -- 0160: y el que se rectifica
    order by 1) q;

  -- Cálculo (valida líneas, cuentas, tipos y regla del lado)
  select jsonb_agg(to_jsonb(e)) into v_lines from erp.invoice_entry_lines(p) e;
  select e.tax_base, case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end
    into v_wh_base, v_wh_amt
  from jsonb_to_recordset(v_lines) as e(tax_base numeric, debit numeric, credit numeric, line_role text)
  where e.line_role = 'withholding';

  select case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end into v_ret   -- 0134
  from jsonb_to_recordset(v_lines) as e(debit numeric, credit numeric, line_role text) where e.line_role = 'retention';

  select e.credit into v_outlay from jsonb_to_recordset(v_lines) as e(credit numeric, line_role text) where e.line_role = 'outlay';   -- 0135

  -- Numeración correlativa por serie y ejercicio (F/R ventas · C/CR compras), sin huecos
  v_prefix := case v_type || '/' || v_kind
                when 'sale/invoice' then 'F' when 'sale/credit_memo' then 'R'
                when 'purchase/invoice' then 'C' else 'CR' end;
  -- 0158: el número es del año en que se expide, aunque la operación sea del anterior
  v_no_year := case when v_operation is null then v_fy.year
                    else coalesce((select f.year from erp.fiscal_years f where f.company_id = v_company and v_date between f.starting_date and f.ending_date),
                                  extract(year from v_date)::int) end;
  perform pg_advisory_xact_lock(hashtext('invoice/' || v_company || '/' || v_prefix || '/' || v_no_year));
  select coalesce(max(split_part(i.invoice_no, '-', 3)::int), 0) + 1 into v_seq
  from erp.invoices i
  where i.company_id = v_company and i.invoice_type = v_type and i.invoice_no like v_prefix || '-' || v_no_year || '-%';
  v_no := v_prefix || '-' || v_no_year || '-' || erp.seq_no(v_seq, 4);

  -- Asiento
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_posting,
          coalesce(v_desc, case v_kind when 'credit_memo' then 'Rectificativa ' else 'Factura ' end
                           || coalesce(v_ext, v_no) || ' · ' || v_partner.name),
          case v_type when 'sale' then v_no else v_ext end)
  returning id into v_entry;

  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id,
                                 tax_code, tax_base, description)
  select v_entry, v_company, e.line_no, e.gl_account_id, e.debit, e.credit, v_partner.id,
         case when e.line_role = 'tax' then e.tax_code end, e.tax_base, e.description
  from jsonb_to_recordset(v_lines) as e(line_no int, gl_account_id uuid, debit numeric, credit numeric,
                                        tax_code text, tax_base numeric, line_role text, description text)
  where e.line_role <> 'tax_exempt';

  v_entry_no := erp.post_entry(v_entry);

  -- Resumen por tipo de impuesto con signo (negativo si reduce: rectificativas, devoluciones…)
  --   tax_amount: cuota (en ISP, la autorrepercutida) · surcharge_amount: recargo de equivalencia · deductible: ¿se deduce?
  select jsonb_agg(jsonb_build_object('tax_code', x.tax_code, 'tax_base', x.tax_base, 'tax_amount', x.tax_amount,
           'surcharge_amount', x.surcharge, 'deductible', x.deductible, 'reverse_charge', x.rc,
           'deductible_amount', x.deductible_amount, 'advance_cost', x.advance_cost))   -- 0162
    into v_taxes
  from (
    select e.tax_code, max(e.tax_base) as tax_base,
           coalesce(sum(e.sgn) filter (where e.line_role in ('tax', 'tax_nd')), 0) as tax_amount,
           coalesce(sum(e.sgn) filter (where e.line_role in ('surcharge', 'surcharge_nd')), 0) as surcharge,
           coalesce(sum(e.sgn) filter (where e.line_role = 'tax'), 0) as deductible_amount,
           coalesce(sum(e.sgn) filter (where e.line_role = 'advance_cost'), 0) as advance_cost,
           not bool_or(e.line_role in ('tax_nd', 'surcharge_nd')) as deductible,
           bool_or(e.line_role = 'tax_rc') as rc
    from (select e.*, case when (v_type = 'purchase') = (e.debit > 0) then e.debit + e.credit else -(e.debit + e.credit) end as sgn
          from jsonb_to_recordset(v_lines) as e(tax_code text, tax_base numeric, debit numeric, credit numeric, line_role text)
          where e.line_role in ('tax', 'tax_exempt', 'tax_nd', 'tax_rc', 'surcharge', 'surcharge_nd', 'advance_cost')) e
    group by e.tax_code) x;
  -- 0163: lo que espera a la entrega sale de la base del anticipo y entra en la de la factura final. El total de cada una no cambia
  v_adv_for := erp.invoice_advance_for(p);
  select jsonb_agg(x.o || jsonb_build_object('moved_base', m.moved, 'tax_base', (x.o->>'tax_base')::numeric - m.moved)) into v_taxes
  from jsonb_array_elements(v_taxes) x(o)
  cross join lateral (select coalesce(-sum(e.sign * e.amount), 0) as moved from jsonb_to_recordset(v_lines) as e(src_line int, tax_code text, sign int, amount numeric, line_role text)
                      where e.line_role = 'base' and e.tax_code = x.o->>'tax_code'
                        and erp.eu_line_waits(p, (select tc.rate_category from erp.tax_codes tc where tc.code = e.tax_code), nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid)) m;
  -- Total de la factura: lo que cobra el proveedor (en ISP la cuota no la cobra él)
  select sum(x.tax_base), sum(x.tax_amount) filter (where not x.reverse_charge), sum(x.surcharge_amount)
    into v_base, v_tax, v_surcharge
  from jsonb_to_recordset(v_taxes) as x(tax_base numeric, tax_amount numeric, surcharge_amount numeric, reverse_charge boolean);
  v_tax := coalesce(v_tax, 0); v_surcharge := coalesce(v_surcharge, 0);
  -- 0130 · el total en divisa: la base tal como se escribió (con su signo) + el impuesto pasado a divisa al mismo tipo
  if v_cur <> 'EUR' then
    select sum(e.sign * nullif(p->'lines'->(e.src_line - 1)->>'amount_fc', '')::numeric) into v_base_fc
    from jsonb_to_recordset(v_lines) as e(src_line int, sign int, line_role text) where e.line_role = 'base';
    v_base_fc := round(v_base_fc + (v_tax + v_surcharge) * v_rate, 2);
  end if;

  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, external_document_no,
                            partner_id, invoice_date, posting_date, description, corrected_invoice_id, corrected_reference,
                            total_base, total_tax, total_amount, entry_id,
                            withholding_code, withholding_base, withholding_amount, total_surcharge, is_advance,
                            currency_code, fx_rate, book_fx_rate, total_amount_fc,
                            contract_id, retention_pct, retention_amount, retention_due_date, outlay_amount, operation_date,
                            correction_cause, received_on, advance_for)   -- 0134, 0135, 0158, 0161 y 0163
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p),   -- 0103: factura de anticipo
          v_cur, v_rate, v_rate, v_base_fc,   -- 0130: divisa, tipo inicial, tipo en libros y total en divisa
          nullif(p->>'contract_id', '')::uuid, case when v_ret is not null then (p->>'retention_pct')::numeric end, coalesce(v_ret, 0),   -- 0134
          case when v_ret is not null then (p->>'retention_due_date')::date end, coalesce(v_outlay, 0), v_operation,
          v_cause, v_received, v_adv_for)
  returning id into v_inv;

  -- 0162: los impuestos van antes que las líneas, porque el coste de un activo necesita su parte no deducible
  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, surcharge_amount, deductible,
                                     deductible_amount, advance_cost, moved_base)
  select v_inv, v_company, x.tax_code, x.tax_base, x.tax_amount, x.surcharge_amount, x.deductible,
         case when v_type = 'purchase' then x.deductible_amount else 0 end, x.advance_cost, x.moved_base
  from jsonb_to_recordset(v_taxes) as x(tax_code text, tax_base numeric, tax_amount numeric, surcharge_amount numeric,
                                        deductible boolean, deductible_amount numeric, advance_cost numeric, moved_base numeric);

  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign,
                                 advance_invoice_id, material_id, quantity, product_id, corrected_line_no, credited_asset)   -- 0165
  select v_inv, v_company, e.src_line, e.gl_account_id, e.description, e.amount, e.tax_code, e.sign,
         case when erp.invoice_is_advance(p) then null   -- 0105 · SEG-34: la factura de anticipo no descuenta nada
              else nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid end,   -- 0103: la línea que descuenta un anticipo
         (select m.id from erp.materials m where m.company_id = v_company
           and m.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'material'))),   -- 0120: material del almacén
         nullif(p->'lines'->(e.src_line - 1)->>'quantity', '')::numeric,
         (select cp.id from erp.cost_products cp where cp.company_id = v_company
           and cp.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'product'))),   -- 0125: producto vendido (cajas)
         case when v_kind = 'credit_memo' then nullif(p->'lines'->(e.src_line - 1)->>'corrected_line_no', '')::int end,   -- 0165: qué línea y qué bien corrige
         case when v_kind = 'credit_memo' then nullif(p->'lines'->(e.src_line - 1)->>'credited_asset', '')::uuid end
  from jsonb_to_recordset(v_lines) as e(src_line int, gl_account_id uuid, description text, amount numeric,
                                        tax_code text, sign int, line_role text)
  where e.line_role = 'base';

  if v_ret is not null then perform erp.retention_register(v_inv); end if;   -- 0134
  if v_outlay > 0 then perform erp.outlay_register(v_inv); end if;   -- 0135
  if p ? 'related_price' then perform erp.related_register(v_inv, p); end if;   -- 0137
  -- 0120 · la factura de compra con material crea su entrada en el kárdex
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'material'), '') is not null) then
    perform erp.stock_invoice_lines(v_inv, p);
  end if;
  -- 0125 · la factura emitida con producto guarda las cajas vendidas (el pronóstico las lee)
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'product'), '') is not null) then
    perform erp.invoice_product_check(v_inv, p);
  end if;
  perform set_config('erp.invoice_engine', 'off', true);

  return query select v_inv, v_no, v_entry_no;
exception
  when unique_violation then
    raise exception 'Invoice % of % is already registered', coalesce(v_ext, v_no), v_partner.name;
end $function$
;

CREATE OR REPLACE FUNCTION erp.run_audit_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS TABLE(code text, sort integer, area text, status text, title text, title_en text, why text, why_en text, fix text, fix_en text, screen text, book numeric, ledger numeric, difference numeric, items integer, details jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_to     date := coalesce(p_to_date, (select f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year));
  v_type   text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  r        record;
  v_sev    text;
  v_prefix text;
  v_sign   int;
  v_err    boolean;
  v_book numeric; v_ledger numeric; v_items int; v_det jsonb;
  v_al     erp.audit_line[];   -- v0.52.3: los apuntes del ejercicio con su origen, calculados UNA vez para todas
  v_rules  jsonb;   -- v0.52.2: reglas de las cuentas controladas de la empresa
begin
  -- v0.52.3: el permiso, una vez (erp.can_report, como la seguridad fila a fila) y no en cada fila de cada consulta;
  -- todas las consultas de abajo filtran por la empresa
  if not erp.can_report(p_company) then return; end if;
  if v_type is null or v_to is null then return; end if;
  -- v0.52.4: solo los apuntes que usan las comprobaciones (cuentas 47, con impuesto y asientos manuales)
  select array_agg(x) into v_al from erp.audit_lines_checks(p_company, p_year, v_to) x;
  v_al := coalesce(v_al, '{}');     -- empresa o ejercicio que no existe (o no se puede ver)

  for r in select * from erp.audit_checks c order by c.sort loop
    v_book := null; v_ledger := null; v_items := 0; v_det := '[]'; v_sev := r.severity;

    if r.code in ('vat_input', 'vat_output') then
      -- 472 al Debe (soportado) · 477 al Haber (repercutido); sin liquidación ni prorrata
      v_prefix := case r.code when 'vat_input' then '472' else '477' end;
      v_sign   := case r.code when 'vat_input' then 1 else -1 end;
      select coalesce(sum(v_sign * (a.debit - a.credit)) filter (where a.source = 'invoice'), 0),
             coalesce(sum(v_sign * (a.debit - a.credit)), 0)
      into v_book, v_ledger
      from unnest(v_al) a
      where a.account_no like v_prefix || '%' and a.source not in ('settlement', 'pro_rata');
      -- Detalle: asientos manuales o importados (cada uno junto con su contraasiento: si se anularon, no salen)
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(v_sign * (a.debit - a.credit)) as amount
        from unnest(v_al) a
        where a.account_no like v_prefix || '%' and a.source in ('manual', 'import')
        group by a.k, a.source having sum(a.debit - a.credit) <> 0
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'tax_quota' then
      -- v0.33.1: apuntes manuales o importados en 472 / 477 con base y tipo, cuya cuota no es base × tipo
      --   (tolerancia de 1 céntimo por redondeo; un asiento ya anulado no cuenta)
      with x as (
        select e.id as entry_id, e.entry_no, e.posting_date,
               case when e.import_batch_id is not null then 'import' else 'manual' end as source,
               g.account_no, l.tax_code, c.rate_pct, l.tax_base,
               abs(l.debit - l.credit) as amount, round(abs(l.tax_base) * c.rate_pct / 100, 2) as expected
        from erp.journal_lines l
        join erp.journal_entries e on e.id = l.entry_id
        join erp.fiscal_years fy on fy.id = e.fiscal_year_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        join erp.tax_codes c on c.code = l.tax_code
        where e.company_id = p_company and fy.year = p_year and e.status = 'posted' and e.entry_type = 'normal'
          and l.company_id = p_company and g.company_id = p_company and fy.company_id = p_company   -- v0.52.3
          and e.posting_date <= v_to and e.reversal_of is null
          and not exists (select 1 from erp.journal_entries rv
                          where rv.reversal_of = e.id and rv.status = 'posted' and rv.posting_date <= v_to)
          and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
          and (g.account_no like '472%' or g.account_no like '477%')
          and coalesce(l.tax_base, 0) <> 0
      ), n as (
        select x.*, row_number() over (order by x.posting_date, x.entry_no) as rn
        from x where abs(x.amount - x.expected) > 0.01
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'rate_pct', n.rate_pct, 'tax_base', n.tax_base,
                                                   'amount', n.amount, 'expected', n.expected)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'withholdings' then
      -- Libro: retenciones practicadas en facturas recibidas (modelos 111 / 115)
      select coalesce(sum(w.withholding_amount), 0) into v_book
      from erp.v_withholding_register w
      where w.company_id = p_company and w.fiscal_year = p_year and w.side = 'withheld' and w.posting_date <= v_to;
      -- v0.38.0: más el IRPF de las nóminas (también va al modelo 111, casillas 01 a 03)
      v_book := v_book + coalesce((select sum(s.irpf) from erp.payslips s
                                   join erp.payroll_runs pr on pr.id = s.run_id
                                   join erp.journal_entries je on je.id = pr.entry_id
                                   join erp.fiscal_years f on f.id = je.fiscal_year_id
                                   where pr.company_id = p_company and pr.status = 'posted' and f.year = p_year and pr.period <= v_to), 0);
      -- Contabilidad: asientos que ABONAN la 4751 (las retenciones). Los que la cargan son el ingreso en Hacienda.
      -- Un contraasiento va con su original (por eso se agrupa por k y el signo es el del original).
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(a.credit - a.debit) as amount,
               (select sum(l.credit - l.debit) from erp.journal_lines l join erp.gl_accounts ga on ga.id = l.gl_account_id
                where l.entry_id = a.k and ga.account_no like '4751%' and ga.account_no not like '47512%') as original
        from unnest(v_al) a
        where a.account_no like '4751%' and a.account_no not like '47512%'   -- v0.42.0: la 47512 (dividendos) va al modelo 123
        group by a.k, a.source
      ), n as (
        select g.*, e.entry_no, e.posting_date,
               row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
        where g.original > 0
      )
      select coalesce(sum(n.amount), 0),
             count(*) filter (where n.source in ('manual', 'import') and n.amount <> 0)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.source in ('manual', 'import') and n.amount <> 0), '[]')
      into v_ledger, v_items, v_det
      from n;

    elsif r.code = 'tax_forms_settlements' then
      -- v0.39.0 · el resultado de cada modelo trimestral (303 / 420, desde el libro registro) frente a su liquidación
      --   contabilizada (desde la contabilidad): un trimestre liquidado aceptando una diferencia
      with q as (
        select g.q, erp.quarter_end(p_year, g.q) as q_end,
               (select b.amount from erp.tax_form_boxes(p_company, p_year, g.q) b where b.box = case v_type when 'VAT' then '46' else '41' end) as form_result,
               (select s.output_tax - s.input_tax from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type
                  and s.year = p_year and s.quarter = g.q and s.status = 'posted') as settled
        from generate_series(1, 4) g(q)
        where erp.quarter_end(p_year, g.q) <= v_to
      ), n as (   -- solo los trimestres liquidados (los que faltan por liquidar los avisa el asistente de cierre)
        select q.*, row_number() over (order by q.q) as rn from q
        where q.settled is not null and q.settled <> q.form_result
      )
      select (select coalesce(sum(form_result), 0) from q where settled is not null), (select coalesce(sum(settled), 0) from q), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('quarter', n.q, 'form', case v_type when 'VAT' then '303' else '420' end,
                                                   'form_result', n.form_result, 'settled', n.settled, 'amount', coalesce(n.settled, 0) - n.form_result)
                                order by n.rn), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'form347_missing_vat' then
      -- v0.39.0 · terceros que hay que declarar en el 347 (más de 3.005,06 € en el año) y no tienen NIF
      with n as (select f.*, row_number() over (order by f.partner_name) as rn from erp.form_347(p_company, p_year) f where f.missing_vat_no)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', n.partner_id, 'partner_name', n.partner_name, 'op_key', n.op_key,
                                                   'amount', n.total) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'sources_review' then
      -- v0.39.0 · fuentes oficiales sin revisar en más de un año (las normas y las instrucciones cambian)
      with n as (select s.*, row_number() over (order by s.checked, s.key) as rn from erp.sources s where s.checked < current_date - interval '1 year')
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('key', n.key, 'name', n.title, 'issuer', n.issuer, 'checked', n.checked) order by n.rn), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'partners' then
      with x as (
        select 'purchase' as t, a.* from erp.aging(p_company, 'purchase', v_to) a
        union all
        select 'sale', a.* from erp.aging(p_company, 'sale', v_to) a
      ), d as (
        select x.*, row_number() over (order by abs(x.account_balance - x.total) desc, x.partner_name) as rn
        from x where x.account_balance <> x.total
      )
      select coalesce(sum(d.total), 0), coalesce(sum(d.account_balance), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', d.partner_id, 'partner_name', d.partner_name,
                                                   'account_no', d.partner_account_no, 'invoice_type', d.t,
                                                   'pending', d.total, 'balance', d.account_balance,
                                                   'amount', d.account_balance - d.total)
                                order by d.rn) filter (where d.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from d;

    elsif r.code = 'anomalies' then
      select count(*)::int, bool_or(b.severity = 'error'),
             coalesce(jsonb_agg(jsonb_build_object('account_no', b.account_no, 'account_name', b.name, 'expected', b.expected,
                                                   'amount', b.balance, 'reclass_to', b.reclass_to, 'severity', b.severity,
                                                   'note', b.note, 'note_en', b.note_en)), '[]')
      into v_items, v_err, v_det
      from erp.balance_anomalies(p_company, p_year, null, v_to) b;
      if v_err then v_sev := 'error'; end if;
      v_det := coalesce((select jsonb_agg(j.d) from jsonb_array_elements(v_det) with ordinality j(d, n) where j.n <= 50), '[]');

    elsif r.code = 'tax_territory' then
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, min(a.tax_code) as tax_code, sum(a.debit - a.credit) as amount
        from unnest(v_al) a join erp.tax_codes c on c.code = a.tax_code
        where c.tax_type <> v_type
        group by a.k, a.source
        having count(*) filter (where a.entry_id = a.k) > count(*) filter (where a.entry_id <> a.k)  -- sin anular
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'controlled' then
      -- Manuales sin anular que tocan una cuenta controlada; no cuentan los vinculados a un pago (ya están conciliados)
      -- v0.52.2: en bloque (antes, erp.entry_controlled_lines asiento por asiento: 20 s con muchos asientos manuales).
      -- Las reglas de las cuentas de la empresa, en un mapa { cuenta: { modules, side } } (una búsqueda por cuenta), y
      -- cada asiento se queda con su primera línea (por su orden) que toca una cuenta controlada por el lado que controla.
      select coalesce(jsonb_object_agg(d.account_no, jsonb_build_object('modules', to_jsonb(x.modules), 'side', x.side)), '{}')
      into v_rules
      from (select g.account_no from erp.gl_accounts g where g.company_id = p_company) d
      cross join lateral erp.control_rule_for(d.account_no) x
      where x.account_prefix is not null and cardinality(x.modules) > 0;

      with m as (
        select distinct a.entry_id, a.entry_no, a.posting_date
        from unnest(v_al) a
        where a.source = 'manual' and a.entry_id = a.k
      ), hit as (
        select distinct on (m.entry_id) m.entry_id, m.entry_no, m.posting_date, g.account_no,
               v_rules -> g.account_no -> 'modules' as modules
        from m
        join erp.journal_lines l on l.entry_id = m.entry_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        where v_rules ? g.account_no
          and (v_rules -> g.account_no ->> 'side' = 'both'
               or (v_rules -> g.account_no ->> 'side' = 'debit'  and coalesce(l.debit, 0) > 0)
               or (v_rules -> g.account_no ->> 'side' = 'credit' and coalesce(l.credit, 0) > 0))
          and not exists (select 1 from erp.journal_entries x
                          where x.reversal_of = m.entry_id and x.status = 'posted' and x.posting_date <= v_to)
          and not exists (select 1 from erp.payments py where py.entry_id = m.entry_id and py.linked and py.cancelled_on is null)
        order by m.entry_id, l.line_no
      ), n as (
        select hit.*, row_number() over (order by hit.posting_date, hit.entry_no) as rn from hit
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'account_no', n.account_no, 'modules', n.modules)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'assets_ledger' then
      -- v0.35.0 · cada cuenta de inmovilizado (coste de los activos en uso) y de amortización acumulada (lo amortizado)
      --   frente a su saldo contable a la fecha (sin terrenos 210 / 220, que no tienen ficha amortizable)
      with f as (
        select a.asset_account_id as acc, sum(a.cost) as book from erp.fixed_assets a
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to) and a.acquisition_date <= v_to
        group by 1
        union all
        select a.depreciation_account_id, -sum(d.amount) from erp.fixed_assets a
        join erp.asset_depreciations d on d.asset_id = a.id and d.period_end <= v_to
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
        union all
        -- v0.37.0 · el deterioro (29x) frente al deterioro neto de las fichas
        select (select jl.gl_account_id from erp.journal_lines jl join erp.gl_accounts g2 on g2.id = jl.gl_account_id
                where jl.entry_id = ev.entry_id and g2.account_no like '29%' limit 1),
               -sum(case ev.kind when 'impairment' then ev.amount else -ev.amount end)
        from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
        where ev.company_id = p_company and ev.kind in ('impairment', 'reversal') and ev.event_date <= v_to
          and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
      ), l as (
        -- saldo acumulado a la fecha: todos los ejercicios, sin los asientos de cierre ni las aperturas del propio ERP
        -- (repetirían saldos); una apertura IMPORTADA sí cuenta
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (left(g.account_no, 2) in ('20', '21', '22', '28') or left(g.account_no, 3) in ('290', '291', '292'))
          and left(g.account_no, 3) not in ('210', '220')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'assets_pending' then
      -- v0.35.0 · activos con amortización pendiente hasta el último fin de mes de la fecha de corte
      -- (último fin de mes: la propia fecha si es fin de mes; si no, el del mes anterior)
      with c as (select (date_trunc('month', v_to + 1) - interval '1 day')::date as cut),
      p as (
        select a.id, a.code, a.name, a.start_date,
               erp.asset_depr_at(a.id, c.cut) - erp.asset_posted(a.id) as pending,
               (select max(d.period_end) from erp.asset_depreciations d where d.asset_id = a.id) as last_period
        from erp.fixed_assets a cross join c
        where a.company_id = p_company and a.status = 'active'
      ), n as (select p.*, row_number() over (order by p.code) as rn from p where p.pending > 0)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('asset_id', n.id, 'code', n.code, 'name', n.name, 'amount', n.pending,
                                                   'last_period', n.last_period) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'adjustments_ledger' then
      -- v0.36.0 · 480 / 485 / 4009 / 4309 frente a las periodificaciones vivas y 490 frente a los deterioros vivos, a la fecha
      --   (viva: contabilizada hasta la fecha y aún sin revertir, aplicar ni anular a esa fecha)
      with f as (
        select a.balance_account_id as acc,
               sum(case when a.kind in ('prepaid_expense', 'accrued_income') then a.amount else -a.amount end) as book
        from erp.accruals a
        where a.company_id = p_company and a.cutoff_date <= v_to
          and (a.reversal_date is null or a.reversal_date > v_to)
          and (a.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = a.cancel_entry_id) > v_to)
        group by 1
        union all
        select (select g.id from erp.gl_accounts g join erp.journal_lines jl on jl.gl_account_id = g.id
                where jl.entry_id = i.entry_id and g.account_no like '490%' limit 1), -sum(i.amount)
        from erp.receivable_impairments i
        where i.company_id = p_company and i.impair_date <= v_to
          and (i.end_date is null or i.end_date > v_to)
          and (i.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = i.cancel_entry_id) > v_to)
        group by 1
        union all
        -- 0134 · v0.95.0: lo pendiente de certificar de cada contrato (ingreso apuntado − certificado + lo que ya está en el pasivo)
        select k.asset_account_id, coalesce(cm.income, 0) + greatest(-coalesce(cm.balance, 0), 0)
               - coalesce((select sum(il.amount * il.sign) from erp.invoices ci join erp.invoice_lines il on il.invoice_id = ci.id and il.gl_account_id = k.asset_account_id
                           where ci.contract_id = k.id and ci.invoice_type = 'sale' and ci.posting_date <= v_to), 0)
        from erp.contracts k left join lateral (select m.income, m.balance from erp.contract_months m where m.contract_id = k.id
          and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 <= v_to order by m.year desc, m.month desc limit 1) cm on true
        where k.company_id = p_company
        union all
        -- 0137 · v0.98.0: lo corregido de otro año en esas cuentas, menos lo ya imputado
        select pa.account_id, pa.gross - sign(pa.gross) * coalesce((select sum(r2.amount) from erp.prior_period_releases r2 join erp.journal_entries e2 on e2.id = r2.entry_id
               where r2.adjustment_id = pa.id and e2.posting_date <= v_to), 0)
        from erp.prior_period_adjustments pa join erp.gl_accounts pg on pg.id = pa.account_id
        where pa.company_id = p_company and pa.status = 'active' and pa.adjustment_date <= v_to and pg.account_no ~ '^(480|485|4009|4309|490)'
        union all
        -- 0135 · v0.96.0: el trabajo hecho y sin facturar de cada trabajo por horas (lo apuntado − lo que ya salió en sus facturas)
        select sj.asset_account_id,
               coalesce((select sum(jm.move) from erp.job_months jm where jm.job_id = sj.id and (make_date(jm.year, jm.month, 1) + interval '1 month')::date - 1 <= v_to), 0)
               - coalesce((select sum(jb.wip_amount) from erp.job_bills jb where jb.job_id = sj.id and jb.bill_date <= v_to), 0)
        from erp.service_jobs sj where sj.company_id = p_company and sj.kind = 'hourly'
      ), l as (
        -- saldo acumulado a la fecha (todos los ejercicios, sin cierres ni aperturas del propio ERP), como assets_ledger
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (g.account_no like '480%' or g.account_no like '485%' or g.account_no like '4009%'
               or g.account_no like '4309%' or g.account_no like '490%')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'accruals_unreversed' then
      -- v0.36.0 · periodificaciones de un ejercicio anterior que siguen sin revertir en este
      with fy as (select f.starting_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select a.id, a.code, a.description, a.cutoff_date, a.amount, row_number() over (order by a.code) as rn
        from erp.accruals a cross join fy
        where a.company_id = p_company and a.status = 'active' and a.cutoff_date < fy.starting_date and fy.starting_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('accrual_id', n.id, 'code', n.code, 'name', n.description,
                                                   'cutoff_date', n.cutoff_date, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code in ('provisions_ledger', 'inventory_ledger', 'payroll_ledger', 'financing_ledger', 'grants_ledger', 'advances_ledger') then
      -- v0.37.0 · las cuentas de provisiones (141 / 142 / 5291 / 5292 / 499, y la 5293 de antes de la v1.21.1) y de existencias (30-36 / 39) frente a lo
      --   que han contabilizado sus módulos: la diferencia es un asiento manual o un saldo importado sin su ficha
      with lm as (
        select g.id as acc, sum(jl.debit - jl.credit) as amount,
               -- 0165: en una cuota, la deuda que devuelve es la del cuadro, diga lo que diga el asiento
               case when r.code = 'financing_ledger' then (select sum(case when g.id = lo.short_account_id then lv.short_part else 0 end + case when g.id = lo.long_account_id then lv.long_part else 0 end)
                 from erp.loan_events lv join erp.loans lo on lo.id = lv.loan_id where lv.entry_id = e.id and lv.status = 'posted' and lv.kind = 'payment' and g.id in (lo.short_account_id, lo.long_account_id)) end as plan,
               bool_or(exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
                       or exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id and ic.status = 'posted')
                       -- v0.38.0: la nómina y sus pagos
                       or exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))
                       -- v0.43.0: los préstamos y el leasing (también la factura de la cuota)
                       or exists (select 1 from erp.loan_events le where le.entry_id = e.id and le.status = 'posted')
                       -- v0.44.0: las subvenciones, y la regularización de los grupos 8 y 9 contra la 130 del cierre
                       or exists (select 1 from erp.grant_events ge where ge.entry_id = e.id and ge.status = 'posted')
                       or e.entry_type = 'closing_pl'
                       -- v0.62.0: las facturas de anticipo y las que lo descuentan (438 / 407)
                       or exists (select 1 from erp.invoices iv where iv.entry_id = e.id
                                  and (iv.is_advance or exists (select 1 from erp.invoice_lines il
                                                                where il.invoice_id = iv.id and il.advance_invoice_id is not null)))
                       -- v0.93.0: los depósitos de las estancias (cobro, aplicación en la factura y no-show)
                       or exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id, st.cancel_entry_id))
                       or exists (select 1 from erp.stays st join erp.payments sp on sp.id = st.applied_payment_id where sp.entry_id = e.id)
                       -- v0.94.0: la factura de salida que descuenta un depósito, las devoluciones y su ajuste de fin de mes
                       or exists (select 1 from erp.stays st join erp.invoices si on si.id = st.invoice_id where si.entry_id = e.id and st.deposit > 0)
                       or exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))
                       or exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))
                       or exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))
                       -- v0.98.0: el cambio de método del almacén (31) y las correcciones de otro año
                       or exists (select 1 from erp.prior_period_adjustments pa where pa.entry_id in (e.id, e.reversal_of))
                       -- v0.95.0: el grado de avance de los contratos (4999 y 4994)
                       or exists (select 1 from erp.contract_months cm where e.id = any (cm.entry_ids))) as module
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and case r.code when 'provisions_ledger' then g.account_no ~ '^(141|142|5291|5292|5293|499)'
                          when 'payroll_ledger' then g.account_no ~ '^(465|476)'   -- v0.38.0
                          when 'financing_ledger' then g.account_no ~ '^(170|171|174|520|521|524|527|528)'   -- v0.43.0
                          when 'grants_ledger' then g.account_no ~ '^(13[0-2]|172|522|4708|8|9)'   -- v0.44.0
                          when 'advances_ledger' then g.account_no ~ '^(407|438|239|209)'   -- v0.62.0 · 0105: AF-51
                          else g.account_no ~ '^3[0-6]|^39' end
          -- un movimiento anulado y su contraasiento se compensan: ninguno de los dos cuenta como del módulo
          and not (e.reversal_of is not null or e.reversed_by is not null)
        group by g.id, e.id
      ), x as (
        select acc, coalesce(sum(coalesce(plan, amount)) filter (where module), 0) as book, sum(amount) as ledger from lm group by acc
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'provisions_review' then
      -- v0.37.0 · al cierre, provisiones vivas sin revisar en el ejercicio (NRV 15.ª: se revisan en cada cierre)
      with fy as (select f.starting_date, f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select pv.id, pv.code, pv.description, erp.provision_balance(pv.id) as balance,
               (select max(m.movement_date) from erp.provision_movements m where m.provision_id = pv.id) as last_date,
               row_number() over (order by pv.code) as rn
        from erp.provisions pv cross join fy
        where pv.company_id = p_company and pv.status = 'active' and v_to >= fy.ending_date
          and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date < fy.starting_date)
          and not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                          and m.movement_date between fy.starting_date and fy.ending_date)
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('provision_id', n.id, 'code', n.code, 'name', n.description,
                                                   'amount', n.balance, 'last_date', n.last_date) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bank_reconciliation' then
      -- 0105 · K5: un banco con movimientos en los dos últimos meses y sin conciliación cerrada en ese tiempo
      with n as (
        select g.account_no, g.name,
               (select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed') as last_rec,
               row_number() over (order by g.account_no) as rn
        from erp.cash_accounts ca join erp.gl_accounts g on g.id = ca.gl_account_id
        where ca.company_id = p_company and ca.kind = 'bank' and ca.active
          and exists (select 1 from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
                      where jl.gl_account_id = g.id and e.status = 'posted' and e.posting_date between v_to - 60 and v_to
                        and e.entry_type not in ('closing', 'closing_pl'))
          and coalesce((select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed'),
                       '-infinity'::date) < v_to - 60
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'last_date', n.last_rec)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bills_overdue' then
      -- 0107 · efectos vencidos (a la fecha) que siguen en cartera, en el banco, descontados o cedidos
      with n as (
        select b.bill_no, b.instrument, b.status, b.due_date, b.amount, bp.name as partner_name,
               row_number() over (order by b.due_date, b.bill_no) as rn
        from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
        where b.company_id = p_company and b.status in ('portfolio', 'collection', 'discounted', 'factored')
          and b.due_date < v_to and b.issue_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('bill_no', n.bill_no, 'instrument', n.instrument, 'status', n.status,
                                                   'due_date', n.due_date, 'partner_name', n.partner_name, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'impairments_collected' then
      -- v0.36.0 · deterioro individual vivo de una factura que ya no tiene nada pendiente (cobrada o rectificada)
      with n as (
        select i.id, i.code, i.amount, o.invoice_no, o.partner_name, row_number() over (order by i.code) as rn
        from erp.receivable_impairments i
        join erp.open_items(p_company, v_to) o on o.invoice_id = i.invoice_id
        where i.company_id = p_company and i.method = 'individual' and i.status = 'active' and i.impair_date <= v_to
          and o.pending <= 0
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('impairment_id', n.id, 'code', n.code, 'invoice_no', n.invoice_no,
                                                   'partner_name', n.partner_name, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;
    end if;

    code := r.code; sort := r.sort; area := r.area;
    status := case when coalesce(v_ledger, 0) = coalesce(v_book, 0) and v_items = 0 then 'ok' else v_sev end;
    title := r.title; title_en := r.title_en; why := r.why; why_en := r.why_en; fix := r.fix; fix_en := r.fix_en;
    screen := r.screen; book := v_book; ledger := v_ledger;
    difference := case when v_book is null then null else v_ledger - v_book end;
    items := v_items; details := v_det;
    return next;
  end loop;
end $function$
;

do $$ declare f text; begin
  foreach f in array array['asset_depr_calc(uuid, date, boolean)', 'credit_asset_options(uuid)', 'sale_line_left(uuid, integer)', 'nondeductible_rows(jsonb, text, numeric, boolean, uuid)'] loop
    execute format('revoke execute on function erp.%s from anon, public', f);
    execute format('grant execute on function erp.%s to authenticated', f);
  end loop;
end $$;
notify pgrst, 'reload schema';
