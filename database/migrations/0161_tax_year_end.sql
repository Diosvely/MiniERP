-- =====================================================================
-- 0161 · v1.21.6 · CIERRE DE IVA E IGIC: lo que confirmó la auditoría externa 04A (ADR 0137)
-- ---------------------------------------------------------------------
--   1. La devolución del cuarto trimestre pide todo el saldo a favor a 31 de diciembre, y ese saldo ya no se vuelve a ofrecer.
--   2. Una liquidación registrada enseña lo que se decidió. Las diferencias de cada lado se guardan y se aceptan expresamente.
--   3. Lo que sobra de un trimestre se compensa durante cuatro años, empezando por lo más antiguo.
--   4. Casillas 43 y 45 del 420, 118 del 425, 85 y 662 del 390: según sus instrucciones.
--   5. La rectificativa recibida guarda la causa y el día en que llegó, y se avisa si cae en otro trimestre.
-- No cambia nada de lo ya registrado. Va después de la 0160. Pruebas: fase 143. Re-ejecutable.
-- =====================================================================

-- ---------- 1. Columnas ----------
alter table erp.tax_settlements add column if not exists difference_output numeric(15,2);
alter table erp.tax_settlements add column if not exists difference_input numeric(15,2);
comment on column erp.tax_settlements.difference_output is 'Output tax in the books minus the invoice register when it was settled. Null before 0161 (ADR 0137)';
comment on column erp.tax_settlements.difference_input is 'Input tax in the books minus the invoice register when it was settled. Null before 0161 (ADR 0137)';

alter table erp.invoices add column if not exists correction_cause text;
alter table erp.invoices add column if not exists received_on date;
alter table erp.invoices drop constraint if exists invoices_correction_cause_check;
alter table erp.invoices add constraint invoices_correction_cause_check
  check (correction_cause is null or (correction_cause in ('return_discount', 'bad_debt', 'law_error', 'insolvency', 'other') and invoice_type = 'purchase' and document_kind = 'credit_memo'));
alter table erp.invoices drop constraint if exists invoices_received_on_check;
alter table erp.invoices add constraint invoices_received_on_check
  check (received_on is null or (invoice_type = 'purchase' and document_kind = 'credit_memo' and received_on >= invoice_date));
comment on column erp.invoices.correction_cause is 'Why a received credit memo lowers the deducted tax: it decides the tax period (ADR 0137)';
comment on column erp.invoices.received_on is 'Day a received credit memo arrived (ADR 0137)';

create or replace view erp.v_tax_settlements with (security_invoker = true) as
 SELECT s.id,
    s.company_id,
    s.tax_type,
    s.year,
    s.quarter,
    s.period_start,
    s.period_end,
        CASE s.tax_type
            WHEN 'VAT'::text THEN '303'::text
            ELSE '420'::text
        END AS form,
    s.output_tax,
    s.input_tax,
    s.carry_applied,
    s.final_result,
    s.register_difference,
    s.outcome,
    s.status,
    s.created_at,
    e.entry_no,
    s.difference_output,
    s.difference_input
   FROM (erp.tax_settlements s
     LEFT JOIN erp.journal_entries e ON ((e.id = s.entry_id)));
revoke all on erp.v_tax_settlements from anon, public;
grant select on erp.v_tax_settlements to authenticated;

create or replace view erp.v_invoices with (security_invoker = true) as
 SELECT i.id,
    i.company_id,
    fy.year AS fiscal_year,
    i.invoice_type,
    i.document_kind,
    i.invoice_no,
    i.external_document_no,
    i.invoice_date,
    i.posting_date,
    i.description,
    i.partner_id,
    bp.name AS partner_name,
    bp.vat_registration_no,
    g.account_no AS partner_account_no,
    i.total_base,
    i.total_tax,
    i.total_amount,
    je.entry_no,
    ci.invoice_no AS corrected_invoice_no,
    COALESCE(ci.external_document_no, i.corrected_reference) AS corrected_reference,
    i.withholding_code,
    i.withholding_base,
    i.withholding_amount,
    (((i.total_amount - i.withholding_amount) - i.retention_amount) + i.outlay_amount) AS amount_due,
    i.total_surcharge,
    COALESCE(i.due_date, i.invoice_date) AS due_date,
    i.contract_id,
    k.code AS contract_code,
    i.retention_pct,
    i.retention_amount,
    i.retention_due_date,
    (EXISTS ( SELECT 1
           FROM (erp.invoice_tax_lines t
             JOIN erp.tax_codes c ON ((c.code = t.tax_code)))
          WHERE ((t.invoice_id = i.id) AND (c.rate_category = 'reverse_charge_sale'::text)))) AS reverse_charge_sale,
    i.outlay_amount,
    i.operation_date,
    i.correction_cause,
    i.received_on
   FROM ((((((erp.invoices i
     JOIN erp.fiscal_years fy ON ((fy.id = i.fiscal_year_id)))
     JOIN erp.business_partners bp ON ((bp.id = i.partner_id)))
     LEFT JOIN erp.gl_accounts g ON ((g.id = bp.gl_account_id)))
     JOIN erp.journal_entries je ON ((je.id = i.entry_id)))
     LEFT JOIN erp.invoices ci ON ((ci.id = i.corrected_invoice_id)))
     LEFT JOIN erp.contracts k ON ((k.id = i.contract_id)));
revoke all on erp.v_invoices from anon, public;
grant select on erp.v_invoices to authenticated;

-- ---------- 2. Lo que queda de cada trimestre a favor ----------
-- Ley 37/1992, art. 99.Cinco, y Ley 20/1991, art. 33.5: cuatro años desde la presentación. El ERP no sabe cuándo se presentó: cuenta
-- desde el trimestre, así que un exceso se usa hasta el mismo trimestre de cuatro años después. Se gasta primero lo más antiguo.
create or replace function erp.tax_carry_items(p_company uuid, p_tax_type text, p_year int, p_quarter int)
returns table (year int, quarter int, amount numeric, pending numeric, expires_on date, expired boolean)
language plpgsql stable set search_path = erp, public set jit = off as $$
declare
  s record; v_left numeric; v_use numeric; i int; v_pass int; n int := 0;
  v_y int[] := '{}'; v_q int[] := '{}'; v_a numeric[] := '{}'; v_p numeric[] := '{}';
begin
  for s in select t.year::int as y, t.quarter::int as q, t.carry_applied, t.final_result, t.outcome from erp.tax_settlements t
           where t.company_id = p_company and t.tax_type = p_tax_type and t.status = 'posted' and (t.year, t.quarter) < (p_year, p_quarter)
           order by t.year, t.quarter loop
    v_left := s.carry_applied;
    for v_pass in 0..1 loop   -- lo registrado antes de la 0161 pudo usar cuotas caducadas: solo si no queda otra cosa
      for i in 1..n loop
        if v_left > 0 and v_p[i] > 0 and ((s.y * 4 + s.q) - (v_y[i] * 4 + v_q[i]) > 16) = (v_pass = 1) then
          v_use := least(v_left, v_p[i]); v_p[i] := v_p[i] - v_use; v_left := v_left - v_use;
        end if;
      end loop;
    end loop;
    if s.outcome = 'carry_forward' then
      n := n + 1; v_y[n] := s.y; v_q[n] := s.q; v_a[n] := -s.final_result; v_p[n] := -s.final_result;
    end if;
  end loop;
  return query select v_y[k], v_q[k], v_a[k], v_p[k],
      -- el último día de plazo: el 20, y en el cuarto trimestre el 30 (303) o el 31 (420)
      (erp.quarter_end(v_y[k], v_q[k]) + case when v_q[k] < 4 then 20 when p_tax_type = 'VAT' then 30 else 31 end + interval '4 years')::date,
      (p_year * 4 + p_quarter) - (v_y[k] * 4 + v_q[k]) > 16
    from generate_series(1, n) k where v_p[k] > 0 order by k;
end $$;
comment on function erp.tax_carry_items(uuid, text, int, int) is 'Tax credit of each earlier quarter still unused, oldest first, and whether its four years are over (ADR 0137)';
revoke all on function erp.tax_carry_items(uuid, text, int, int) from public, anon;
grant execute on function erp.tax_carry_items(uuid, text, int, int) to authenticated;

-- ---------- 3. En qué trimestre baja lo deducido una rectificativa recibida ----------
-- Ley 37/1992, art. 114.Dos.2.º, y Ley 20/1991, art. 44.Dos.2.º. 'reception': el trimestre en que llega. 'origin': aquel en que se dedujo,
-- sin recargo (concurso de la propia empresa). 'amend': declaración rectificativa de aquel, con recargo e intereses. Avisa; no mueve nada.
create or replace function erp.credit_memo_period(p_company uuid, p_cause text, p_received date, p_posting date, p_corrected uuid default null)
returns jsonb language sql stable set search_path = erp, public as $$
  select jsonb_build_object('rule', r.rule, 'due_year', extract(year from d.due)::int, 'due_quarter', extract(quarter from d.due)::int,
    'posting_year', extract(year from p_posting)::int, 'posting_quarter', extract(quarter from p_posting)::int,
    'ok', date_trunc('quarter', d.due) = date_trunc('quarter', p_posting),
    'settled', exists (select 1 from erp.tax_settlements s where s.company_id = p_company and s.tax_type = erp.company_tax_type(p_company) and s.status = 'posted' and d.due <= s.period_end))
  from (select case when p_cause in ('return_discount', 'bad_debt', 'law_error') then 'reception' when p_cause = 'insolvency' then 'origin' when p_cause = 'other' then 'amend' end as rule) r
  cross join lateral (select case when r.rule = 'reception' then p_received
                                  else (select i.posting_date from erp.invoices i where i.id = p_corrected and i.company_id = p_company) end as due) d
  where erp.can_read(p_company) and r.rule is not null;
