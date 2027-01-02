-- =====================================================================
-- 0163 · v1.21.8 · OPERACIONES CON LA UNIÓN EUROPEA y tres arreglos de la 19A (auditorías 04C y 19A, ADR 0139)
-- ---------------------------------------------------------------------
--   1. El 349 por periodos reales (mes, trimestre o trimestre truncado) y con las rectificaciones acumuladas.
--   2. Bienes: la entrega se declara el día 15 del mes siguiente o en la fecha de la factura, si es anterior, y el anticipo espera a la entrega.
--   3. Una entrega exenta pide el NIF-IVA del cliente, y la clave (bienes o servicios) sale de la cuenta o de la factura de origen.
--   4. Rótulos de las casillas 59 y 122 del 303.
--   5. El balance y Lopi separan el resultado del ejercicio del anterior sin aplicar.
--   6. Dos controles internos: case_compare distingue «no existe» de cero, e invoice_partner entiende las ventas cobradas en el acto.
-- No cambia nada de lo ya registrado. Va después de la 0162. Pruebas: fase 145. Re-ejecutable.
-- =====================================================================

alter table erp.invoices add column if not exists advance_for text check (advance_for in ('goods', 'services'));
comment on column erp.invoices.advance_for is 'Intra-EU advance invoices only: what is paid in advance. Goods are declared on delivery (ADR 0139). Null in the ones posted before 0163';
alter table erp.invoice_tax_lines add column if not exists moved_base numeric(15,2) not null default 0;
comment on column erp.invoice_tax_lines.moved_base is 'Intra-EU goods advances: base that leaves the advance (negative) and is declared with the final invoice (positive). Declared base = tax_base + moved_base (ADR 0139)';

-- ---------- El NIF-IVA: solo su forma, país por país. No es una consulta al censo VIES ----------
create or replace function erp.valid_eu_vat(p_vat text)
returns boolean language sql immutable set search_path to 'erp', 'public' as $$
  select coalesce(upper(regexp_replace(p_vat, '[^A-Za-z0-9+*]', '', 'g')) ~ ('^(' || array_to_string(array[
    'ATU\d{8}', 'BE[01]\d{9}', 'BG\d{9,10}', 'CY\d{8}[A-Z]', 'CZ\d{8,10}', 'DE\d{9}', 'DK\d{8}', 'EE\d{9}', 'EL\d{9}',
    'FI\d{8}', 'FR[A-Z0-9]{2}\d{9}', 'HR\d{11}', 'HU\d{8}', 'IE\d[A-Z0-9+*]\d{5}[A-Z]{1,2}', 'IT\d{11}', 'LT(\d{9}|\d{12})',
    'LU\d{8}', 'LV\d{11}', 'MT\d{8}', 'NL\d{9}B\d{2}', 'PL\d{10}', 'PT\d{9}', 'RO\d{2,10}', 'SE\d{12}', 'SI\d{8}', 'SK\d{10}',
    'XI(\d{9}|\d{12}|GD\d{3}|HA\d{3})'], '|') || ')$'), false);
$$;
comment on function erp.valid_eu_vat(text) is 'Shape of an EU VAT number of another member state (or Northern Ireland, for goods). It does not query VIES (ADR 0139)';

-- ---------- ¿Bienes o servicios? ----------
-- Por la cuenta. Null: descuentos, rappels y devoluciones, que siguen a la operación que corrigen
create or replace function erp.eu_nature(p_type text, p_account text, p_for text default null)
returns text language sql immutable set search_path to 'erp', 'public' as $$
  select case when p_account ~ '^(438|407|239|209)' then coalesce(p_for, case when p_account like '209%' then 'services' else 'goods' end)
              when p_account ~ '^(606|608|609|706|708|709)' then null
              when p_type = 'sale' and p_account ~ '^(705|75|20)' then 'services'
              when p_type = 'purchase' and p_account ~ '^(607|62|20)' then 'services'
              else 'goods' end;
$$;
comment on function erp.eu_nature(text, text, text) is 'Goods or services, by account. Null for discounts and rebates: they follow the operation they correct (ADR 0139)';

-- La de un descuento: la de las demás líneas de su factura con ese tipo; si no hay, la de la factura que corrige; si no está claro, bienes
create or replace function erp.eu_nature_of(p_invoice uuid, p_code text)
returns text language sql stable set search_path to 'erp', 'public' as $$
  with n as (
    select case when i.id = p_invoice then 1 else 2 end as o, erp.eu_nature(i.invoice_type, g.account_no, coalesce(i.advance_for, a.advance_for)) as nature
    from erp.invoices i
    join erp.invoice_lines l on l.invoice_id = i.id and l.tax_code = p_code
    join erp.gl_accounts g on g.id = l.gl_account_id
    left join erp.invoices a on a.id = l.advance_invoice_id
    where i.id = p_invoice or i.id = (select c.corrected_invoice_id from erp.invoices c where c.id = p_invoice)),
  u as (select o, min(nature) as nature from n where nature is not null group by o having count(distinct nature) = 1)
  select coalesce((select u.nature from u order by u.o limit 1), 'goods');
$$;
comment on function erp.eu_nature_of(uuid, text) is 'Goods or services for a discount line: as the rest of its invoice, or as the invoice it corrects (ADR 0139)';

-- ---------- Cuándo nace el impuesto en una entrega intracomunitaria de bienes (Ley 37/1992, art. 75.Uno.8.º) ----------
create or replace function erp.eu_supply_date(p_operation date, p_invoice date, p_posting date)
returns date language sql immutable set search_path to 'erp', 'public' as $$
  select case when p_operation is null then p_posting else least(p_invoice, (date_trunc('month', p_operation) + interval '1 month 14 days')::date) end;
$$;
comment on function erp.eu_supply_date(date, date, date) is 'Tax point of an intra-EU supply of goods: day 15 of the month after dispatch, or the invoice date if earlier (ADR 0139)';

-- ---------- Un anticipo de bienes intracomunitarios no se declara al cobrarlo ni al pagarlo (arts. 75.Dos y 76) ----------
-- Qué se anticipa: lo que dice la factura. Una rectificativa hereda lo de su anticipo, también si es de antes de la 0163 (null)
create or replace function erp.invoice_advance_for(p jsonb)
returns text language plpgsql stable set search_path to 'erp', 'public' as $$
declare v text := nullif(btrim(p->>'advance_for'), '');
begin
  if not erp.invoice_is_advance(p) then return null; end if;
  if nullif(p->>'corrected_invoice_id', '') is not null then return (select i.advance_for from erp.invoices i where i.id = (p->>'corrected_invoice_id')::uuid); end if;
  if not exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) x join erp.tax_codes c on c.code = x->>'tax_code'
                 where c.rate_category in ('intra_eu', 'intra_eu_acquisition')) then return null; end if;
  if v is not null and v not in ('goods', 'services') then raise exception 'An advance is for goods or for services, not for %', v; end if;
  return coalesce(v, case when exists (select 1 from jsonb_array_elements(p->'lines') x where x->>'account_no' like '209%') then 'services' else 'goods' end);
end $$;
comment on function erp.invoice_advance_for(jsonb) is 'What an intra-EU advance invoice is for: goods or services (ADR 0139)';

-- ¿Esta línea espera a la entrega? La de la factura de anticipo y la que lo descuenta después
create or replace function erp.eu_line_waits(p jsonb, p_category text, p_advance uuid)
returns boolean language sql stable set search_path to 'erp', 'public' as $$
  select case when p_category is null or p_category not in ('intra_eu', 'intra_eu_acquisition') then false
              when p_advance is not null then coalesce((select i.advance_for = 'goods' from erp.invoices i where i.id = p_advance), false)
              else coalesce(erp.invoice_advance_for(p) = 'goods', false) end;
$$;
comment on function erp.eu_line_waits(jsonb, text, uuid) is 'Whether a line belongs to an intra-EU goods advance, which is not declared until delivery (ADR 0139)';

-- ---------- El libro registro lleva también la base que se declara en otro momento ----------
create or replace view erp.v_invoice_register with (security_invoker = true) as
 SELECT i.company_id,
    fy.year AS fiscal_year,
    i.id AS invoice_id,
    i.invoice_type,
    i.document_kind,
    i.invoice_no,
    i.external_document_no,
    i.invoice_date,
    i.posting_date,
    bp.vat_registration_no,
    bp.name AS partner_name,
    bp.tax_territory,
    t.tax_code,
    c.tax_type,
    c.rate_pct,
    t.tax_base,
    t.tax_amount,
    t.tax_base + t.tax_amount AS total,
    je.entry_no,
    c.rate_category,
    c.exemption_key,
    t.surcharge_amount,
    t.deductible,
    t.deductible_amount,
    i.operation_date,
    t.moved_base
   FROM erp.invoices i
     JOIN erp.fiscal_years fy ON fy.id = i.fiscal_year_id
     JOIN erp.business_partners bp ON bp.id = i.partner_id
     JOIN erp.invoice_tax_lines t ON t.invoice_id = i.id
     JOIN erp.tax_codes c ON c.code = t.tax_code
     JOIN erp.journal_entries je ON je.id = i.entry_id;