$$;
comment on function erp.credit_memo_period(uuid, text, date, date, uuid) is 'Tax period in which a received credit memo lowers the deducted tax, against the one it is posted in (ADR 0137)';
revoke all on function erp.credit_memo_period(uuid, text, date, date, uuid) from public, anon;
grant execute on function erp.credit_memo_period(uuid, text, date, date, uuid) to authenticated;

-- ---------- 4. Las funciones que cambian ----------
CREATE OR REPLACE FUNCTION erp.tax_settlement_calc(p_company uuid, p_tax_type text, p_year integer, p_quarter integer, p_refund boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_start    date := erp.quarter_start(p_year, p_quarter);
  v_end      date := erp.quarter_end(p_year, p_quarter);
  v_set      erp.tax_settlement_setup;
  v_out      numeric;
  v_in       numeric;
  v_reg_out  numeric;
  v_reg_in   numeric;
  v_carry    numeric;
  v_expired  numeric;   -- 0161: lo que pasa de cuatro años
  v_items    jsonb;
  v_form     text := case p_tax_type when 'VAT' then '303' else '420' end;
  v_applied  numeric := 0;
  v_result   numeric;
  v_final    numeric;
  v_outcome  text;
  v_boxes    jsonb;
  v_lines    jsonb;
  v_done     erp.tax_settlements;
begin
  if p_quarter not between 1 and 4 then
    raise exception 'Invalid quarter: %', p_quarter;
  end if;
  select * into v_set from erp.tax_settlement_setup where company_id = p_company and tax_type = p_tax_type;
  if not found then
    raise exception '% is not set up for this company (Taxes tab)', p_tax_type;
  end if;
  select * into v_done from erp.tax_settlements
  where company_id = p_company and tax_type = p_tax_type and year = p_year and quarter = p_quarter and status = 'posted';

  -- 1) Movimiento del trimestre en las cuentas de impuesto (lo que dice la CONTABILIDAD)
  -- v0.55.0 (0082): la lista de cuentas de impuesto, en erp.tax_accounts (la usa también el tablero de Impuestos)
  with acc as (
    select a.id, a.side from erp.tax_accounts(p_company, p_tax_type) a
  ), mov as (
    select acc.id, acc.side, g.account_no, g.name,
           coalesce(sum(l.debit - l.credit), 0) as balance   -- saldo deudor (+) / acreedor (−) del trimestre
    from acc
    join erp.gl_accounts g on g.id = acc.id
    left join erp.journal_lines l on l.gl_account_id = acc.id
      and exists (select 1 from erp.journal_entries e where e.id = l.entry_id and e.status = 'posted'
                  and e.posting_date between v_start and v_end and not erp.is_settlement_entry(e.id))
    group by acc.id, acc.side, g.account_no, g.name
  )
  select coalesce(sum(-balance) filter (where side = 'output'), 0),
         coalesce(sum(balance)  filter (where side = 'input'), 0),
         coalesce(jsonb_agg(jsonb_build_object('account_no', account_no, 'account_name', name,
                    -- se salda: un saldo deudor se cierra al Haber y uno acreedor al Debe
                    'debit', case when balance < 0 then -balance else 0 end,
                    'credit', case when balance > 0 then balance else 0 end) order by account_no)
                  filter (where balance <> 0), '[]'::jsonb)
    into v_out, v_in, v_lines
  from mov;

  -- 2) Casillas del borrador por tipo, desde el LIBRO REGISTRO de facturas
  select coalesce(jsonb_agg(jsonb_build_object('side', b.side, 'kind', b.kind, 'tax_code', b.tax_code, 'rate_pct', b.rate_pct,
                    'tax_base', b.base, 'tax_amount', b.amount) order by b.side desc, b.kind desc, b.rate_pct desc), '[]'::jsonb),
         coalesce(sum(b.amount) filter (where b.side = 'output'), 0),
         coalesce(sum(b.amount) filter (where b.side = 'input'), 0)
    into v_boxes, v_reg_out, v_reg_in
  from (
    select x.side, x.kind, x.tax_code, x.rate_pct, sum(x.base) as base, sum(x.amount) as amount
    from (
      -- cuota de cada factura: emitidas → devengada · recibidas → deducible (si lo es)
      --   (en compras, solo la parte deducible: prorrata; lo no deducible del recargo de equivalencia no cuenta)
      select case r.invoice_type when 'sale' then 'output' else 'input' end as side, 'tax' as kind,
             r.tax_code, r.rate_pct, r.tax_base as base,
             case r.invoice_type when 'sale' then r.tax_amount else r.deductible_amount end as amount
      from erp.v_invoice_register r
      where r.company_id = p_company and r.tax_type = p_tax_type and r.posting_date between v_start and v_end
        and (r.invoice_type = 'sale' or r.deductible_amount <> 0 or r.tax_amount = 0)
      union all
      -- inversión del sujeto pasivo y adquisiciones intracomunitarias: la empresa también DEVENGA la cuota
      select 'output', 'reverse_charge', r.tax_code, r.rate_pct, r.tax_base, r.tax_amount
      from erp.v_invoice_register r
      where r.company_id = p_company and r.tax_type = p_tax_type and r.posting_date between v_start and v_end
        and r.invoice_type = 'purchase' and r.rate_category in ('reverse_charge', 'intra_eu_acquisition')
      union all
      -- recargo de equivalencia repercutido a clientes minoristas
      select 'output', 'surcharge', r.tax_code, c.equivalence_surcharge_pct, r.tax_base, r.surcharge_amount
      from erp.v_invoice_register r
      join erp.tax_codes c on c.code = r.tax_code
      where r.company_id = p_company and r.tax_type = p_tax_type and r.posting_date between v_start and v_end
        and r.invoice_type = 'sale' and r.surcharge_amount <> 0
      union all
      -- regularización anual de la prorrata (4T): ajuste del IVA deducido al porcentaje definitivo
      select 'input', 'pro_rata', null, pr.definitive_pct, null, pr.regularization_amount
      from erp.pro_rata pr
      join erp.journal_entries je on je.id = pr.entry_id
      where pr.company_id = p_company and pr.tax_type = p_tax_type and je.posting_date between v_start and v_end
    ) x
    group by 1, 2, 3, 4
  ) b;

  -- 3) Cuotas a compensar de periodos anteriores
  -- 0161: solo las de los últimos cuatro años; las demás se enseñan aparte y siguen en la 4700
  select coalesce(sum(i.pending) filter (where not i.expired), 0), coalesce(sum(i.pending) filter (where i.expired), 0),
         coalesce(jsonb_agg(to_jsonb(i) order by i.year, i.quarter), '[]'::jsonb)
    into v_carry, v_expired, v_items
  from erp.tax_carry_items(p_company, p_tax_type, p_year, p_quarter) i;

  v_result := v_out - v_in;
  if v_result > 0 and v_carry > 0 then
    v_applied := least(v_result, v_carry);
  end if;
  v_final := v_result - v_applied;
  v_outcome := case when v_final > 0 then 'payable'
                    when v_final = 0 then 'zero'
                    else 'carry_forward' end;
  -- 0161: la devolución es del saldo a favor a 31 de diciembre (Ley 37/1992, art. 115.Uno; Ley 20/1991, art. 45.Uno), no del trimestre
  if p_quarter = 4 and p_refund and v_result - v_carry < 0 then
    v_applied := v_carry; v_final := v_result - v_carry; v_outcome := 'refund';
  end if;
  if v_done.id is not null then   -- 0161: lo registrado manda
    v_applied := v_done.carry_applied; v_final := v_done.final_result; v_outcome := v_done.outcome; v_carry := greatest(v_carry, v_applied);
  end if;

  -- 4) Líneas de compensación y resultado
  -- 0161: al pedir la devolución, la 4700 solo se mueve por lo del trimestre: el saldo anterior ya está en ella
  if v_outcome = 'refund' and v_result <> 0 then
    v_lines := v_lines || jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = v_set.receivable_account_id),
      'account_name', (select name from erp.gl_accounts where id = v_set.receivable_account_id), 'debit', greatest(-v_result, 0), 'credit', greatest(v_result, 0));
  end if;
  if v_applied > 0 and v_outcome <> 'refund' then
    v_lines := v_lines || jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = v_set.receivable_account_id),
      'account_name', (select name from erp.gl_accounts where id = v_set.receivable_account_id), 'debit', 0, 'credit', v_applied);
  end if;
  if v_final > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = v_set.payable_account_id),
      'account_name', (select name from erp.gl_accounts where id = v_set.payable_account_id), 'debit', 0, 'credit', v_final);
  elsif v_final < 0 and v_outcome <> 'refund' then
    v_lines := v_lines || jsonb_build_object('account_no', (select account_no from erp.gl_accounts where id = v_set.receivable_account_id),
      'account_name', (select name from erp.gl_accounts where id = v_set.receivable_account_id), 'debit', -v_final, 'credit', 0);
  end if;

  return jsonb_build_object(
    'tax_type', p_tax_type, 'year', p_year, 'quarter', p_quarter,
    'form', v_form,
    'period_start', v_start, 'period_end', v_end,
    'boxes', v_boxes,
    'output_tax', v_out, 'input_tax', v_in,
    'register_output', v_reg_out, 'register_input', v_reg_in,
    -- Cuadre auditor: el libro registro debe coincidir con la contabilidad
    'difference', (v_out - v_in) - (v_reg_out - v_reg_in),
    -- 0102 · AF-46: cada lado por separado (dos desvíos opuestos dejan el neto a cero y no se verían)
    'difference_output', v_out - v_reg_out, 'difference_input', v_in - v_reg_in,
    'result', v_result, 'carry_available', v_carry, 'carry_applied', v_applied,
    'final_result', v_final, 'outcome', v_outcome,
    'can_refund', p_quarter = 4 and v_result - v_carry < 0, 'refundable', case when p_quarter = 4 then greatest(v_carry - v_result, 0) else 0 end,
    'carry_expired', v_expired, 'carry_items', v_items,   -- 0161
    'lines', v_lines,
    'settled', v_done.id is not null, 'settlement_id', v_done.id);