-- ---------- Las operaciones del 349 ----------
-- posting_date es la fecha en que se declara. Los anticipos de bienes no salen: cuentan en la factura final, con la entrega entera
create or replace function erp.intra_eu_lines(p_company uuid)
returns table(invoice_id uuid, corrected_invoice_id uuid, posting_date date, partner_id uuid, op_key text, amount numeric)
language sql stable as $$
  with l as (
    select i.id, i.corrected_invoice_id, i.partner_id, i.invoice_type, i.operation_date, i.invoice_date, i.posting_date, l.amount * l.sign as amt,
           coalesce(erp.eu_nature(i.invoice_type, g.account_no, coalesce(i.advance_for, a.advance_for)), erp.eu_nature_of(i.id, l.tax_code)) as nature
    from erp.invoice_lines l
    join erp.invoices i on i.id = l.invoice_id
    join erp.gl_accounts g on g.id = l.gl_account_id
    left join erp.invoices a on a.id = l.advance_invoice_id
    where i.company_id = p_company and l.company_id = p_company
      and l.tax_code in (select c.code from erp.tax_codes c where c.rate_category = case i.invoice_type when 'sale' then 'intra_eu' else 'intra_eu_acquisition' end)
      and coalesce(a.advance_for, i.advance_for, '') <> 'goods')
  select l.id, l.corrected_invoice_id,
         case when l.invoice_type = 'sale' and l.nature = 'goods' then erp.eu_supply_date(l.operation_date, l.invoice_date, l.posting_date) else l.posting_date end,
         l.partner_id, case l.invoice_type when 'sale' then case l.nature when 'services' then 'S' else 'E' end else case l.nature when 'services' then 'I' else 'A' end end,
         sum(l.amt)
  from l group by 1, 2, 3, 4, 5;
$$;

-- Cada operación, con la fecha en que se declaró la que corrige (null si no corrige ninguna)
create or replace function erp.form_349_ops(p_company uuid)
returns table(partner_id uuid, op_key text, amount numeric, op_date date, original_date date)
language sql stable set search_path to 'erp', 'public' as $$
  with l as materialized (select * from erp.intra_eu_lines(p_company))
  select l.partner_id, l.op_key, l.amount, l.posting_date,
         (select min(o.posting_date) from l o where o.invoice_id = l.corrected_invoice_id and o.op_key = l.op_key)
  from l;
$$;
comment on function erp.form_349_ops(uuid) is 'Operations of form 349 with their date and the date of the one they correct (ADR 0139)';

-- ---------- Qué declaraciones del 349 tocan en un año (RD 1624/1992, art. 81) ----------
-- El mes es la regla. El trimestre, la excepción: ni en él ni en los cuatro anteriores se pasa de 50.000 € de entregas y servicios.
-- Se mira al acabar cada mes: un abono posterior no deshace lo ya superado. Si se supera en el segundo mes, van juntos los dos primeros.
create or replace function erp.form_349_periods(p_company uuid, p_year integer)
returns table(period text, kind text, quarter integer, date_from date, date_to date, reason text, accumulated numeric)
language sql stable set search_path to 'erp', 'public' as $$
  with ops as materialized (select o.* from erp.form_349_ops(p_company) o where o.op_key in ('E', 'S')),
  q as (select g.d::date as q0, extract(quarter from g.d)::int as n, extract(year from g.d)::int as y
        from generate_series(make_date(p_year - 1, 1, 1), make_date(p_year, 10, 1), interval '3 months') g(d)),
  m as (select q.q0, k.n as mes, (select coalesce(sum(o.amount), 0) from ops o
                                  where o.op_date >= q.q0 and o.op_date < q.q0 + make_interval(months => k.n) and (o.original_date is null or o.original_date >= q.q0)) as cum
        from q cross join generate_series(1, 3) k(n)),
  x as (select m.q0, min(m.mes) filter (where m.cum > 50000) as over_at, max(m.cum) as top from m group by m.q0),
  s as (select q.q0, q.n, x.over_at, x.top, exists (select 1 from x b where b.q0 < q.q0 and b.q0 >= q.q0 - interval '12 months' and b.over_at is not null) as before
        from q join x using (q0) where q.y = p_year)
  select case p.kind when 'quarter' then s.n || 'T' when 'truncated' then to_char(s.q0, 'MM') || '-' || to_char(s.q0 + interval '1 month', 'MM')
                     else to_char(s.q0 + make_interval(months => p.m1 - 1), 'MM') end,
         p.kind, s.n, (s.q0 + make_interval(months => p.m1 - 1))::date, (s.q0 + make_interval(months => p.m2) - interval '1 day')::date,
         case when s.before then 'before' when s.over_at is null then 'under' else 'over' || s.over_at end, s.top
  from s cross join lateral (
    select 'month' as kind, g as m1, g as m2 from generate_series(1, 3) g where s.before or s.over_at = 1
    union all select 'truncated', 1, 2 where not s.before and s.over_at = 2
    union all select 'month', 3, 3 where not s.before and s.over_at = 2
    union all select 'quarter', 1, 3 where not s.before and coalesce(s.over_at, 3) = 3) p
  order by 4;
$$;
comment on function erp.form_349_periods(uuid, integer) is 'The 349 returns of a year: month, quarter or truncated quarter, and why (ADR 0139)';

-- ---------- El 349 de un periodo ----------
-- Una rectificación lleva el nuevo total (lo declarado más todas las correcciones hasta hoy) y lo declarado en aquel periodo
create or replace function erp.form_349_at(p_company uuid, p_from date, p_to date)
returns table(section text, partner_id uuid, partner_name text, vat_registration_no text, op_key text, amount numeric,
              corrected_period text, previously_declared numeric, rectified_before numeric)
language plpgsql stable set search_path to 'erp', 'public' set jit to 'off' as $$
#variable_conflict use_column
begin
  if erp.company_tax_type(p_company) = 'IGIC' then return; end if;   -- Canarias no está en el territorio del IVA de la UE
  return query
  with o as materialized (select * from erp.form_349_ops(p_company)),
  now_ as (select o.partner_id, o.op_key, sum(o.amount) as amount from o
           where o.op_date between p_from and p_to and (o.original_date is null or o.original_date >= p_from) group by 1, 2),
  yrs as (select distinct extract(year from o.original_date)::int as y from o where o.op_date between p_from and p_to and o.original_date < p_from),
  per as materialized (select yrs.y, p.* from yrs cross join lateral erp.form_349_periods(p_company, yrs.y) p),
  r as (select distinct o.partner_id, o.op_key, per.y, per.period, per.date_from, per.date_to
        from o join per on o.original_date between per.date_from and per.date_to
        where o.op_date between p_from and p_to and o.original_date < p_from)
  select 'operation', n.partner_id, b.name, b.vat_registration_no, n.op_key, n.amount, null::text, null::numeric, null::numeric
  from now_ n join erp.business_partners b on b.id = n.partner_id where n.amount <> 0
  union all
  select 'rectification', r.partner_id, b.name, b.vat_registration_no, r.op_key, d.declared + c.total, r.period || ' ' || r.y, d.declared,
         case when c.earlier <> 0 then d.declared + c.earlier end
  from r join erp.business_partners b on b.id = r.partner_id
  cross join lateral (select coalesce(sum(o.amount), 0) as declared from o
                      where o.partner_id = r.partner_id and o.op_key = r.op_key and o.op_date between r.date_from and r.date_to
                        and (o.original_date is null or o.original_date >= r.date_from)) d
  cross join lateral (select coalesce(sum(o.amount), 0) as total, coalesce(sum(o.amount) filter (where o.op_date < p_from), 0) as earlier from o
                      where o.partner_id = r.partner_id and o.op_key = r.op_key and o.original_date between r.date_from and r.date_to
                        and o.op_date > r.date_to and o.op_date <= p_to) c
  order by 1, 3, 5, 7;
end $$;
comment on function erp.form_349_at(uuid, date, date) is 'Form 349 of one of the periods of form_349_periods (ADR 0139)';

-- Las de antes, para quien aún tenga abierta la web anterior: el trimestre entero
create or replace function erp.form_349(p_company uuid, p_year integer, p_quarter integer)
returns table(section text, partner_id uuid, partner_name text, vat_registration_no text, op_key text, amount numeric, corrected_period text, previously_declared numeric)
language plpgsql stable set jit to 'off' as $$
begin
  if p_quarter not between 1 and 4 then raise exception 'Invalid quarter: %', p_quarter; end if;
  return query select f.section, f.partner_id, f.partner_name, f.vat_registration_no, f.op_key, f.amount, f.corrected_period, f.previously_declared
               from erp.form_349_at(p_company, erp.quarter_start(p_year, p_quarter), erp.quarter_end(p_year, p_quarter)) f;
end $$;
create or replace function erp.form_349_period(p_company uuid, p_year integer, p_quarter integer)
returns text language sql stable as $$
  select case when bool_or(p.kind <> 'quarter') then 'monthly' else 'quarterly' end from erp.form_349_periods(p_company, p_year) p where p.quarter = p_quarter;
$$;

-- ---------- El resultado del balance: de este ejercicio y de los anteriores sin aplicar ----------
create or replace function erp.result_breakdown(p_company uuid, p_year integer, p_to_date date default null, p_drafts boolean default false)
returns jsonb language sql stable set search_path to 'erp', 'public' as $$
  select jsonb_build_object('total', b.amount, 'current', p.amount, 'prior', b.amount - p.amount)
  from (select f.amount from erp.financial_statement(p_company, p_year, 'balance', p_to_date, p_drafts) f where f.code = 'PN.A1.VII') b
  cross join (select f.amount from erp.financial_statement(p_company, p_year, 'pyg', p_to_date, p_drafts) f where f.code = 'PD') p;
$$;
comment on function erp.result_breakdown(uuid, integer, date, boolean) is 'Line VII of equity: profit of the year and profit of previous years not applied yet (ADR 0139)';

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
  v_whole     boolean := coalesce(current_setting('erp.loan_engine', true), '') = 'on';   -- 0162: la cuota de un leasing, como antes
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
               from erp.nondeductible_split(v_work, t.code, v_signed - v_ded, v_whole) with ordinality d(gl_account_id, share, o) join erp.gl_accounts g on g.id = d.gl_account_id order by d.o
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
               from erp.nondeductible_split(v_work, t.code, v_signed - v_ded, v_whole) with ordinality d(gl_account_id, share, o) join erp.gl_accounts g on g.id = d.gl_account_id order by d.o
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
                   from erp.nondeductible_split(v_work, t.code, v_re, v_whole) with ordinality d(gl_account_id, share, o) join erp.gl_accounts g on g.id = d.gl_account_id order by d.o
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
  if v_total = 0 then
    raise exception 'The invoice total is zero';
  end if;
  if v_kind = 'invoice' and v_total < 0 then
    raise exception 'The invoice total is negative: register it as a credit memo';
  end if;
  v_n := v_n + 1;
  line_no := v_n; gl_account_id := v_pacc.id; account_no := v_pacc.account_no; account_name := v_pacc.name;
  debit  := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then 0 else abs(v_total - v_wh_amt) end;
  credit := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then abs(v_total - v_wh_amt) else 0 end;
  tax_code := null; tax_base := null; line_role := 'partner';
  src_line := null; amount := null; sign := null; description := null;
  return next;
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