end $function$
;

CREATE OR REPLACE FUNCTION erp.post_tax_settlement(p_company uuid, p_tax_type text, p_year integer, p_quarter integer, p_refund boolean DEFAULT false, p_accept_difference boolean DEFAULT false)
 RETURNS TABLE(settlement_id uuid, entry_no integer, final_result numeric, outcome text)
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  c         jsonb;
  v_fy      erp.fiscal_years;
  v_entry   uuid;
  v_no      int;
  v_id      uuid;
begin
  if not erp.can_write(p_company) then
    raise exception 'No permission to post tax settlements in this company';
  end if;
  perform pg_advisory_xact_lock(hashtext('settlement/' || p_company || '/' || p_tax_type));

  if exists (select 1 from erp.tax_settlements s where s.company_id = p_company and s.tax_type = p_tax_type
             and s.status = 'posted' and (s.year, s.quarter) >= (p_year, p_quarter)) then
    raise exception 'Quarter %T % (or a later one) is already settled', p_quarter, p_year;
  end if;

  c := erp.tax_settlement_calc(p_company, p_tax_type, p_year, p_quarter, p_refund);
  -- Control auditor: lo que se declara (libro registro) debe coincidir con la contabilidad (472/477).
  -- Si no coincide, hay que aceptarlo expresamente y la diferencia queda guardada en la liquidación.
  if (c->>'difference')::numeric <> 0 and not p_accept_difference then
    raise exception 'The invoice register and the tax accounts differ by %: review manual entries on 472/477 before settling',
      c->>'difference';
  end if;
  -- 0161: dos desvíos opuestos dejan el neto a cero. También se aceptan a propósito
  if ((c->>'difference_output')::numeric <> 0 or (c->>'difference_input')::numeric <> 0) and not p_accept_difference then
    raise exception 'The invoice register and the tax accounts differ on each side, output % and input %: review manual entries on 472/477 before settling',
      c->>'difference_output', c->>'difference_input';
  end if;

  perform set_config('erp.tax_settlement_engine', 'on', true);

  if jsonb_array_length(c->'lines') > 0 then
    select * into v_fy from erp.fiscal_years
    where company_id = p_company and (c->>'period_end')::date between starting_date and ending_date;
    if v_fy.id is null then
      raise exception 'No fiscal year for %', c->>'period_end';
    end if;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (p_company, v_fy.id, (c->>'period_end')::date,
            'Liquidación ' || case p_tax_type when 'VAT' then 'IVA' else 'IGIC' end || ' ' || p_quarter || 'T ' || p_year
              || ' (modelo ' || (c->>'form') || ')',
            (c->>'form') || '-' || p_year || '-' || p_quarter || 'T')
    returning id into v_entry;

    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
    select v_entry, p_company, x.ord, g.id, (x.l->>'debit')::numeric, (x.l->>'credit')::numeric
    from jsonb_array_elements(c->'lines') with ordinality as x(l, ord)
    join erp.gl_accounts g on g.company_id = p_company and g.account_no = x.l->>'account_no';

    v_no := erp.post_entry(v_entry);
  end if;

  insert into erp.tax_settlements (company_id, tax_type, year, quarter, period_start, period_end, output_tax, input_tax,
                                   carry_applied, final_result, register_difference, outcome, entry_id,
                                   difference_output, difference_input)   -- 0161
  values (p_company, p_tax_type, p_year, p_quarter, (c->>'period_start')::date, (c->>'period_end')::date,
          (c->>'output_tax')::numeric, (c->>'input_tax')::numeric, (c->>'carry_applied')::numeric,
          (c->>'final_result')::numeric, (c->>'difference')::numeric, c->>'outcome', v_entry,
          (c->>'difference_output')::numeric, (c->>'difference_input')::numeric)
  returning id into v_id;

  perform set_config('erp.tax_settlement_engine', 'off', true);
  return query select v_id, v_no, (c->>'final_result')::numeric, c->>'outcome';
end $function$
;

CREATE OR REPLACE FUNCTION erp.tax_form_boxes(p_company uuid, p_year integer, p_quarter integer DEFAULT NULL::integer)
 RETURNS TABLE(sort integer, form text, section text, box text, concept text, concept_en text, kind text, amount numeric)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
#variable_conflict use_column
declare
  v_type text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  v_from date; v_to date; v_form text; v_annual boolean := p_quarter is null;
  v_n int := 0;
  r record; v_slot int; v_dev numeric; v_ded numeric; v_res numeric; v_carry numeric; v_applied numeric; v_set erp.tax_settlements; v_unused numeric;
  v_x numeric; v_y numeric; v_l jsonb; v_out jsonb := '[]';