CREATE OR REPLACE FUNCTION erp.tax_form_lines(p_company uuid, p_tax_type text, p_from date, p_to date)
 RETURNS TABLE(kind text, rate numeric, base numeric, quota numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with t as (   -- cada línea de impuesto de las facturas del periodo
    select r.*, i.id as inv_id, r.tax_base + r.moved_base as decl_base   -- 0163: la base que se declara ahora
    from erp.v_invoice_register r join erp.invoices i on i.id = r.invoice_id
    where r.company_id = p_company and r.tax_type = p_tax_type and case when r.rate_category = 'intra_eu' then erp.eu_supply_date(i.operation_date, i.invoice_date, i.posting_date) else r.posting_date end between p_from and p_to   -- 0163
  ),
  cls as (      -- clase de cada línea de la factura: inversión · servicio · bienes (por su cuenta y su importe)
    select l.invoice_id, l.tax_code,
           case when g.account_no ~ '^2[12]' and l.amount >= 3005.06 then 'inv'
                when case when t0.code is not null then coalesce(erp.eu_nature(i.invoice_type, g.account_no, coalesce(i.advance_for, a.advance_for)), erp.eu_nature_of(i.id, l.tax_code)) = 'services'
                          else g.account_no ~ '^62' end then 'serv' else 'cur' end as cl,   -- 0163: también 607 y 20, y los descuentos como lo que corrigen
           sum(l.amount * l.sign) as amt
    from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id join erp.invoices i on i.id = l.invoice_id
    left join erp.invoices a on a.id = l.advance_invoice_id
    left join erp.tax_codes t0 on t0.code = l.tax_code and t0.rate_category = 'intra_eu_acquisition'
    where l.company_id = p_company and l.invoice_id in (select inv_id from t) and not (t0.code is not null and coalesce(a.advance_for, i.advance_for, '') = 'goods')   -- 0163
    group by 1, 2, 3
  ),
  split as (    -- la base de cada clase y su parte de la cuota (la última clase se lleva el redondeo)
    select t.*, c.cl, c.amt,
           case when t.decl_base = 0 then 0 else round(t.tax_amount * c.amt / t.decl_base, 2) end as q,
           case when t.decl_base = 0 then 0 else round(t.deductible_amount * c.amt / t.decl_base, 2) end as dq,
           row_number() over (partition by t.invoice_id, t.tax_code order by c.cl desc) as rn,
           count(*) over (partition by t.invoice_id, t.tax_code) as n,
           sum(case when t.decl_base = 0 then 0 else round(t.tax_amount * c.amt / t.decl_base, 2) end)
             over (partition by t.invoice_id, t.tax_code) as q_sum,
           sum(case when t.decl_base = 0 then 0 else round(t.deductible_amount * c.amt / t.decl_base, 2) end)
             over (partition by t.invoice_id, t.tax_code) as dq_sum
    from t join cls c on c.invoice_id = t.invoice_id and c.tax_code = t.tax_code
  ),
  s as (
    select split.*, q + case when rn = 1 then tax_amount - q_sum else 0 end as quota_c,
                    dq + case when rn = 1 then deductible_amount - dq_sum else 0 end as ded_c
    from split
  )
  -- VENTAS
  select case when t.document_kind = 'credit_memo' then 'out_mod' else 'out_rate' end, t.rate_pct, t.tax_base, t.tax_amount
  from t where t.invoice_type = 'sale'
    and t.rate_category not in ('intra_eu', 'export', 'not_subject', 'exempt', 'retail_surcharge', 'reverse_charge_sale')
  union all
  select case when t.document_kind = 'credit_memo' then 'out_re_mod' else 'out_re' end, c.equivalence_surcharge_pct, t.tax_base, t.surcharge_amount
  from t join erp.tax_codes c on c.code = t.tax_code where t.invoice_type = 'sale' and t.surcharge_amount <> 0
  union all
  select case t.rate_category when 'export' then 'info_exp' when 'not_subject' then 'info_ns'
                              when 'exempt' then 'info_exempt' when 'reverse_charge_sale' then 'info_isp' else 'info_re_retail' end, t.rate_pct, t.tax_base, 0
  from t where t.invoice_type = 'sale' and t.rate_category in ('export', 'not_subject', 'exempt', 'retail_surcharge', 'reverse_charge_sale')
  union all
  -- 0163: las entregas intracomunitarias, las mismas del 349 (claves E y S), en el periodo en que nace el impuesto
  select 'info_eu', 0, sum(x.amount), 0 from erp.intra_eu_lines(p_company) x
  where p_tax_type = 'VAT' and x.op_key in ('E', 'S') and x.posting_date between p_from and p_to having count(*) > 0
  union all
  -- entregas de bienes de inversión (venta de un activo: la línea a la cuenta 2x), para el volumen de operaciones
  select 'asset_sale', null, sum(l.amount * l.sign), 0
  from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id join t on t.inv_id = l.invoice_id and t.tax_code = l.tax_code
  where t.invoice_type = 'sale' and g.account_no like '2%'
  group by l.invoice_id, l.tax_code
  union all
  -- COMPRAS: la cuota que DEVENGA la empresa (adquisición intracomunitaria e inversión del sujeto pasivo)
  select case when s.document_kind = 'credit_memo' then 'out_mod'
              when s.rate_category = 'reverse_charge' then 'out_isp'
              when s.cl = 'serv' then 'out_aib_serv' else 'out_aib_goods' end, s.rate_pct, s.amt, s.quota_c
  from s where s.invoice_type = 'purchase' and s.rate_category in ('intra_eu_acquisition', 'reverse_charge')
  union all
  -- COMPRAS: la cuota DEDUCIBLE (tras la prorrata), con su base entera (0162: las instrucciones piden las bases sin prorratear)
  select case when s.document_kind = 'credit_memo' then 'in_mod'
              when s.rate_category = 'intra_eu_acquisition' then case s.cl when 'inv' then 'in_aib_inv' when 'serv' then 'in_aib_serv' else 'in_aib_cur' end
              else case s.cl when 'inv' then 'in_inv' else 'in_cur' end end,
         s.rate_pct,
         s.amt, s.ded_c
  from s where s.invoice_type = 'purchase' and s.ded_c <> 0
  union all
  -- regularización de la prorrata (4T)
  select 'pro_rata', pr.definitive_pct, null, pr.regularization_amount
  from erp.pro_rata pr join erp.journal_entries je on je.id = pr.entry_id
  where pr.company_id = p_company and pr.tax_type = p_tax_type and je.posting_date between p_from and p_to;
$function$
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
    for r in select * from (values ('info_eu', '59', '—', 'Entregas intracomunitarias de bienes y servicios', 'Intra-EU supplies of goods and services'),
                                   ('info_exp', '60', '46', 'Exportaciones y operaciones asimiladas', 'Exports and similar operations'),
                                   ('info_isp', '122', '—', 'Ventas con inversión del sujeto pasivo: el impuesto lo declara el cliente', 'Sales under the reverse charge: the customer declares the tax'),   -- 0134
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
    for r in select * from (values ('info_eu', '103', '—', 'Entregas intracomunitarias de bienes y servicios', 'Intra-EU supplies of goods and services'),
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

CREATE OR REPLACE FUNCTION erp.case_compare(p_company uuid, p_case text DEFAULT NULL::text)
 RETURNS TABLE(kind text, code text, label text, label_en text, expected numeric, actual numeric, difference numeric, ok boolean, status text, sort integer)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case erp.cases; v_ecpn jsonb; v_cit jsonb; v_open boolean;
  -- 0163: lo único que puede faltar cuando solo queda el impuesto sobre beneficios (y su parte en la 113)
  v_tax constant text[] := array['pyg.P18', 'pyg.PD', 'balance.PN', 'balance.PN.A1', 'balance.PN.A1.III', 'balance.PN.A1.VII', 'balance.PC', 'balance.PC.IV', 'balance.PC.IV.2', 'balance.PNP',
    'balance.PNC', 'balance.PNC.IV', 'ecpn.part_a.result', 'ecpn.part_a.total', 'ecpn.part_b.recognised.result', 'ecpn.part_b.other.reserves', 'ecpn.end', 'ecpn.balance_net_worth'];
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_case from erp.cases where key = coalesce(p_case, (select case_key from erp.companies where id = p_company));
  if not found then raise exception 'No case loaded in this company'; end if;
  v_ecpn := erp.equity_statement(p_company, v_case.year);
  select r.result into v_cit from erp.corporate_tax_returns r join erp.fiscal_years fy on fy.id = r.fiscal_year_id
  where r.company_id = p_company and fy.year = v_case.year and r.status = 'posted';
  -- 0163: ¿quedan pasos del cierre, además del impuesto y del cierre mismo?
  v_open := v_cit is null and exists (select 1 from erp.case_progress(p_company) s where s.status = 'pending' and s.screen not in ('corporate_tax', 'closing'));
  return query
  with act as (
    select 'pyg' as k, s.code as c, s.label as l, s.label_en as le, s.amount as v from erp.financial_statement(p_company, v_case.year, 'pyg') s
    union all select 'balance', s.code, s.label, s.label_en, s.amount from erp.financial_statement(p_company, v_case.year, 'balance') s
    union all select 'cf_indirect', s.code, s.label, s.label_en, s.amount from erp.cash_flow_statement(p_company, v_case.year, 'indirect') s
    union all select 'cf_direct', s.code, s.label, s.label_en, s.amount from erp.cash_flow_statement(p_company, v_case.year, 'direct') s
    union all select 'tax_form', q || '.' || b.box, null, null, b.amount from generate_series(1, 4) q, erp.tax_form_boxes(p_company, v_case.year, q) b
    union all select 'withholding', q || '.' || w.form, null, null, sum(w.amount) from generate_series(1, 4) q, erp.withholding_summary(p_company, v_case.year, q) w
              where w.side = 'withheld' group by 1, 2)
  select y.kind, y.code, y.label, y.label_en, y.expected, y.actual, y.actual - y.expected, coalesce(y.actual = y.expected, false),
         -- 0163: una cifra que no existe no es un cero, y «pendiente» es solo lo que aún puede cambiar
         case when y.actual = y.expected then 'ok'
              when y.actual is null and not (y.kind = 'cit' and v_cit is null) then 'missing'
              when v_cit is null and (v_open or y.kind = 'cit' or y.kind || '.' || y.code = any(v_tax)) then 'pending' else 'diff' end, y.sort
  from (
    select x.kind, x.code, x.amount as expected, x.sort,
           (select max(a.l) from act a where a.k = x.kind and a.c = x.code) as label,
           (select max(a.le) from act a where a.k = x.kind and a.c = x.code) as label_en,
           case x.kind when 'ecpn' then (v_ecpn #>> string_to_array(x.code, '.'))::numeric
                                when 'cit' then (v_cit ->> x.code)::numeric
                                else (select sum(a.v) from act a where a.k = x.kind and a.c = x.code) end as actual
    from erp.case_expected x where x.case_key = v_case.key) y
  order by y.sort;
end $function$
;

CREATE OR REPLACE FUNCTION erp.integrity_checks(p_company uuid, p_year integer)
 RETURNS TABLE(code text, sort integer, status text, expected numeric, actual numeric, detail jsonb, title text, title_en text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy    erp.fiscal_years;
  v_close erp.year_closings;
  v_n     int;
  v_a     numeric;
  v_b     numeric;
  v_c     numeric;
  v_d     numeric;
  v_det   jsonb;
  v_cf    jsonb;
begin
  select * into v_fy from erp.fiscal_years f where f.company_id = p_company and f.year = p_year;
  if not found then return; end if;
  select * into v_close from erp.year_closings y where y.company_id = p_company and y.fiscal_year_id = v_fy.id;

  -- 1) Cada asiento cuadra
  select count(*), coalesce(jsonb_agg(x.entry_no order by x.entry_no) filter (where x.rn <= 20), '[]')
    into v_n, v_det
  from (select e.entry_no, row_number() over (order by e.entry_no) rn
        from erp.journal_entries e join erp.journal_lines l on l.entry_id = e.id
        where e.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted'
        group by e.id, e.entry_no having sum(l.debit) <> sum(l.credit)) x;
  code := 'entries_balanced'; sort := 10; status := case when v_n = 0 then 'ok' else 'fail' end;
  expected := 0; actual := v_n; detail := v_det;
  title := 'Cada asiento cuadra (Debe = Haber)'; title_en := 'Every entry balances (debit = credit)';
  return next;

  -- 2) Sumas y saldos
  select coalesce(sum(t.total_debit), 0), coalesce(sum(t.total_credit), 0) into v_a, v_b
  from erp.trial_balance(p_company, p_year) t;
  code := 'trial_balance'; sort := 20; status := case when v_a = v_b then 'ok' else 'fail' end;
  expected := v_a; actual := v_b; detail := null;
  title := 'Sumas y saldos: total Debe = total Haber'; title_en := 'Trial balance: total debits = total credits';
  return next;

  -- 3) Activo = Patrimonio neto + Pasivo
  select coalesce(max(f.amount) filter (where f.code = 'ACT'), 0), coalesce(max(f.amount) filter (where f.code = 'PNP'), 0)
    into v_a, v_b
  from erp.financial_statement(p_company, p_year, 'balance') f;
  code := 'balance_sheet'; sort := 30; status := case when v_a = v_b then 'ok' else 'fail' end;
  expected := v_a; actual := v_b; detail := null;
  title := 'Activo = Patrimonio neto + Pasivo'; title_en := 'Assets = Equity + Liabilities';
  return next;

  -- 4) Tras el cierre, la 129 recibe exactamente el resultado de la PyG
  code := 'result_129'; sort := 40; title := 'La regularización lleva a la 129 el resultado de la PyG';
  title_en := 'The closing of the P&L takes the P&L result to account 129'; detail := null;
  if v_close.id is null or v_close.closing_pl_entry_id is null then
    status := 'n/a'; expected := null; actual := null;
  else
    select coalesce(max(f.amount) filter (where f.code = 'PD'), 0) into v_a from erp.financial_statement(p_company, p_year, 'pyg') f;
    select coalesce(sum(l.credit - l.debit), 0) into v_b
    from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
    where l.entry_id = v_close.closing_pl_entry_id and g.account_no like '129%';
    status := case when v_a = v_b then 'ok' else 'fail' end; expected := v_a; actual := v_b;
  end if;
  return next;

  -- 5) Apertura del año siguiente = cierre de este, cuenta a cuenta (cierre + apertura = 0)
  code := 'opening_closing'; sort := 50; title := 'La apertura del año siguiente es el cierre de este, cuenta a cuenta';
  title_en := 'Next year''s opening equals this year''s closing, account by account';
  if v_close.id is null or v_close.closing_entry_id is null or v_close.opening_entry_id is null then
    status := 'n/a'; expected := null; actual := null; detail := null;
  else
    select count(*), coalesce(jsonb_agg(x.account_no order by x.account_no) filter (where x.rn <= 20), '[]') into v_n, v_det
    from (select g.account_no, row_number() over (order by g.account_no) rn
          from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
          where l.entry_id in (v_close.closing_entry_id, v_close.opening_entry_id)
          group by g.account_no having sum(l.debit - l.credit) <> 0) x;
    status := case when v_n = 0 then 'ok' else 'fail' end; expected := 0; actual := v_n; detail := v_det;
  end if;
  return next;

  -- 6) Asiento + contraasiento = cero, cuenta a cuenta
  select count(*), coalesce(jsonb_agg(x.entry_no order by x.entry_no) filter (where x.rn <= 20), '[]') into v_n, v_det
  from (select o.entry_no, row_number() over (order by o.entry_no) rn
        from erp.journal_entries r
        join erp.journal_entries o on o.id = r.reversal_of
        where r.company_id = p_company and r.fiscal_year_id = v_fy.id and r.status = 'posted'
          and exists (select 1 from erp.journal_lines l where l.entry_id in (r.id, o.id)
                      group by l.gl_account_id having sum(l.debit - l.credit) <> 0)) x;
  code := 'reversals_zero'; sort := 60; status := case when v_n = 0 then 'ok' else 'fail' end;
  expected := 0; actual := v_n; detail := v_det;
  title := 'Un asiento y su contraasiento suman cero'; title_en := 'An entry and its reversal add up to zero';
  return next;

  -- 7) La línea del tercero de cada factura = total − retención (recibida: Haber · emitida: Debe)
  select count(*), coalesce(jsonb_agg(x.invoice_no order by x.invoice_no) filter (where x.rn <= 20), '[]') into v_n, v_det
  from (select i.invoice_no, row_number() over (order by i.invoice_no) rn
        from erp.invoices i
        join erp.business_partners bp on bp.id = i.partner_id
        where i.company_id = p_company and i.fiscal_year_id = v_fy.id
          -- 0163: los resúmenes de caja y las devoluciones se cobran o se pagan en el acto. Ahí se mira el dinero, lo que
          -- cobra un intermediario, la comisión y el descuadre de caja
          and (select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
               where l.entry_id = i.entry_id
                 and case when i.document_kind = 'daily_summary' or exists (select 1 from erp.sales_returns s where s.invoice_id = i.id) or exists (select 1 from erp.stays s where s.cancel_invoice_id = i.id)
                          then l.gl_account_id = bp.gl_account_id or g.account_no ~ '^(57|44|626|678|778)' or (i.document_kind = 'credit_memo' and g.account_no like '759%') else l.gl_account_id = bp.gl_account_id end)
              <> (i.total_amount - i.withholding_amount - i.retention_amount + i.outlay_amount) * case i.invoice_type when 'sale' then 1 else -1 end) x;
  code := 'invoice_partner'; sort := 70; status := case when v_n = 0 then 'ok' else 'fail' end;
  expected := 0; actual := v_n; detail := v_det;
  title := 'En cada factura, el tercero queda por el total menos la retención';
  title_en := 'In every invoice, the partner is posted at total minus withholding';
  return next;

  -- 8) 472 / 477 de los asientos de las facturas = cuotas del libro registro
  --    477: repercutido de las ventas + recargo de equivalencia + autorrepercusión (ISP, adquisición intracomunitaria)
  --    472: soportado deducible de las compras (con prorrata, solo la parte deducible)
  select coalesce(sum(case when g.account_no like '477%' then l.credit - l.debit else 0 end), 0),
         coalesce(sum(case when g.account_no like '472%' then l.debit - l.credit else 0 end), 0)
    into v_a, v_b
  from erp.invoices i
  join erp.journal_lines l on l.entry_id = i.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where i.company_id = p_company and i.fiscal_year_id = v_fy.id;
  select coalesce(sum(case when r.invoice_type = 'sale' then r.tax_amount + coalesce(r.surcharge_amount, 0)
                           when r.rate_category in ('reverse_charge', 'intra_eu_acquisition') then r.tax_amount
                           else 0 end), 0),
         coalesce(sum(case when r.invoice_type = 'purchase' then r.deductible_amount else 0 end), 0)
    into v_c, v_d
  from erp.v_invoice_register r where r.company_id = p_company and r.fiscal_year = p_year;
  code := 'tax_register'; sort := 80;
  status := case when v_a = v_c and v_b = v_d then 'ok' else 'fail' end;
  expected := v_c + v_d; actual := v_a + v_b;
  detail := jsonb_build_object('ledger_477', v_a, 'register_output', v_c, 'ledger_472', v_b, 'register_input', v_d);
  title := 'Las 472 / 477 de las facturas = las cuotas del libro registro';
  title_en := 'Invoice 472 / 477 postings = the VAT register amounts';
  return next;

  -- 9) Variación de la tesorería = EFE directo = EFE indirecto
  v_cf := erp.cash_flow_check(p_company, p_year);
  v_a := (v_cf->>'cash_change')::numeric;
  v_b := (v_cf->'indirect'->>'total')::numeric;
  v_c := (v_cf->'direct'->>'total')::numeric;
  code := 'cash_flow'; sort := 90; status := case when v_a = v_b and v_a = v_c then 'ok' else 'fail' end;
  expected := v_a; actual := v_b; detail := jsonb_build_object('cash_change', v_a, 'indirect', v_b, 'direct', v_c);
  title := 'Variación de la tesorería (57) = EFE directo = EFE indirecto';
  title_en := 'Change in cash (57) = direct cash flow = indirect cash flow';
  return next;

  -- 10) v0.41.0 · Gasto por impuesto en la contabilidad (630) = el de la declaración contabilizada (corriente + diferido)
  --     Con la regularización, la 129 recibe el resultado antes de impuestos menos ese gasto (invariante 4).
  select (r.result->>'tax_expense')::numeric into v_c from erp.corporate_tax_returns r
  where r.fiscal_year_id = v_fy.id and r.status = 'posted';
  code := 'corporate_tax'; sort := 100;
  if v_c is null then
    status := 'n/a'; expected := null; actual := null; detail := null;
  else
    select coalesce(sum(l.debit - l.credit), 0) into v_a
    from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = p_company and l.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted'
      and e.entry_type not in ('closing_pl', 'closing') and g.account_no like '630%';
    status := case when v_a = v_c then 'ok' else 'fail' end; expected := v_c; actual := v_a;
    detail := jsonb_build_object('ledger_630', v_a, 'return_tax_expense', v_c);
  end if;
  title := 'Gasto por impuesto (630) = el de la declaración del Impuesto sobre Sociedades';
  title_en := 'Income tax expense (630) = the corporate income tax return';
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.chat_tool(p_company uuid, p_year integer, p_tool text, p_args jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  a jsonb := coalesce(p_args, '{}'::jsonb);
  en boolean := coalesce(p_args ->> 'idioma', '') = 'en';
  fy record; r jsonb; f jsonb; v_k text; v_d date; v_desde date; v_hasta date; v_cuenta text; v_limite int; v_texto text; v_tipo text;
  v_n int; v_len int; v_unica text; v_prev boolean; v_nota text; v_card erp.pgc_cards%rowtype; v_name text;
begin
  if p_company is null or not coalesce(erp.can_read(p_company), false) or not coalesce(erp.ai_allowed(p_company), false) then
    raise exception 'chat_denied'; end if;
  if p_tool is null or p_tool not in ('contexto', 'explicar_cuenta', 'saldo_cuenta', 'mayor_cuenta', 'estado_financiero', 'ratios', 'flash_del_dia', 'buscar_asientos', 'real_contra_presupuesto', 'impuestos') then
    raise exception 'chat_unknown_tool'; end if;
  if jsonb_typeof(a) <> 'object' then raise exception 'chat_bad_args' using detail = 'args: object'; end if;
  select y.year::int as year, y.starting_date, y.ending_date, y.status into fy from erp.fiscal_years y where y.company_id = p_company and y.year = p_year;
  if fy.year is null then raise exception 'chat_bad_args' using detail = 'ejercicio: ' || coalesce(p_year::text, '—'); end if;

  -- ----- Lo que llega del modelo no es de fiar: se comprueba todo -----
  foreach v_k in array array['fecha', 'desde', 'hasta'] loop
    if nullif(a ->> v_k, '') is not null then
      if a ->> v_k !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'chat_bad_args' using detail = v_k || ': AAAA-MM-DD'; end if;
      begin v_d := (a ->> v_k)::date;
      exception when others then raise exception 'chat_bad_args' using detail = v_k || ': AAAA-MM-DD'; end;
      if v_d not between fy.starting_date and fy.ending_date then
        raise exception 'chat_bad_args' using detail = format('%s: %s … %s', v_k, fy.starting_date, fy.ending_date); end if;
    end if;
  end loop;
  v_d := nullif(a ->> 'fecha', '')::date; v_desde := nullif(a ->> 'desde', '')::date; v_hasta := nullif(a ->> 'hasta', '')::date;
  if v_desde > v_hasta then raise exception 'chat_bad_args' using detail = 'desde > hasta'; end if;
  if p_tool in ('explicar_cuenta', 'saldo_cuenta', 'mayor_cuenta') then
    v_cuenta := a ->> 'cuenta';
    if coalesce(v_cuenta, '') !~ (case p_tool when 'explicar_cuenta' then '^[0-9]{3,4}$' else '^[0-9]{1,10}$' end) then
      raise exception 'chat_bad_args' using detail = case p_tool when 'explicar_cuenta' then 'cuenta: 3-4 cifras' else 'cuenta: 1-10 cifras' end; end if;
  end if;
  if p_tool in ('mayor_cuenta', 'buscar_asientos') then
    v_n := case p_tool when 'mayor_cuenta' then 30 else 20 end;
    if nullif(a ->> 'limite', '') is null then v_limite := v_n;
    elsif a ->> 'limite' !~ '^[0-9]{1,4}$' or (a ->> 'limite')::int not between 1 and v_n then
      raise exception 'chat_bad_args' using detail = 'limite: 1-' || v_n;
    else v_limite := (a ->> 'limite')::int; end if;
  end if;

  case p_tool
  when 'contexto' then
    select jsonb_build_object('empresa', c.name, 'actividad', c.industry, 'impuesto', case c.tax_territory when 'canary_islands' then 'IGIC' else 'IVA' end,
             'ejercicio', fy.year, 'desde', fy.starting_date, 'hasta', fy.ending_date, 'cerrado', fy.status <> 'open',
             'ultimo_asiento', (select max(e.posting_date) from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
                                where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type = 'normal'),
             'dia_flash', erp.flash_default_date(p_company),
             'ejercicios', (select jsonb_agg(jsonb_build_object('ejercicio', y.year, 'desde', y.starting_date, 'hasta', y.ending_date) order by y.year)
                            from erp.fiscal_years y where y.company_id = p_company),
             'fuente', case when en then 'Company data' else 'Ficha de la empresa' end, 'pantalla', '') into r
    from erp.companies c where c.id = p_company;

  when 'explicar_cuenta' then
    select * into v_card from erp.pgc_cards k where k.code in (v_cuenta, left(v_cuenta, 3)) order by length(k.code) desc limit 1;
    v_name := coalesce(case when en then (select t.name_en from erp.coa_template t where t.account_no = v_cuenta) end,
                       (select g.name from erp.pgc_accounts g where g.account = v_cuenta), (select t.name from erp.coa_template t where t.account_no = v_cuenta));
    if v_name is null and v_card.code is distinct from v_cuenta then raise exception 'chat_bad_args' using detail = 'cuenta: no está en el PGC PYMES'; end if;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', v_name,
      'grupo', (select s.grp || ' ' || s.name from erp.pgc_groups s where s.grp = left(v_cuenta, 1)),
      'subgrupo', (select s.subgroup || ' ' || s.name from erp.pgc_subgroups s where s.subgroup = left(v_cuenta, 2)),
      'para_que_sirve', v_card.usage, 'al_debe', v_card.debits, 'al_haber', v_card.credits, 'saldo_normal', v_card.balance, 'ojo', nullif(v_card.warning, ''),
      'en_las_cuentas_anuales', (select jsonb_agg(distinct l) from erp.pgc_accounts g, jsonb_array_elements_text(g.statement_lines) l where g.account like v_cuenta || '%'),
      'validacion', case when v_card.code is not null and not v_card.validated then case when en then 'pending validation' else 'pendiente de validar' end end,
      'fuente', case when en then 'Chart of accounts card ' else 'Ficha del plan contable, cuenta ' end
        || case when v_card.code <> v_cuenta then v_card.code || case when en then ', the general one for ' else ', la general de la ' end else '' end || v_cuenta, 'pantalla', 'pgc/' || v_cuenta));
    -- los números de norma no salen nunca por el chat
    r := regexp_replace(regexp_replace(r::text, '\s*\([^()]*NRV[^()]*\)', '', 'g'), '(la )?NRV\s*\d+\S*', 'el PGC', 'g')::jsonb;

  when 'saldo_cuenta' then
    select count(*), coalesce(jsonb_agg(jsonb_build_object('cuenta', t.account_no, 'nombre', case when en then coalesce(t.name_en, t.name) else t.name end,
             'saldo', abs(t.s), 'lado', case when t.s > 0 then 'deudor' when t.s < 0 then 'acreedor' else 'cero' end) order by abs(t.s) desc, t.account_no) , '[]'::jsonb),
           jsonb_build_object('debe', coalesce(sum(t.total_debit), 0), 'haber', coalesce(sum(t.total_credit), 0),
             'saldo', abs(coalesce(sum(t.s), 0)), 'lado', case when sum(t.s) > 0 then 'deudor' when sum(t.s) < 0 then 'acreedor' else 'cero' end)
             || case when sum(t.debit_balance) > 0 and sum(t.credit_balance) > 0 then
                  jsonb_build_object('suma_saldos_deudores', sum(t.debit_balance), 'suma_saldos_acreedores', sum(t.credit_balance)) else '{}'::jsonb end,
           case when count(*) = 1 then min(t.account_no) end
      into v_n, f, r, v_unica
    from (select b.*, b.debit_balance - b.credit_balance as s from erp.trial_balance(p_company, p_year, null, v_d) b where b.account_no like v_cuenta || '%') t;
    v_name := coalesce((select case when en then coalesce(g.name_en, g.name) else g.name end from erp.gl_accounts g where g.company_id = p_company and g.account_no = v_cuenta),
      case when en then (select t.name_en from erp.coa_template t where t.account_no = v_cuenta) end, (select t.name from erp.coa_template t where t.account_no = v_cuenta),
      (select g.name from erp.pgc_accounts g where g.account = v_cuenta), (select s.name from erp.pgc_subgroups s where s.subgroup = v_cuenta), (select s.name from erp.pgc_groups s where s.grp = v_cuenta));
    v_nota := case when v_n = 0 and v_name is null then case when en then 'This account does not exist in the company. Try fewer digits.' else 'Esa cuenta no existe en la empresa. Prueba con menos cifras.' end
      when v_n = 0 then case when en then 'No entries in this account up to that date.' else 'Esta cuenta no tiene movimientos hasta esa fecha.' end
      when left(v_cuenta, 1) in ('6', '7') and exists (select 1 from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
             where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type = 'closing_pl' and e.posting_date <= coalesce(v_d, fy.ending_date))
        then case when en then 'The year is closed: the closing entry sets income and expenses to zero. For the figure of the year use estado_financiero with tipo pyg, or a date before the closing.'
             else 'El ejercicio está regularizado: el asiento de cierre deja a cero los ingresos y los gastos. Para la cifra del año, usa estado_financiero con tipo pyg o una fecha anterior al cierre.' end end;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', v_name, 'hasta', coalesce(v_d, fy.ending_date)) || r || jsonb_build_object(
      'saldo_normal', (select k.balance from erp.pgc_cards k where k.code in (left(v_cuenta, 4), left(v_cuenta, 3)) order by length(k.code) desc limit 1),
      'nota', v_nota, 'cuentas', v_n, 'filas', case when v_unica = v_cuenta then null else f end,
      'fuente', format(case when en then 'Trial balance, account %s, %s' else 'Sumas y saldos, cuenta %s, %s' end, v_cuenta, coalesce(to_char(v_d, 'DD/MM/YYYY'), p_year::text)),
      'pantalla', coalesce('reports/mayor/' || v_unica || '/' || p_year, 'reports')));

  when 'mayor_cuenta' then
    select count(*), case when count(*) = 1 then min(g.account_no) end into v_n, v_unica from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like v_cuenta || '%'
      and exists (select 1 from erp.journal_lines l where l.company_id = p_company and l.gl_account_id = g.id);
    if v_n > 40 then raise exception 'chat_bad_args' using detail = 'cuenta: más cifras (hay ' || v_n || ' cuentas)'; end if;
    with m as materialized (
      select g.account_no, g.name, l.posting_date, l.entry_no, l.document_no, l.description, l.debit, l.credit, l.ord
      from erp.gl_accounts g, lateral erp.general_ledger(p_company, p_year, g.account_no, v_hasta) with ordinality l(posting_date, entry_no, document_no, description, debit, credit, running_balance, ord)
      where g.company_id = p_company and g.account_type = 'posting' and g.account_no like v_cuenta || '%'
        and exists (select 1 from erp.journal_lines x where x.company_id = p_company and x.gl_account_id = g.id)),
    p as (select * from m where v_desde is null or m.posting_date >= v_desde),
    u as (select * from p order by p.posting_date desc, p.entry_no desc nulls first, p.account_no, p.ord desc limit v_limite)
    select (select count(*) from p), jsonb_build_object('saldo_inicial', (select coalesce(sum(m.debit - m.credit), 0) from m where m.posting_date < v_desde),
             'debe', (select coalesce(sum(p.debit), 0) from p), 'haber', (select coalesce(sum(p.credit), 0) from p),
             'saldo_final', (select coalesce(sum(m.debit - m.credit), 0) from m)),
           coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('fecha', u.posting_date, 'asiento', u.entry_no, 'cuenta', nullif(u.account_no, v_cuenta), 'documento', nullif(u.document_no, ''),
             'concepto', left(u.description, 120), 'debe', nullif(u.debit, 0), 'haber', nullif(u.credit, 0))) order by u.posting_date desc, u.entry_no desc nulls first, u.account_no, u.ord desc) from u), '[]'::jsonb)
      into v_n, r, f;
    v_nota := case when exists (select 1 from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
             where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type in ('closing', 'closing_pl') and e.posting_date <= coalesce(v_hasta, fy.ending_date))
      then case when en then 'It includes the year-end closing entries, which leave accounts at zero.' else 'Incluye los asientos de cierre del ejercicio, que dejan las cuentas a cero.' end end;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', coalesce((select g.name from erp.gl_accounts g where g.company_id = p_company and g.account_no = v_cuenta),
        (select t.name from erp.coa_template t where t.account_no = v_cuenta), (select g.name from erp.pgc_accounts g where g.account = v_cuenta)),
      'desde', coalesce(v_desde, fy.starting_date), 'hasta', coalesce(v_hasta, fy.ending_date)) || r || jsonb_build_object(
      'saldos', case when en then 'positive = debit, negative = credit' else 'positivo = deudor, negativo = acreedor' end, 'movimientos', v_n, 'orden', case when en then 'newest first' else 'del más nuevo al más antiguo' end,
      'nota', v_nota, 'filas', f, 'truncated', case when v_n > jsonb_array_length(f) then true end,
      'fuente', format(case when en then 'General ledger, account %s, %s' else 'Libro mayor, cuenta %s, %s' end, v_cuenta, p_year),
      'pantalla', coalesce('reports/mayor/' || v_unica || '/' || p_year, 'reports')));

  when 'estado_financiero' then
    v_tipo := a ->> 'tipo';
    if v_tipo is null or v_tipo not in ('balance', 'pyg') then raise exception 'chat_bad_args' using detail = 'tipo: balance, pyg'; end if;
    v_prev := exists (select 1 from erp.fiscal_years y where y.company_id = p_company and y.year = p_year - 1);
    -- si hubiera más de 40 líneas, primero se quitan las de más detalle
    with s as (select x.*, row_number() over (order by x.level, x.sort) as orden from erp.financial_statement(p_company, p_year, v_tipo, v_d) x
               where x.amount <> 0 or (v_prev and coalesce(x.amount_prev, 0) <> 0))
    select (select count(*) from s), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('linea', case when en then coalesce(s.label_en, s.label) else s.label end, 'nivel', s.level,
             'importe', s.amount, 'anterior', case when v_prev then s.amount_prev end)) order by s.sort), '[]'::jsonb) into v_n, f
    from s where s.orden <= 40;
    r := jsonb_strip_nulls(jsonb_build_object('estado', v_tipo, 'ejercicio', p_year, 'hasta', coalesce(v_d, fy.ending_date), 'modelo', 'PYMES',
      'ejercicio_anterior', case when v_prev then p_year - 1 end,
      'nota', case when not v_prev then case when en then 'There is no previous year in this company.' else 'Esta empresa no tiene ejercicio anterior.' end end,
      'partida_vii', case when v_tipo = 'balance' then (select case when (q.b ->> 'prior')::numeric <> 0 then jsonb_build_object('total', q.b -> 'total', 'del_ejercicio', q.b -> 'current', 'de_anteriores_sin_aplicar', q.b -> 'prior',
        'nota', case when en then 'Line VII of equity adds the profit of this year and the profit of previous years that has not been applied yet. The profit of the year is del_ejercicio, the same as in the income statement.'
                     else 'La partida VII suma el resultado de este ejercicio y el de ejercicios anteriores que aún no se ha aplicado. El resultado del ejercicio es del_ejercicio, el mismo de la cuenta de resultados.' end) end
        from (select erp.result_breakdown(p_company, p_year, v_d) as b) q) end,   -- 0163
      'filas', f, 'truncated', case when v_n > 40 then true end,
      'fuente', case v_tipo when 'balance' then case when en then 'Balance sheet, ' else 'Balance de situación, ' end else case when en then 'Income statement, ' else 'Cuenta de resultados, ' end end
        || coalesce(to_char(v_d, 'DD/MM/YYYY'), p_year::text),
      'pantalla', v_tipo || '/' || coalesce(v_d::text, p_year::text)));

  when 'ratios' then
    v_prev := exists (select 1 from erp.fiscal_years y where y.company_id = p_company and y.year = p_year - 1);
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('ratio', case when en then x.label_en else x.label end, 'valor', erp.ai_ratio_value(x.value, x.unit),
             'unidad', case x.unit when 'pct' then '%' when 'eur' then '€' when 'days' then case when en then 'days' else 'días' end end,
             'anterior', case when v_prev then erp.ai_ratio_value(x.value_prev, x.unit) end, 'formula', case when en then x.formula_en else x.formula end,
             'numerador', case when x.unit <> 'days' and x.den is not null then x.num end, 'denominador', case when x.unit <> 'days' then x.den end,   -- en días el numerador lleva ya × 365
             'minimo', erp.ai_ratio_value(x.ref_min, x.unit), 'maximo', erp.ai_ratio_value(x.ref_max, x.unit),
             'estado', case x.status when 'ok' then case when en then 'in range' else 'en zona' end when 'low' then case when en then 'low' else 'bajo' end when 'high' then case when en then 'high' else 'alto' end end)) order by x.sort), '[]'::jsonb)
      into f from erp.financial_ratios(p_company, p_year) x;
    r := jsonb_strip_nulls(jsonb_build_object('ejercicio', p_year, 'nota', case when en then 'minimo and maximo are a general guide, not a rule.' else 'minimo y maximo son una guía general, no una norma.' end, 'filas', f,
      'fuente', 'Ratios, ' || p_year, 'pantalla', 'ratios/' || p_year));

  when 'flash_del_dia' then
    v_d := coalesce(v_d, erp.flash_default_date(p_company));
    begin
      f := erp.daily_flash(p_company, v_d);
      v_nota := null;
    exception when raise_exception then f := null; v_nota := sqlerrm; end;   -- sin plan o sin días de trabajo: se dice, no falla
    if f is null or jsonb_typeof(f -> 'metrics') is distinct from 'array' then
      r := jsonb_build_object('fecha', v_d, 'sin_datos', true, 'motivo', coalesce(v_nota, case when en then 'There is no daily plan.' else 'No hay plan diario.' end));
    else
      r := erp.flash_cascade(p_company, v_d);
      select jsonb_build_object('fecha', v_d, 'datos_hasta', f -> 'data_date', 'dias_hechos', f #> '{days,done}', 'dias_que_quedan', f #> '{days,left}',
               'como_leerlo', case when en then 'avance = % of the plan to date; causes in euros' else 'avance = % del plan hasta ayer (o del mes, si no hay ritmo); causas en euros' end,
               'filas', coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                 'medida', case when en then m.v ->> 'label_en' else case m.v ->> 'metric' when 'boxes' then 'Cajas de ' when 'sales' then 'Ventas de ' when 'shrinkage' then 'Mermas de ' when 'orders' then 'Pedidos: '
                             when 'return_rate' then 'Devoluciones: ' when 'grade_hours' then 'Horas: ' when 'realization' then 'Cobrado sobre la tarifa: ' when 'expected_cost' then 'Coste previsto: '
                             when 'incurred' then 'Gastado hasta ahora: ' else '' end || (m.v ->> 'label') end,
                 'unidad', case m.v ->> 'unit' when 'box' then 'cajas' when 'night' then 'noches' when 'order' then 'pedidos' when 'ticket' then 'tiques' when 'unit' then 'uds.' when 'pct' then '%'
                             when 'eur' then '€' when 'eur_unit' then '€' else m.v ->> 'unit' end,
                 'semaforo', case m.v ->> 'light' when 'red' then 'rojo' when 'amber' then 'ámbar' when 'green' then 'verde' else 'sin datos' end,
                 'es_coste', case when m.v ->> 'direction' = 'down' then true end,
                 'plan_mes', round((m.v ->> 'plan')::numeric, 2), 'real', round((m.v ->> 'actual')::numeric, 2), 'plan_hasta_ayer', m.v #> '{pace,to_date}', 'avance', m.v -> 'ratio',
                 'ritmo_al_dia', m.v #> '{pace,pace}', 'necesario_al_dia', m.v #> '{pace,needed}', 'fin_de_mes_a_este_ritmo', m.v #> '{pace,at_pace}',
                 'causas', (select jsonb_agg(jsonb_build_object('causa', case k.v ->> 'cause' when 'volume' then 'volumen' when 'sale_price' then 'precio de venta' when 'productivity' then 'productividad'
                                when 'rate' then 'tarifa' when 'quantity' then 'cantidad' when 'price' then 'precio' when 'spending' then 'gasto' when 'spent' then 'gastado' when 'committed' then 'comprometido'
                                when 'month_plan' then 'plan del mes' when 'tickets' then 'número de tiques' when 'ticket_value' then 'tique medio' when 'discount' then 'descuento' when 'revision' then 'revisión del coste'
                                when 'rhythm' then 'ritmo de la obra' when 'customer' then 'cliente' else k.v ->> 'cause' end, 'euros', k.v -> 'amount') order by k.n)
                            from jsonb_array_elements(r -> 'metrics') c, jsonb_array_elements(c -> 'causes') with ordinality k(v, n)
                            where c ->> 'metric' = m.v ->> 'metric' and c ->> 'item' = m.v ->> 'item' and (k.v ->> 'amount')::numeric <> 0 and m.v ->> 'light' in ('red', 'amber') and k.n <= 5))) order by m.n), '[]'::jsonb)) into r
      from jsonb_array_elements(f -> 'metrics') with ordinality m(v, n);
    end if;
    r := r || jsonb_build_object('fuente', case when en then 'Today, ' else 'Hoy (flash), ' end || to_char(v_d, 'DD/MM/YYYY'), 'pantalla', 'today/' || v_d);

  when 'real_contra_presupuesto' then   -- v1.16.0 · ADR 0128
    if nullif(a ->> 'mes', '') is not null then
      if a ->> 'mes' !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'chat_bad_args' using detail = 'mes: AAAA-MM'; end if;
      v_d := (a ->> 'mes' || '-01')::date;
      if v_d not between date_trunc('month', fy.starting_date)::date and fy.ending_date then
        raise exception 'chat_bad_args' using detail = format('mes: %s … %s', to_char(fy.starting_date, 'YYYY-MM'), to_char(fy.ending_date, 'YYYY-MM')); end if;
    else
      -- sin mes, el que abre la pantalla; si es de otro ejercicio, el último del que se pide
      v_d := erp.usali_month(p_company, null);
      if v_d not between date_trunc('month', fy.starting_date)::date and fy.ending_date then v_d := date_trunc('month', fy.ending_date)::date; end if;
    end if;
    v_tipo := coalesce(nullif(a ->> 'periodo', ''), 'mes');
    if v_tipo not in ('mes', 'acumulado') then raise exception 'chat_bad_args' using detail = 'periodo: mes, acumulado'; end if;
    r := erp.chat_departments(p_company, v_d, v_tipo = 'acumulado', en);

  when 'buscar_asientos' then
    v_texto := btrim(coalesce(a ->> 'texto', ''));
    if length(v_texto) not between 2 and 60 then raise exception 'chat_bad_args' using detail = 'texto: 2-60'; end if;
    -- sin distinguir tildes ni mayúsculas; «%» y «_» son letras normales
    v_k := '%' || replace(replace(replace(translate(lower(v_texto), 'áéíóúü', 'aeiouu'), '\', '\\'), '%', '\%'), '_', '\_') || '%';
    -- da lo mismo que entries_list (lo comprueba la fase 133), pero primero filtra y solo suma las líneas de lo que enseña: con 43.000
    -- asientos, entries_list entera tarda casi 4 segundos
    with e as materialized (select j.id, j.entry_no, j.posting_date, j.description, j.document_no from erp.journal_entries j
      where j.company_id = p_company and j.status = 'posted' and j.posting_date between coalesce(v_desde, fy.starting_date) and coalesce(v_hasta, fy.ending_date)
        and translate(lower(coalesce(j.description, '') || ' ' || coalesce(j.document_no, '')), 'áéíóúü', 'aeiouu') like v_k)
    select (select count(*) from e), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('asiento', u.entry_no, 'fecha', u.posting_date, 'concepto', left(u.description, 140), 'documento', nullif(u.document_no, ''),
             'importe', (select sum(l.debit) from erp.journal_lines l where l.entry_id = u.id))) order by u.posting_date desc, u.entry_no desc), '[]'::jsonb) into v_n, f
    from (select * from e order by e.posting_date desc, e.entry_no desc limit v_limite) u;
    r := jsonb_strip_nulls(jsonb_build_object('texto', v_texto, 'desde', coalesce(v_desde, fy.starting_date), 'hasta', coalesce(v_hasta, fy.ending_date), 'encontrados', v_n, 'filas', f,
      'truncated', case when v_n > jsonb_array_length(f) then true end,
      'fuente', case when en then 'Journal entries, ' else 'Asientos, ' end || p_year, 'pantalla', 'entries'));
  when 'impuestos' then
    -- sin fecha, el último día con asientos y no el fin del ejercicio: si el año va por la mitad, lo que aún está en plazo saldría vencido
    v_d := coalesce(v_d, (select max(e.posting_date) from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
                          where e.company_id = p_company and y.year = p_year and e.status = 'posted'), fy.starting_date);
    r := erp.chat_taxes(p_company, p_year, v_d, en);
  end case;

  -- ----- Lo que no cabe se recorta por el final, y se dice -----
  if jsonb_typeof(r -> 'filas') = 'array' then
    v_len := length((r - 'filas')::text) + 30;
    select coalesce(jsonb_agg(x.v order by x.n), '[]'::jsonb) into f
    from (select t.v, t.n, sum(length(t.v::text) + 2) over (order by t.n) as acumulado from jsonb_array_elements(r -> 'filas') with ordinality t(v, n)) x
    where x.n <= 40 and x.acumulado <= 6000 - v_len;
    if jsonb_array_length(f) < jsonb_array_length(r -> 'filas') then r := r || jsonb_build_object('truncated', true); end if;
    r := jsonb_set(r, '{filas}', f);
  end if;
  return r;
end $function$
;

-- ---------- Permisos ----------
revoke execute on function erp.valid_eu_vat(text), erp.eu_nature(text, text, text), erp.eu_nature_of(uuid, text), erp.eu_supply_date(date, date, date),
  erp.invoice_advance_for(jsonb), erp.eu_line_waits(jsonb, text, uuid), erp.form_349_ops(uuid), erp.form_349_periods(uuid, integer),
  erp.form_349_at(uuid, date, date), erp.result_breakdown(uuid, integer, date, boolean) from public, anon;
grant execute on function erp.valid_eu_vat(text), erp.eu_nature(text, text, text), erp.eu_nature_of(uuid, text), erp.eu_supply_date(date, date, date),
  erp.invoice_advance_for(jsonb), erp.eu_line_waits(jsonb, text, uuid), erp.form_349_ops(uuid), erp.form_349_periods(uuid, integer),
  erp.form_349_at(uuid, date, date), erp.result_breakdown(uuid, integer, date, boolean) to authenticated;