begin
  if v_type is null then return; end if;
  if p_quarter is not null and p_quarter not between 1 and 4 then raise exception 'Invalid quarter: %', p_quarter; end if;
  v_from := erp.quarter_start(p_year, coalesce(p_quarter, 1));
  v_to := erp.quarter_end(p_year, coalesce(p_quarter, 4));
  v_form := case when v_type = 'VAT' then case when v_annual then '390' else '303' end else case when v_annual then '425' else '420' end end;
  -- las líneas clasificadas, una vez (las sumas de cada casilla se hacen sobre ellas)
  v_l := coalesce((select jsonb_agg(to_jsonb(x)) from erp.tax_form_lines(p_company, v_type, v_from, v_to) x), '[]');

  if v_form in ('303', '390') then
    -- ===================== IVA devengado =====================
    for r in select * from (values
        (0::numeric,  '150', '151', '152', '700', '701'),
        (4::numeric,  '01',  '02',  '03',  '01',  '02'),
        (10::numeric, '04',  '05',  '06',  '03',  '04'),
        (21::numeric, '07',  '08',  '09',  '05',  '06')) as x(rate, b303, t303, q303, b390, q390) loop
      select coalesce(sum(l.base), 0), coalesce(sum(l.quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as l(kind text, rate numeric, base numeric, quota numeric) where l.kind = 'out_rate' and l.rate = r.rate;
      if r.rate = 0 and v_x = 0 then continue; end if;
      v_n := v_n + 1;
      if v_form = '303' then
        v_out := v_out || jsonb_build_array(erp.tf_row(v_n * 10, 'devengado', r.b303, 'Régimen general al ' || erp.pct_text(r.rate, 'es') || ' %: base imponible', 'General regime at ' || erp.pct_text(r.rate, 'en') || ' %: tax base', 'base', v_x), erp.tf_row(v_n * 10 + 1, 'devengado', r.t303, 'Tipo', 'Rate', 'rate', r.rate), erp.tf_row(v_n * 10 + 2, 'devengado', r.q303, 'Cuota', 'Tax', 'quota', v_y));
      else
        v_out := v_out || jsonb_build_array(erp.tf_row(v_n * 10, 'devengado', r.b390, 'Régimen ordinario al ' || erp.pct_text(r.rate, 'es') || ' %: base imponible', 'Ordinary regime at ' || erp.pct_text(r.rate, 'en') || ' %: tax base', 'base', v_x), erp.tf_row(v_n * 10 + 2, 'devengado', r.q390, 'Cuota', 'Tax', 'quota', v_y));
      end if;
    end loop;
    -- adquisiciones intracomunitarias e inversión del sujeto pasivo
    if v_form = '303' then
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind in ('out_aib_goods', 'out_aib_serv');
      v_out := v_out || jsonb_build_array(erp.tf_row(100, 'devengado', '10', 'Adquisiciones intracomunitarias de bienes y servicios: base', 'Intra-EU acquisitions of goods and services: base', 'base', v_x), erp.tf_row(101, 'devengado', '11', 'Adquisiciones intracomunitarias: cuota', 'Intra-EU acquisitions: tax', 'quota', v_y));
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_isp';
      v_out := v_out || jsonb_build_array(erp.tf_row(102, 'devengado', '12', 'Otras operaciones con inversión del sujeto pasivo: base', 'Other reverse-charge operations: base', 'base', v_x), erp.tf_row(103, 'devengado', '13', 'Inversión del sujeto pasivo: cuota', 'Reverse charge: tax', 'quota', v_y));
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_mod';
      v_out := v_out || jsonb_build_array(erp.tf_row(104, 'devengado', '14', 'Modificación de bases y cuotas (rectificativas): base', 'Modified bases and taxes (credit memos): base', 'base', v_x), erp.tf_row(105, 'devengado', '15', 'Modificación de bases y cuotas: cuota', 'Modified bases and taxes: tax', 'quota', v_y));
    else
      for r in select * from (values (4::numeric, '21', '22', '545', '546'), (10::numeric, '23', '24', '547', '548'), (21::numeric, '25', '26', '551', '552'))
                              as x(rate, bg, qg, bs, qs) loop
        select coalesce(sum(base) filter (where kind = 'out_aib_goods'), 0), coalesce(sum(quota) filter (where kind = 'out_aib_goods'), 0)
          into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where rate = r.rate;
        if v_x <> 0 or v_y <> 0 then
          v_out := v_out || jsonb_build_array(erp.tf_row(110 + r.rate::int, 'devengado', r.bg, 'Adquisiciones intracomunitarias de bienes al ' || erp.pct_text(r.rate, 'es') || ' %: base', 'Intra-EU acquisitions of goods at ' || erp.pct_text(r.rate, 'en') || ' %: base', 'base', v_x), erp.tf_row(110 + r.rate::int, 'devengado', r.qg, 'Cuota', 'Tax', 'quota', v_y));
        end if;
        select coalesce(sum(base) filter (where kind = 'out_aib_serv'), 0), coalesce(sum(quota) filter (where kind = 'out_aib_serv'), 0)
          into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where rate = r.rate;
        if v_x <> 0 or v_y <> 0 then
          v_out := v_out || jsonb_build_array(erp.tf_row(140 + r.rate::int, 'devengado', r.bs, 'Adquisiciones intracomunitarias de servicios al ' || erp.pct_text(r.rate, 'es') || ' %: base', 'Intra-EU acquisitions of services at ' || erp.pct_text(r.rate, 'en') || ' %: base', 'base', v_x), erp.tf_row(140 + r.rate::int, 'devengado', r.qs, 'Cuota', 'Tax', 'quota', v_y));
        end if;
      end loop;
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_isp';
      v_out := v_out || jsonb_build_array(erp.tf_row(170, 'devengado', '27', 'Otros supuestos de inversión del sujeto pasivo: base', 'Other reverse-charge cases: base', 'base', v_x), erp.tf_row(171, 'devengado', '28', 'Cuota', 'Tax', 'quota', v_y));
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_mod';
      v_out := v_out || jsonb_build_array(erp.tf_row(172, 'devengado', '29', 'Modificación de bases y cuotas: base', 'Modified bases and taxes: base', 'base', v_x), erp.tf_row(173, 'devengado', '30', 'Cuota', 'Tax', 'quota', v_y));
    end if;
    -- recargo de equivalencia
    for r in select * from (values (0.5::numeric, '168', '170', '35', '36'), (1.4::numeric, '19', '21', '599', '600'),
                                   (5.2::numeric, '22', '24', '601', '602'), (1.75::numeric, '156', '158', '41', '42')) as x(rate, b303, q303, b390, q390) loop
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_re' and rate = r.rate;
      if v_x = 0 and v_y = 0 then continue; end if;
      v_out := v_out || jsonb_build_array(erp.tf_row(200 + (r.rate * 10)::int, 'devengado', case v_form when '303' then r.b303 else r.b390 end,
                                 'Recargo de equivalencia al ' || erp.pct_text(r.rate, 'es') || ' %: base', 'Equivalence surcharge at ' || erp.pct_text(r.rate, 'en') || ' %: base', 'base', v_x), erp.tf_row(201 + (r.rate * 10)::int, 'devengado', case v_form when '303' then r.q303 else r.q390 end, 'Cuota', 'Tax', 'quota', v_y));
    end loop;
    select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_re_mod';
    if v_x <> 0 or v_y <> 0 then
      v_out := v_out || jsonb_build_array(erp.tf_row(290, 'devengado', case v_form when '303' then '25' else '43' end, 'Modificación de recargo de equivalencia: base', 'Modified equivalence surcharge: base', 'base', v_x), erp.tf_row(291, 'devengado', case v_form when '303' then '26' else '44' end, 'Cuota', 'Tax', 'quota', v_y));
    end if;
    select coalesce(sum(quota), 0) into v_dev from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind in ('out_rate', 'out_mod', 'out_aib_goods', 'out_aib_serv', 'out_isp', 'out_re', 'out_re_mod');
    v_out := v_out || jsonb_build_array(erp.tf_row(299, 'devengado', case v_form when '303' then '27' else '47' end, 'Total cuota devengada', 'Total output tax', 'amount', v_dev));

    -- ===================== IVA deducible =====================
    if v_form = '303' then
      for r in select * from (values (300, 'in_cur', '28', '29', 'Operaciones interiores corrientes', 'Domestic current purchases'),
                                     (302, 'in_inv', '30', '31', 'Operaciones interiores con bienes de inversión', 'Domestic capital goods'),
                                     (304, 'imp_cur', '32', '33', 'Importaciones de bienes corrientes', 'Imports of current goods'),
                                     (306, 'imp_inv', '34', '35', 'Importaciones de bienes de inversión', 'Imports of capital goods'),
                                     (308, 'aib_cur', '36', '37', 'Adquisiciones intracomunitarias de bienes y servicios corrientes', 'Intra-EU acquisitions of current goods and services'),
                                     (310, 'in_aib_inv', '38', '39', 'Adquisiciones intracomunitarias de bienes de inversión', 'Intra-EU acquisitions of capital goods'),
                                     (312, 'in_mod', '40', '41', 'Rectificación de deducciones', 'Corrected deductions')) as x(s, k, b, q, c, ce) loop
        select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric)
        where kind = r.k or (r.k = 'aib_cur' and kind in ('in_aib_cur', 'in_aib_serv'));
        v_out := v_out || jsonb_build_array(erp.tf_row(r.s, 'deducible', r.b, r.c || ': base', r.ce || ': base', 'base', v_x), erp.tf_row(r.s + 1, 'deducible', r.q, r.c || ': cuota deducible', r.ce || ': deductible tax', 'quota', v_y));
      end loop;
      select coalesce(sum(quota), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'pro_rata';
      v_out := v_out || jsonb_build_array(erp.tf_row(344, 'deducible', '44', 'Regularización por la prorrata definitiva', 'Final pro rata adjustment', 'quota', v_x));
    else
      -- 390: por tipo (como el impreso) y los totales
      for r in select * from (values
          ('in_cur',      4::numeric, '190', '191'), ('in_cur', 10, '603', '604'), ('in_cur', 21, '605', '606'),
          ('in_inv',      4, '196', '197'), ('in_inv', 10, '611', '612'), ('in_inv', 21, '613', '614'),
          ('in_aib_cur',  4, '214', '215'), ('in_aib_cur', 10, '627', '628'), ('in_aib_cur', 21, '629', '630'),
          ('in_aib_inv',  4, '220', '221'), ('in_aib_inv', 10, '631', '632'), ('in_aib_inv', 21, '633', '634'),
          ('in_aib_serv', 4, '587', '588'), ('in_aib_serv', 10, '635', '636'), ('in_aib_serv', 21, '637', '638')) as x(k, rate, b, q) loop
        select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = r.k and rate = r.rate;
        if v_x = 0 and v_y = 0 then continue; end if;
        v_out := v_out || jsonb_build_array(erp.tf_row(300 + v_n, 'deducible', r.b, (select case r.k when 'in_cur' then 'Interiores corrientes' when 'in_inv' then 'Interiores, bienes de inversión'
            when 'in_aib_cur' then 'Adquisiciones intracomunitarias de bienes corrientes' when 'in_aib_inv' then 'Adquisiciones intracomunitarias de bienes de inversión'
            else 'Adquisiciones intracomunitarias de servicios' end) || ' al ' || erp.pct_text(r.rate, 'es') || ' %: base',
            (select case r.k when 'in_cur' then 'Domestic current' when 'in_inv' then 'Domestic capital goods' when 'in_aib_cur' then 'Intra-EU current goods'
            when 'in_aib_inv' then 'Intra-EU capital goods' else 'Intra-EU services' end) || ' at ' || erp.pct_text(r.rate, 'en') || ' %: base', 'base', v_x), erp.tf_row(301 + v_n, 'deducible', r.q, 'Cuota deducible', 'Deductible tax', 'quota', v_y));
        v_n := v_n + 2;
      end loop;
      for r in select * from (values (360, 'in_cur', '48', '49', 'Total operaciones interiores corrientes', 'Total domestic current purchases'),
                                     (362, 'in_inv', '50', '51', 'Total operaciones interiores con bienes de inversión', 'Total domestic capital goods'),
                                     (364, 'in_aib_cur', '56', '57', 'Total adquisiciones intracomunitarias de bienes corrientes', 'Total intra-EU current goods'),
                                     (366, 'in_aib_inv', '58', '59', 'Total adquisiciones intracomunitarias de bienes de inversión', 'Total intra-EU capital goods'),
                                     (368, 'in_aib_serv', '597', '598', 'Total adquisiciones intracomunitarias de servicios', 'Total intra-EU services'),
                                     (370, 'in_mod', '639', '62', 'Rectificación de deducciones', 'Corrected deductions')) as x(s, k, b, q, c, ce) loop
        select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = r.k;
        v_out := v_out || jsonb_build_array(erp.tf_row(r.s, 'deducible', r.b, r.c || ': base', r.ce || ': base', 'base', v_x), erp.tf_row(r.s + 1, 'deducible', r.q, 'Cuota deducible', 'Deductible tax', 'quota', v_y));
      end loop;
      select coalesce(sum(quota), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'pro_rata';
      v_out := v_out || jsonb_build_array(erp.tf_row(380, 'deducible', '522', 'Regularización por la prorrata definitiva', 'Final pro rata adjustment', 'quota', v_x));
    end if;
    select coalesce(sum(quota), 0) into v_ded from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind like 'in\_%' or kind = 'pro_rata';
    v_res := v_dev - v_ded;
    v_out := v_out || jsonb_build_array(erp.tf_row(399, 'deducible', case v_form when '303' then '45' else '64' end, 'Total a deducir', 'Total deductible', 'amount', v_ded), erp.tf_row(400, 'resultado', case v_form when '303' then '46' else '65' end, 'Resultado del régimen general', 'General regime result', 'amount', v_res));
  else
    -- ===================== IGIC (420 / 425) =====================
    v_slot := 0;
    for r in select l.rate, sum(l.base) as b, sum(l.quota) as q from jsonb_to_recordset(v_l) as l(kind text, rate numeric, base numeric, quota numeric) where l.kind = 'out_rate' group by l.rate order by l.rate loop
      v_slot := v_slot + 1;
      v_out := v_out || jsonb_build_array(erp.tf_row(v_slot * 10, 'devengado', case when v_slot <= 6 then lpad((v_slot * 3 - 2)::text, 2, '0') else '—' end, 'Régimen general al ' || erp.pct_text(r.rate, 'es') || ' %: base imponible', 'General regime at ' || erp.pct_text(r.rate, 'en') || ' %: tax base', 'base', r.b), erp.tf_row(v_slot * 10 + 1, 'devengado', case when v_slot <= 6 then lpad((v_slot * 3 - 1)::text, 2, '0') else '—' end, 'Tipo', 'Rate', 'rate', r.rate), erp.tf_row(v_slot * 10 + 2, 'devengado', case when v_slot <= 6 then lpad((v_slot * 3)::text, 2, '0') else '—' end, 'Cuota', 'Tax', 'quota', r.q));
    end loop;
    if v_annual then
      select coalesce(sum(base), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_rate';
      v_out := v_out || jsonb_build_array(erp.tf_row(95, 'devengado', '74', 'Total bases imponibles del régimen general', 'Total general regime tax bases', 'base', v_x));
    end if;
    select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind in ('out_isp', 'out_aib_goods', 'out_aib_serv');
    v_out := v_out || jsonb_build_array(erp.tf_row(100, 'devengado', case when v_annual then '75' else '19' end, 'Adquisiciones con inversión del sujeto pasivo: base', 'Reverse-charge acquisitions: base', 'base', v_x), erp.tf_row(101, 'devengado', case when v_annual then '76' else '20' end, 'Cuota', 'Tax', 'quota', v_y));
    select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'out_mod';
    v_out := v_out || jsonb_build_array(erp.tf_row(102, 'devengado', case when v_annual then '70' else '21' end, 'Modificación de bases y cuotas (rectificativas): base', 'Modified bases and taxes (credit memos): base', 'base', v_x), erp.tf_row(103, 'devengado', case when v_annual then '71' else '22' end, 'Cuota', 'Tax', 'quota', v_y));
    select coalesce(sum(quota), 0) into v_dev from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind in ('out_rate', 'out_mod', 'out_isp', 'out_aib_goods', 'out_aib_serv');
    v_out := v_out || jsonb_build_array(erp.tf_row(199, 'devengado', case when v_annual then '79' else '25' end, 'Total cuotas devengadas', 'Total output tax', 'amount', v_dev));
    for r in select * from (values (300, array['in_cur', 'in_aib_cur', 'in_aib_serv'], '26', '27', '80', '81', 'Adquisiciones interiores de bienes y servicios corrientes', 'Domestic current purchases'),
                                   (302, array['in_inv', 'in_aib_inv'], '28', '29', '82', '83', 'Adquisiciones interiores de bienes de inversión', 'Domestic capital goods'),
                                   (304, array['imp_cur'], '30', '31', '84', '85', 'Importaciones de bienes corrientes', 'Imports of current goods'),
                                   (306, array['imp_inv'], '32', '33', '86', '87', 'Importaciones de bienes de inversión', 'Imports of capital goods'),
                                   (308, array['in_mod'], '34', '35', '88', '89', 'Rectificación de deducciones', 'Corrected deductions')) as x(s, ks, b, q, ba, qa, c, ce) loop
      select coalesce(sum(base), 0), coalesce(sum(quota), 0) into v_x, v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = any (r.ks);
      v_out := v_out || jsonb_build_array(erp.tf_row(r.s, 'deducible', case when v_annual then r.ba else r.b end, r.c || ': base', r.ce || ': base', 'base', v_x), erp.tf_row(r.s + 1, 'deducible', case when v_annual then r.qa else r.q end, r.c || ': cuota deducible', r.ce || ': deductible tax', 'quota', v_y));
    end loop;
    select coalesce(sum(quota), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'pro_rata';
    v_out := v_out || jsonb_build_array(erp.tf_row(344, 'deducible', case when v_annual then '93' else '39' end, 'Regularización por la prorrata definitiva', 'Final pro rata adjustment', 'quota', v_x));
    select coalesce(sum(quota), 0) into v_ded from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind like 'in\_%' or kind = 'pro_rata';
    v_res := v_dev - v_ded;
    v_out := v_out || jsonb_build_array(erp.tf_row(399, 'deducible', case when v_annual then '94' else '40' end, 'Total cuotas deducibles', 'Total deductible tax', 'amount', v_ded), erp.tf_row(400, 'resultado', case when v_annual then '95' else '41' end, 'Diferencia (devengadas − deducibles)', 'Difference (output − deductible)', 'amount', v_res));
  end if;

  -- ===================== Resultado y compensación =====================
  -- cuotas a compensar de periodos anteriores, como la liquidación (0012)
  -- 0161: sin las que pasan de cuatro años
  select coalesce(sum(i.pending) filter (where not i.expired), 0) into v_carry from erp.tax_carry_items(p_company, v_type, p_year, coalesce(p_quarter, 1)) i;
  if not v_annual then
    select * into v_set from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type and s.year = p_year
      and s.quarter = p_quarter and s.status = 'posted';
    v_applied := case when v_set.id is not null then v_set.carry_applied else least(greatest(v_res, 0), v_carry) end;
    v_carry := greatest(v_carry, v_applied);
    if v_form = '303' then
      v_out := v_out || jsonb_build_array(erp.tf_row(410, 'resultado', '64', 'Suma de resultados', 'Sum of results', 'amount', v_res), erp.tf_row(411, 'resultado', '65', '% atribuible a la Administración del Estado', '% attributable to the State', 'pct', 100), erp.tf_row(412, 'resultado', '66', 'Atribuible a la Administración del Estado', 'Attributable to the State', 'amount', v_res), erp.tf_row(413, 'resultado', '110', 'Cuotas a compensar pendientes de periodos anteriores', 'Credit pending from previous periods', 'amount', v_carry), erp.tf_row(414, 'resultado', '78', 'Cuotas a compensar aplicadas en este periodo', 'Credit applied in this period', 'amount', v_applied), erp.tf_row(415, 'resultado', '87', 'Cuotas a compensar pendientes para periodos posteriores', 'Credit carried to later periods', 'amount', v_carry - v_applied), erp.tf_row(416, 'resultado', '69', 'Resultado', 'Result', 'amount', v_res - v_applied), erp.tf_row(417, 'resultado', '71', 'Resultado de la liquidación (a ingresar si es positivo; a compensar o devolver si es negativo)', 'Return result (payable if positive; to carry forward or refund if negative)', 'amount', v_res - v_applied));
    else
      v_out := v_out || jsonb_build_array(erp.tf_row(413, 'resultado', '43', 'Cuotas a compensar de periodos anteriores', 'Credit from previous periods', 'amount', v_carry), erp.tf_row(416, 'resultado', '45', 'Resultado de la autoliquidación (a ingresar si es positivo; a compensar o devolver si es negativo)', 'Return result (payable if positive; to carry forward or refund if negative)', 'amount', v_res - v_carry));   -- 0161: la 43 lleva todo lo pendiente, no solo lo aplicado
    end if;
    -- información adicional
    for r in select * from (values ('info_eu', '59', '—', 'Entregas intracomunitarias exentas', 'Exempt intra-EU supplies'),
                                   ('info_exp', '60', '46', 'Exportaciones y operaciones asimiladas', 'Exports and similar operations'),
                                   ('info_isp', '—', '—', 'Ventas con inversión del sujeto pasivo: las declara el cliente (casilla por comprobar)', 'Sales under the reverse charge: declared by the customer (box to be checked)'),   -- 0134
                                   ('info_ns', '120', '47', 'Operaciones no sujetas por reglas de localización', 'Not subject (place-of-supply rules)')) as x(k, b303, b420, c, ce) loop
      select coalesce(sum(base), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = r.k;
      if v_x = 0 or (v_form = '420' and r.b420 = '—' and r.k <> 'info_isp') then continue; end if;
      v_out := v_out || jsonb_build_array(erp.tf_row(500 + v_n, 'informacion', case v_form when '303' then r.b303 else r.b420 end, r.c, r.ce, 'base', v_x));
      v_n := v_n + 1;
    end loop;
  else
    -- resumen anual: compensación del ejercicio anterior, resultado y lo ya liquidado en los trimestres
    -- 0161 · 390: en la 85, solo lo aplicado en el año; en la 662, lo que generó un trimestre anterior al último y nadie usó
    select coalesce(sum(i.pending) filter (where i.year = p_year and i.quarter < 4), 0) into v_unused from erp.tax_carry_items(p_company, v_type, p_year + 1, 1) i;
    if v_form = '390' then
      select coalesce(sum(a.pending - coalesce(b.pending, 0)), 0) into v_carry
      from erp.tax_carry_items(p_company, v_type, p_year, 1) a left join erp.tax_carry_items(p_company, v_type, p_year + 1, 1) b on b.year = a.year and b.quarter = a.quarter;
    end if;
    v_out := v_out || jsonb_build_array(erp.tf_row(410, 'resultado', case v_form when '390' then '84' else '113' end, 'Suma de resultados', 'Sum of results', 'amount', v_res), erp.tf_row(411, 'resultado', case v_form when '390' then '85' else '114' end, 'Compensación de cuotas del ejercicio anterior', 'Credit from the previous year', 'amount', v_carry), erp.tf_row(412, 'resultado', case v_form when '390' then '86' else '115' end, 'Resultado de la liquidación anual', 'Annual return result', 'amount', v_res - v_carry));
    select coalesce(sum(s.final_result) filter (where s.outcome = 'payable'), 0),
           coalesce(-sum(s.final_result) filter (where s.quarter = 4 and s.outcome = 'carry_forward'), 0),
           coalesce(-sum(s.final_result) filter (where s.quarter = 4 and s.outcome = 'refund'), 0)
      into v_x, v_y, v_applied
    from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type and s.year = p_year and s.status = 'posted';
    if v_form = '425' then   -- 0161: la 45 del último 420 arrastra lo anterior, y la 118 la copia
      select coalesce((select sum(i.pending) from erp.tax_carry_items(p_company, v_type, p_year, 4) i where not i.expired), 0) - s.carry_applied - least(s.final_result, 0) into v_y
      from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type and s.year = p_year and s.quarter = 4 and s.status = 'posted' and s.outcome <> 'refund';
      v_y := greatest(coalesce(v_y, 0), 0);
    end if;
    v_out := v_out || jsonb_build_array(erp.tf_row(420, 'resultado', case v_form when '390' then '95' else '116' end, 'Total de ingresos de las autoliquidaciones del año', 'Total paid in the year''s returns', 'amount', v_x), erp.tf_row(421, 'resultado', case v_form when '390' then '97' else '118' end, 'A compensar (última autoliquidación)', 'To carry forward (last return)', 'amount', v_y), erp.tf_row(422, 'resultado', case v_form when '390' then '98' else '119' end, 'A devolver (última autoliquidación)', 'To refund (last return)', 'amount', v_applied));
    if v_form = '390' then
      v_out := v_out || jsonb_build_array(erp.tf_row(423, 'resultado', '662', 'Cuotas de trimestres anteriores al último, sin aplicar', 'Credit from quarters before the last one, not applied', 'amount', v_unused));
    end if;
    -- volumen de operaciones
    select coalesce(sum(base) filter (where kind in ('out_rate', 'out_mod')), 0) into v_x from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric);
    v_out := v_out || jsonb_build_array(erp.tf_row(600, 'volumen', case v_form when '390' then '99' else '120' end, 'Operaciones en régimen general', 'Operations under the general regime', 'base', v_x));
    for r in select * from (values ('info_eu', '103', '—', 'Entregas intracomunitarias exentas', 'Exempt intra-EU supplies'),
                                   ('info_exp', '104', '122', 'Exportaciones y otras operaciones exentas con derecho a deducción', 'Exports and other exempt operations with deduction'),
                                   ('info_exempt', '105', '126', 'Operaciones exentas sin derecho a deducción', 'Exempt operations without deduction'),
                                   ('info_re_retail', '102', '—', 'Operaciones en régimen especial del recargo de equivalencia', 'Operations under the equivalence surcharge regime'),
                                   ('info_isp', '—', '—', 'Ventas con inversión del sujeto pasivo (casilla por comprobar)', 'Sales under the reverse charge (box to be checked)'),   -- 0134
                                   ('info_ns', '110', '—', 'Operaciones no sujetas por reglas de localización', 'Not subject (place-of-supply rules)')) as x(k, b390, b425, c, ce) loop
      select coalesce(sum(base), 0) into v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = r.k;
      if v_y = 0 or (v_form = '425' and r.b425 = '—' and r.k <> 'info_isp') then continue; end if;
      v_out := v_out || jsonb_build_array(erp.tf_row(610 + v_n, 'volumen', case v_form when '390' then r.b390 else r.b425 end, r.c, r.ce, 'base', v_y));
      v_n := v_n + 1; v_x := v_x + v_y;
    end loop;
    select coalesce(sum(base), 0) into v_y from jsonb_to_recordset(v_l) as tf_lines(kind text, rate numeric, base numeric, quota numeric) where kind = 'asset_sale';
    v_out := v_out || jsonb_build_array(erp.tf_row(690, 'volumen', case v_form when '390' then '107' else '133' end, 'Entregas de bienes de inversión (se restan)', 'Supplies of capital goods (subtracted)', 'base', v_y), erp.tf_row(699, 'volumen', case v_form when '390' then '108' else '134' end, 'Total volumen de operaciones', 'Total turnover', 'base', v_x - v_y));
  end if;

  return query select o.sort, v_form, o.section, o.box, o.concept, o.concept_en, o.kind, o.amount
  from jsonb_to_recordset(v_out) as o(sort int, section text, box text, concept text, concept_en text, kind text, amount numeric)
  order by o.sort, o.box;
end $function$
;

CREATE OR REPLACE FUNCTION erp.chat_taxes(p_company uuid, p_year integer, p_date date, p_en boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_type text := erp.company_tax_type(p_company); v_vat text; v_first int; v_end date;
  v_rows jsonb; v_total numeric; v_n int; v_late numeric; v_parts text; v_set jsonb; v_open jsonb; v_missing jsonb := '[]'::jsonb; v_favour jsonb; v_corp jsonb; v_c jsonb;
  v_q int; v_out numeric; v_in numeric; v_start date; v_phrase text; v_day text := to_char(p_date, 'DD/MM/YYYY');
  v_refund numeric; v_kept numeric; v_expired numeric; v_4700 numeric;   -- 0161
begin
  v_vat := case when v_type = 'IGIC' then 'IGIC' when p_en then 'IVA (VAT)' else 'IVA' end;
  select min(y.year)::int, max(y.ending_date) filter (where y.year = p_year) into v_first, v_end from erp.fiscal_years y where y.company_id = p_company;

  -- ----- Lo que se debe: la 475, por impuesto y periodo -----
  -- todos los ejercicios, sin los asientos de cierre ni los de apertura que solo repiten el saldo del año anterior
  with l as (
    select g.account_no, g.name, e.posting_date, e.entry_type, y.year as fy, y.ending_date, x.debit, x.credit, t.year as ty, t.quarter as tq, c.year as cy, c.ending_date as cend
    from erp.gl_accounts g
    join erp.journal_lines x on x.gl_account_id = g.id and x.company_id = p_company
    join erp.journal_entries e on e.id = x.entry_id and e.status = 'posted' and e.posting_date <= p_date and e.entry_type <> 'closing'
    join erp.fiscal_years y on y.id = e.fiscal_year_id
    left join erp.tax_settlements t on t.entry_id = e.id
    left join lateral (select z.year, z.ending_date from erp.corporate_tax_returns r join erp.fiscal_years z on z.id = r.fiscal_year_id where r.current_entry_id = e.id limit 1) c on true
    where g.company_id = p_company and g.account_no like '475%' and not (e.entry_type = 'opening' and y.year > v_first)),
  k as (
    select left(l.account_no, 4) as acc, case when l.account_no like '4751%' then coalesce(substring(l.name from '(?:mod\.|modelo) *(\d{3})'), '111') when l.account_no like '4752%' then '200'
             when l.account_no like '4750%' then case v_type when 'IGIC' then '420' else '303' end end as form,
           case when l.entry_type = 'opening' then null                                 -- de antes de usar el ERP: no se sabe de qué periodo es
                when l.account_no like '4752%' then coalesce(l.cend, l.ending_date)
                when l.ty is not null then erp.quarter_end(l.ty, l.tq)
                else (date_trunc('quarter', l.posting_date) + interval '3 months')::date - 1 end as pend,
           l.debit, l.credit from l),
  p as (select k.acc, k.form, k.pend, sum(k.credit) as amount from k group by 1, 2, 3 having sum(k.credit) > 0),
  b as (select k.acc, k.form, sum(k.credit - k.debit) as balance from k group by 1, 2),
  -- del periodo más nuevo al más antiguo: lo que queda del saldo es de los últimos
  s as (select p.*, greatest(0, least(p.amount, b.balance - coalesce(sum(p.amount) over (partition by p.acc, p.form order by p.pend desc nulls last rows between unbounded preceding and 1 preceding), 0))) as pending,
               case when p.pend is not null and p.form is not null then erp.tax_due_date(p.form, p.pend) end as due
        from p join b on b.acc = p.acc and b.form is not distinct from p.form),
  o as (select s.*, case s.acc when '4750' then v_vat when '4751' then case when p_en then 'withholdings (IRPF)' else 'retenciones (IRPF)' end
                      when '4752' then case when p_en then 'corporate income tax' else 'impuesto sobre beneficios' end else case when p_en then 'other tax debts' else 'otras deudas con Hacienda' end end as tax,
                    case when s.pend is null then case when p_en then 'from before' else 'de antes' end when s.acc = '4752' then extract(year from s.pend)::text
                         else format(case when p_en then 'Q%s %s' else '%sT %s' end, extract(quarter from s.pend), extract(year from s.pend)) end as period
        from s where s.pending > 0 or s.pend >= make_date(p_year, 1, 1))
  select coalesce(sum(o.pending), 0), count(*) filter (where o.pending > 0), coalesce(sum(o.pending) filter (where o.due < p_date), 0),
         coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('impuesto', o.tax, 'modelo', o.form, 'cuenta', o.acc, 'periodo', o.period, 'importe', o.amount, 'pendiente', o.pending, 'ultimo_dia', o.due,
           'situacion', case when o.pending = 0 then case when p_en then 'paid' else 'pagado' end when o.due < p_date then case when p_en then 'overdue' else 'fuera de plazo' end else case when p_en then 'to be paid' else 'por pagar' end end))
           order by (o.pending > 0) desc, o.due desc nulls last, o.acc), '[]'::jsonb),
         string_agg(format(case when p_en then '%s of %s (%s%s)' else '%s de %s (%s%s)' end, erp.chat_money(o.pending, p_en), o.tax, o.period,
           case when o.due is null then '' when o.due < p_date then case when p_en then ', the deadline was ' else ', el plazo acabó el ' end || to_char(o.due, 'DD/MM/YYYY')
                else case when p_en then ', until ' else ', hasta el ' end || to_char(o.due, 'DD/MM/YYYY') end), case when p_en then '; ' else '; ' end order by o.acc, o.due) filter (where o.pending > 0)
    into v_total, v_n, v_late, v_rows, v_parts from o;

  -- ----- A favor de la empresa -----
  -- 0161: en la 4700 están juntos lo que se ha pedido en devolución y no consta cobrado, lo que se puede compensar y lo que pasa de cuatro años
  select coalesce(sum(i.pending), 0), coalesce(sum(i.pending) filter (where i.expired), 0) into v_kept, v_expired
  from erp.tax_carry_items(p_company, v_type, extract(year from p_date + 1)::int, extract(quarter from p_date + 1)::int) i;
  -- el saldo, como el de la 475: de todos los ejercicios, para que no falte nada si el anterior está sin cerrar
  select coalesce(sum(x.debit - x.credit), 0) into v_4700
  from erp.gl_accounts g join erp.journal_lines x on x.gl_account_id = g.id and x.company_id = p_company
  join erp.journal_entries e on e.id = x.entry_id and e.status = 'posted' and e.posting_date <= p_date and e.entry_type <> 'closing'
  join erp.fiscal_years y on y.id = e.fiscal_year_id
  where g.company_id = p_company and g.account_no like '4700%' and not (e.entry_type = 'opening' and y.year > v_first);
  select least(coalesce(-sum(t.final_result), 0), greatest(v_4700 - v_kept, 0)) into v_refund from erp.tax_settlements t
  where t.company_id = p_company and t.tax_type = v_type and t.status = 'posted' and t.outcome = 'refund' and t.period_end <= p_date;
  v_expired := least(v_expired, greatest(v_4700 - v_refund, 0));
  select jsonb_agg(jsonb_build_object('cuenta', q.acc, 'concepto', case q.acc when '4700' then case when p_en then v_vat || ' to offset' else v_vat || ' a compensar' end
             when '4709' then case when p_en then 'refunds due' else 'devoluciones de impuestos' end else case when p_en then 'withholdings and payments on account' else 'retenciones y pagos a cuenta' end end, 'importe', q.a) order by q.acc) into v_favour
  from (select '4700' as acc, v_4700 - v_refund - v_expired as a union all select left(b.account_no, case when b.account_no like '473%' then 3 else 4 end) as acc, sum(b.debit_balance - b.credit_balance) as a from erp.trial_balance(p_company, p_year, null, p_date) b
        where b.account_no ~ '^(4709|473)' group by 1 having sum(b.debit_balance - b.credit_balance) > 0) q where q.a > 0;
  if v_refund > 0 then
    v_favour := coalesce(v_favour, '[]'::jsonb) || jsonb_build_object('cuenta', '4700', 'concepto', format(case when p_en then '%s requested as a refund and not collected yet: it can no longer be offset' else '%s pedido en devolución y aún sin cobrar: ya no se puede compensar' end, v_vat), 'importe', v_refund);
  end if;
  if v_expired > 0 then
    v_favour := coalesce(v_favour, '[]'::jsonb) || jsonb_build_object('cuenta', '4700', 'concepto', format(case when p_en then '%s from more than four years ago: it can no longer be offset' else '%s de hace más de cuatro años: ya no se puede compensar' end, v_vat), 'importe', v_expired);
  end if;

  -- ----- El IGIC o el IVA, trimestre a trimestre: lo liquidado, lo que falta por liquidar y el que va por la mitad -----
  select jsonb_agg(jsonb_build_object('trimestre', format(case when p_en then 'Q%s %s' else '%sT %s' end, t.quarter, t.year), 'repercutido', t.output_tax, 'soportado', t.input_tax, 'compensado', case when t.outcome = 'refund' then 0 else t.carry_applied end,
             'saldo_anterior_incluido', case when t.outcome = 'refund' and t.carry_applied > 0 then t.carry_applied end, 'resultado', t.final_result,   -- 0161
             'sale', case t.outcome when 'payable' then case when p_en then 'to pay' else 'a pagar' end when 'carry_forward' then case when p_en then 'to offset later' else 'a compensar' end when 'refund' then case when p_en then 'to be refunded' else 'a devolver' end
                       else case when p_en then 'zero' else 'cero' end end) order by t.quarter) into v_set
  from erp.tax_settlements t where t.company_id = p_company and t.tax_type = v_type and t.year = p_year and t.status = 'posted' and t.period_end <= p_date;
  for v_q in 1..4 loop
    v_start := erp.quarter_start(p_year, v_q);
    continue when v_start > p_date or exists (select 1 from erp.tax_settlements t where t.company_id = p_company and t.tax_type = v_type and t.year = p_year and t.quarter = v_q and t.status = 'posted' and t.period_end <= p_date);
    if erp.quarter_end(p_year, v_q) <= p_date then
      begin v_c := erp.tax_settlement_calc(p_company, v_type, p_year, v_q); exception when raise_exception then v_c := null; end;   -- sin configurar: no hay nada que decir
      if (v_c ->> 'output_tax')::numeric <> 0 or (v_c ->> 'input_tax')::numeric <> 0 then
        v_missing := v_missing || jsonb_build_object('trimestre', format(case when p_en then 'Q%s %s' else '%sT %s' end, v_q, p_year), 'repercutido', v_c -> 'output_tax', 'soportado', v_c -> 'input_tax', 'compensado', v_c -> 'carry_applied',
          'resultado', v_c -> 'final_result', 'ultimo_dia', erp.tax_due_date(v_c ->> 'form', erp.quarter_end(p_year, v_q)));
      end if;
    else
      select coalesce(sum(x.credit - x.debit) filter (where a.side = 'output'), 0), coalesce(sum(x.debit - x.credit) filter (where a.side = 'input'), 0) into v_out, v_in
      from erp.tax_accounts(p_company, v_type) a join erp.journal_lines x on x.gl_account_id = a.id
      join erp.journal_entries e on e.id = x.entry_id and e.status = 'posted' and e.posting_date between v_start and p_date and not erp.is_settlement_entry(e.id);
      if v_out <> 0 or v_in <> 0 then
        v_open := jsonb_build_object('trimestre', format(case when p_en then 'Q%s %s' else '%sT %s' end, v_q, p_year), 'repercutido', v_out, 'soportado', v_in, 'diferencia_hasta_ese_dia', v_out - v_in,
          'nota', case when p_en then 'The quarter is not over: this is not a debt yet.' else 'El trimestre no ha terminado: todavía no es una deuda.' end);
      end if;
    end if;
  end loop;

  -- ----- El impuesto sobre beneficios: solo al final del ejercicio, que es cuando se calcula -----
  if p_date = v_end then
    begin v_c := erp.corporate_tax_calc(p_company, p_year); exception when raise_exception then v_c := null; end;
    if v_c is not null then
      v_corp := jsonb_build_object('ejercicio', p_year, 'estado', case when v_c ->> 'status' = 'posted' then case when p_en then 'posted' else 'contabilizado' end else case when p_en then 'calculated, not posted: it is not in the debt' else 'calculado, sin contabilizar: no está en la deuda' end end,
        'resultado_antes_de_impuestos', v_c -> 'pre_tax_result', 'base_imponible', v_c -> 'taxable_base', 'cuota', v_c -> 'quota', 'retenciones_y_pagos_a_cuenta', v_c -> 'withholdings', 'resultado', v_c -> 'differential', 'ultimo_dia', erp.tax_due_date('200', v_end));
    end if;
  end if;

  v_phrase := case when v_total > 0 then format(case when p_en then 'At %s, %s is owed to the tax office: %s.' else 'A %s se deben a Hacienda %s: %s.' end, v_day, erp.chat_money(v_total, p_en), v_parts)
                   else format(case when p_en then 'At %s there is no debt with the tax office in the accounts.' else 'A %s no hay deuda con Hacienda en la contabilidad.' end, v_day) end
    || case when v_refund > 0 then format(case when p_en then ' A refund of %s of %s has been requested and is not recorded as collected.' else ' Hay pedida una devolución de %s de %s que no consta cobrada.' end, erp.chat_money(v_refund, p_en), v_vat) else '' end
    || case when v_corp is not null and (v_corp ->> 'resultado')::numeric > 0 and v_c ->> 'status' <> 'posted' then format(case when p_en then ' The income tax of %s, calculated but not posted, comes to %s.' else ' Aparte, el impuesto sobre beneficios de %s está calculado y sin contabilizar: %s.' end, p_year, erp.chat_money((v_corp ->> 'resultado')::numeric, p_en)) else '' end
    || case when jsonb_array_length(v_missing) > 0 then format(case when p_en then ' Still to be settled, %s: %s.' else ' Falta por liquidar, de %s: %s.' end, v_vat,
         (select string_agg(format(case (x ->> 'resultado')::numeric > 0 when true then case when p_en then '%s, %s to pay until %s' else '%s, %s a pagar hasta el %s' end else case when p_en then '%s, %s to offset' else '%s, %s a compensar' end end,
            x ->> 'trimestre', erp.chat_money(abs((x ->> 'resultado')::numeric), p_en), to_char((x ->> 'ultimo_dia')::date, 'DD/MM/YYYY')), '; ' order by n) from jsonb_array_elements(v_missing) with ordinality z(x, n))) else '' end;

  return jsonb_strip_nulls(jsonb_build_object('hasta', p_date, 'en_una_frase', v_phrase, 'deuda_total', v_total, 'fuera_de_plazo', nullif(v_late, 0), 'a_favor', v_favour,
    'plazos', case when p_en then 'ultimo_dia is the quarterly deadline without direct debit. If it is not a working day, it moves to the next one.' else 'ultimo_dia es el plazo de quien presenta por trimestres y sin domiciliar. Si cae en día inhábil, pasa al siguiente hábil.' end,
    'filas', v_rows, 'liquidaciones_' || lower(v_type), v_set, 'sin_liquidar', nullif(v_missing, '[]'::jsonb), 'trimestre_en_curso', v_open, 'impuesto_sobre_beneficios', v_corp,
    'fuente', case when p_en then 'Taxes calculated by the ERP, ' else 'Impuestos calculados por el ERP, ' end || v_day, 'pantalla', 'settlement'));
end $function$
;

CREATE OR REPLACE FUNCTION erp.hotel_prepaid_case(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_agency uuid; v_acc uuid; v_dept uuid; r record; v_set jsonb := '[]'; x jsonb; v_stay uuid; v_old numeric; v_new numeric;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  if erp.hotel_prepaid_state(p_company) is null then raise exception 'This step is only for the hotel case, once it is fully loaded'; end if;
  if erp.hotel_prepaid_state(p_company) = 'done' then raise exception 'The prepaid stay is already in this company'; end if;
  perform erp.open_month_of(p_company, date '2026-07-28');
  -- el IGIC de julio ya está liquidado: se deshacen el tercer trimestre y los siguientes, y al acabar se vuelven a liquidar
  for r in select s.id, s.year, s.quarter, s.final_result, s.register_difference, s.difference_output, s.difference_input, s.outcome from erp.tax_settlements s
           where s.company_id = p_company and s.tax_type = 'IGIC' and s.status = 'posted' and (s.year, s.quarter) >= (2026, 3) order by s.year desc, s.quarter desc loop
    if r.year = 2026 and r.quarter = 3 then v_old := r.final_result; end if;
    v_set := jsonb_build_array(jsonb_build_object('y', r.year, 'q', r.quarter, 'refund', r.outcome = 'refund', 'accept', r.register_difference <> 0 or coalesce(r.difference_output, 1) <> 0 or coalesce(r.difference_input, 1) <> 0)) || v_set;
    perform erp.cancel_tax_settlement(r.id);
  end loop;
  select b.id into v_agency from erp.business_partners b where b.company_id = p_company and b.partner_type = 'customer' and b.vat_registration_no = 'B38221016';
  if v_agency is null then select q.partner_id into v_agency from erp.create_partner(p_company, 'customer', 'Agencia Online Ficticia de Reservas SL', 'B38221016', 'mainland') q; end if;
  v_stay := (erp.save_stay(jsonb_build_object('company_id', p_company, 'code', 'VIR-2607-1', 'segment', 'online_agency', 'bundle', 'SA', 'partner_id', v_agency, 'check_in', '2026-07-18', 'check_out', '2026-07-28',
    'rooms', 1, 'price', 130, 'booked_on', '2026-06-22', 'collect_model', 'virtual_card', 'commission_pct', 18, 'note', 'La agencia cobró al cliente y paga con tarjeta virtual'))->>'id')::uuid;
  x := erp.charge_virtual_card(v_stay, date '2026-07-28', 1.5, '57200001');
  v_acc := erp.adjust_account(p_company, '626', 'Servicios bancarios (comisiones de tarjeta)');
  select d.id into v_dept from erp.departments d where d.company_id = p_company and d.code = 'ADM';
  insert into erp.account_departments (company_id, gl_account_id, department_id) select p_company, v_acc, v_dept where v_dept is not null on conflict do nothing;
  for r in select (q->>'y')::int as y, (q->>'q')::int as q, (q->>'refund')::boolean as refund, (q->>'accept')::boolean as accept from jsonb_array_elements(v_set) q loop
    select p.final_result into v_new from erp.post_tax_settlement(p_company, 'IGIC', r.y, r.q, r.refund, r.accept) p;
    -- lo que el modelo del tercer trimestre pide de más se paga el mismo 20 de octubre
    if r.y = 2026 and r.q = 3 and v_new > v_old then
      perform erp.case_entry(p_company, date '2026-10-20', 'Pago del modelo 420 · 3T: IGIC de la estancia en prepago', jsonb_build_array(jsonb_build_array('4750', v_new - v_old, 0), jsonb_build_array('57200001', 0, v_new - v_old)));
    end if;
  end loop;
  return x;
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
           'deductible_amount', x.deductible_amount))
    into v_taxes
  from (
    select e.tax_code, max(e.tax_base) as tax_base,
           coalesce(sum(e.sgn) filter (where e.line_role in ('tax', 'tax_nd')), 0) as tax_amount,
           coalesce(sum(e.sgn) filter (where e.line_role in ('surcharge', 'surcharge_nd')), 0) as surcharge,
           coalesce(sum(e.sgn) filter (where e.line_role = 'tax'), 0) as deductible_amount,
           not bool_or(e.line_role in ('tax_nd', 'surcharge_nd')) as deductible,
           bool_or(e.line_role = 'tax_rc') as rc
    from (select e.*, case when (v_type = 'purchase') = (e.debit > 0) then e.debit + e.credit else -(e.debit + e.credit) end as sgn
          from jsonb_to_recordset(v_lines) as e(tax_code text, tax_base numeric, debit numeric, credit numeric, line_role text)
          where e.line_role in ('tax', 'tax_exempt', 'tax_nd', 'tax_rc', 'surcharge', 'surcharge_nd')) e
    group by e.tax_code) x;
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
                            correction_cause, received_on)   -- 0134, 0135, 0158 y 0161
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p),   -- 0103: factura de anticipo
          v_cur, v_rate, v_rate, v_base_fc,   -- 0130: divisa, tipo inicial, tipo en libros y total en divisa
          nullif(p->>'contract_id', '')::uuid, case when v_ret is not null then (p->>'retention_pct')::numeric end, coalesce(v_ret, 0),   -- 0134
          case when v_ret is not null then (p->>'retention_due_date')::date end, coalesce(v_outlay, 0), v_operation,
          v_cause, v_received)
  returning id into v_inv;

  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign,
                                 advance_invoice_id, material_id, quantity, product_id)
  select v_inv, v_company, e.src_line, e.gl_account_id, e.description, e.amount, e.tax_code, e.sign,
         case when erp.invoice_is_advance(p) then null   -- 0105 · SEG-34: la factura de anticipo no descuenta nada
              else nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid end,   -- 0103: la línea que descuenta un anticipo
         (select m.id from erp.materials m where m.company_id = v_company
           and m.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'material'))),   -- 0120: material del almacén
         nullif(p->'lines'->(e.src_line - 1)->>'quantity', '')::numeric,
         (select cp.id from erp.cost_products cp where cp.company_id = v_company
           and cp.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'product')))   -- 0125: producto vendido (cajas)
  from jsonb_to_recordset(v_lines) as e(src_line int, gl_account_id uuid, description text, amount numeric,
                                        tax_code text, sign int, line_role text)
  where e.line_role = 'base';

  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, surcharge_amount, deductible,
                                     deductible_amount)
  select v_inv, v_company, x.tax_code, x.tax_base, x.tax_amount, x.surcharge_amount, x.deductible,
         case when v_type = 'purchase' then x.deductible_amount else 0 end
  from jsonb_to_recordset(v_taxes) as x(tax_code text, tax_base numeric, tax_amount numeric, surcharge_amount numeric,
                                        deductible boolean, deductible_amount numeric);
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

