-- =====================================================================
-- 0162 · v1.21.7 · PRORRATA: lo que confirmó la auditoría externa 04B (ADR 0138)
-- ---------------------------------------------------------------------
--   1. El impuesto que no se deduce se reparte entre las cuentas de la compra, con el mismo redondeo que el almacén.
--      También en recargo de equivalencia, en los anticipos que se descuentan y en el coste de un activo.
--   2. El cuarto trimestre no se liquida con la prorrata sin regularizar o desactualizada. Sin ventas, se mantiene la provisional.
--   3. Los modelos 303, 390, 420 y 425 llevan la base entera.
--   4. Lopi recibe la cuota soportada, la parte deducible y la que no lo es.
-- No cambia nada de lo ya registrado. Va después de la 0161. Pruebas: fase 144. Re-ejecutable.
-- =====================================================================

alter table erp.invoice_tax_lines add column if not exists advance_cost numeric(15,2) not null default 0;
comment on column erp.invoice_tax_lines.advance_cost is 'Non-deductible tax that leaves the advance account and becomes cost when the advance is deducted (ADR 0138)';

-- ---------- Reparto del impuesto no deducible entre las cuentas de una factura ----------
-- En proporción a la base de cada línea, con redondeo acumulado. Las líneas que descuentan un anticipo no reciben nada, salvo que no haya otras.
create or replace function erp.nondeductible_split(p_work jsonb, p_code text, p_amount numeric, p_whole boolean)
returns table(gl_account_id uuid, share numeric) language sql immutable set search_path to 'erp', 'public' as $$
  with w as (select x.n, x.gl_account_id, x.sign * x.amount as amt, coalesce(x.adv, false) as adv
             from jsonb_to_recordset(p_work) as x(n int, gl_account_id uuid, tax_code text, sign int, amount numeric, adv boolean) where x.tax_code = p_code),
  c as (select w.*, sum(w.amt) over (order by w.n) as cum, sum(w.amt) over () as tot, row_number() over (order by w.n) as rn
        from w where not w.adv or not exists (select 1 from w z where not z.adv)),
  s as (select c.n, c.gl_account_id, case when p_whole or c.tot = 0 then case when c.rn = 1 then p_amount else 0 end
                                          else round(p_amount * c.cum / c.tot, 2) - round(p_amount * (c.cum - c.amt) / c.tot, 2) end as share from c)
  select s.gl_account_id, sum(s.share) from s group by s.gl_account_id having sum(s.share) <> 0 order by min(s.n);
$$;
comment on function erp.nondeductible_split(jsonb, text, numeric, boolean) is 'Shares the non-deductible tax of one tax code among the accounts of a purchase (ADR 0138)';

-- ---------- Cuánto impuesto no deducible sale de un anticipo al descontar p_amount ----------
-- En negativo, lo que vuelve al rectificar. El último descuento se lleva todo lo que queda.
create or replace function erp.advance_nondeductible(p_invoice uuid, p_code text, p_amount numeric)
returns numeric language sql stable set search_path to 'erp', 'public' as $$
  with a as (select t.tax_base as base, t.tax_amount + coalesce(t.surcharge_amount, 0) - coalesce(t.deductible_amount, 0) as nd
             from erp.invoice_tax_lines t join erp.invoices i on i.id = t.invoice_id and i.invoice_type = 'purchase' where t.invoice_id = p_invoice and t.tax_code = p_code),
  k as (select coalesce(sum(-t.tax_base), 0) as base, coalesce(-sum(t.tax_amount + coalesce(t.surcharge_amount, 0) - coalesce(t.deductible_amount, 0)), 0) as nd
        from erp.invoice_tax_lines t join erp.invoices c on c.id = t.invoice_id where c.corrected_invoice_id = p_invoice and c.document_kind = 'credit_memo' and t.tax_code = p_code),
  d as (select coalesce(-sum(l.sign * l.amount), 0) as used from erp.invoice_lines l where l.advance_invoice_id = p_invoice and l.tax_code = p_code)
  select coalesce((select case when d.used + p_amount + k.base >= a.base - 0.005 then a.nd - k.nd else round(a.nd * (d.used + p_amount) / a.base, 2) end
                        - case when d.used + k.base >= a.base - 0.005 then a.nd - k.nd else round(a.nd * d.used / a.base, 2) end
                   from a, k, d where a.nd <> 0 and a.base > 0), 0);
$$;
comment on function erp.advance_nondeductible(uuid, text, numeric) is 'Non-deductible tax that leaves a vendor advance when an amount of it is deducted (ADR 0138)';

-- ---------- El coste de cada línea de compra, con su parte no deducible ----------
create or replace view erp.v_invoice_line_costs with (security_invoker = true) as
with l as (
  select il.company_id, il.invoice_id, il.line_no, il.tax_code, il.sign * il.amount as amt, il.advance_invoice_id is not null as adv,
         bool_and(il.advance_invoice_id is not null) over (partition by il.invoice_id, il.tax_code) as all_adv
  from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id and i.invoice_type = 'purchase'
), c as (
  select l.*, sum(l.amt) over (partition by l.invoice_id, l.tax_code order by l.line_no) as cum, sum(l.amt) over (partition by l.invoice_id, l.tax_code) as tot,
         row_number() over (partition by l.invoice_id, l.tax_code order by l.line_no) as rn
  from l where not l.adv or l.all_adv
)
select c.company_id, c.invoice_id, c.line_no,
       case when c.tot = 0 then case when c.rn = 1 then n.tax + n.sur + n.adv else 0 end
            else round(n.tax * c.cum / c.tot, 2) - round(n.tax * (c.cum - c.amt) / c.tot, 2)
               + round(n.sur * c.cum / c.tot, 2) - round(n.sur * (c.cum - c.amt) / c.tot, 2)
               + round(n.adv * c.cum / c.tot, 2) - round(n.adv * (c.cum - c.amt) / c.tot, 2) end as nondeductible
from c join lateral (select t.tax_amount - coalesce(t.deductible_amount, 0) as tax, coalesce(t.surcharge_amount, 0) as sur, t.advance_cost as adv
                     from erp.invoice_tax_lines t where t.invoice_id = c.invoice_id and t.tax_code = c.tax_code) n on n.tax <> 0 or n.sur <> 0 or n.adv <> 0;
comment on view erp.v_invoice_line_costs is 'Non-deductible tax that is part of the cost of each purchase line (ADR 0138)';
revoke all on erp.v_invoice_line_costs from public, anon;
grant select on erp.v_invoice_line_costs to authenticated;

-- El almacén usa el mismo reparto que la contabilidad
create or replace function erp.stock_line_nondeductible(p_invoice uuid, p_line integer)
returns numeric language sql stable security definer set search_path to 'erp', 'public' as $$
  select coalesce((select c.nondeductible from erp.v_invoice_line_costs c where c.invoice_id = p_invoice and c.line_no = p_line), 0);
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
  v_whole     boolean := coalesce(current_setting('erp.loan_engine', true), '') = 'on';   -- 0162: la cuota de un leasing, como antes
  u           record;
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
           sum(w.sign * w.amount) as base,
           (array_agg(w.in_acc))[1] as in_acc, (array_agg(w.out_acc))[1] as out_acc, (array_agg(w.re_acc))[1] as re_acc
    from jsonb_to_recordset(v_work) as w(n int, tax_code text, rate numeric, re_pct numeric, cat text, ttype text, sign int,
                                         amount numeric, in_acc uuid, out_acc uuid, re_acc uuid, gl_account_id uuid)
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

  -- 0162: los impuestos van antes que las líneas, porque el coste de un activo necesita su parte no deducible
  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, surcharge_amount, deductible,
                                     deductible_amount, advance_cost)
  select v_inv, v_company, x.tax_code, x.tax_base, x.tax_amount, x.surcharge_amount, x.deductible,
         case when v_type = 'purchase' then x.deductible_amount else 0 end, x.advance_cost
  from jsonb_to_recordset(v_taxes) as x(tax_code text, tax_base numeric, tax_amount numeric, surcharge_amount numeric,
                                        deductible boolean, deductible_amount numeric, advance_cost numeric);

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

CREATE OR REPLACE FUNCTION erp.tg_invoice_line_asset_cost()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_inv erp.invoices; a erp.fixed_assets; v_delta numeric;
begin
  if coalesce(current_setting('erp.deleting_company', true), '') = 'on' then return new; end if;
  select * into v_inv from erp.invoices where id = new.invoice_id;
  if v_inv.document_kind <> 'credit_memo' or v_inv.invoice_type <> 'purchase' or v_inv.corrected_invoice_id is null then return new; end if;
  select * into a from erp.fixed_assets x
  where x.invoice_id = v_inv.corrected_invoice_id and x.asset_account_id = new.gl_account_id
  order by x.code limit 1;
  if not found then return new; end if;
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
end $function$
;

CREATE OR REPLACE FUNCTION erp.tax_form_lines(p_company uuid, p_tax_type text, p_from date, p_to date)
 RETURNS TABLE(kind text, rate numeric, base numeric, quota numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with t as (   -- cada línea de impuesto de las facturas del periodo
    select r.*, i.id as inv_id
    from erp.v_invoice_register r join erp.invoices i on i.id = r.invoice_id
    where r.company_id = p_company and r.tax_type = p_tax_type and r.posting_date between p_from and p_to
  ),
  cls as (      -- clase de cada línea de la factura: inversión · servicio · bienes (por su cuenta y su importe)
    select l.invoice_id, l.tax_code,
           case when g.account_no ~ '^2[12]' and l.amount >= 3005.06 then 'inv'
                when g.account_no ~ '^62' then 'serv' else 'cur' end as cl,
           sum(l.amount * l.sign) as amt
    from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id
    where l.company_id = p_company and l.invoice_id in (select inv_id from t)
    group by 1, 2, 3
  ),
  split as (    -- la base de cada clase y su parte de la cuota (la última clase se lleva el redondeo)
    select t.*, c.cl, c.amt,
           case when t.tax_base = 0 then 0 else round(t.tax_amount * c.amt / t.tax_base, 2) end as q,
           case when t.tax_base = 0 then 0 else round(t.deductible_amount * c.amt / t.tax_base, 2) end as dq,
           row_number() over (partition by t.invoice_id, t.tax_code order by c.cl desc) as rn,
           count(*) over (partition by t.invoice_id, t.tax_code) as n,
           sum(case when t.tax_base = 0 then 0 else round(t.tax_amount * c.amt / t.tax_base, 2) end)
             over (partition by t.invoice_id, t.tax_code) as q_sum,
           sum(case when t.tax_base = 0 then 0 else round(t.deductible_amount * c.amt / t.tax_base, 2) end)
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
  select case t.rate_category when 'intra_eu' then 'info_eu' when 'export' then 'info_exp' when 'not_subject' then 'info_ns'
                              when 'exempt' then 'info_exempt' when 'reverse_charge_sale' then 'info_isp' else 'info_re_retail' end, t.rate_pct, t.tax_base, 0
  from t where t.invoice_type = 'sale' and t.rate_category in ('intra_eu', 'export', 'not_subject', 'exempt', 'retail_surcharge', 'reverse_charge_sale')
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
    and r.rate_category <> 'retail_surcharge';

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
    select coalesce(sum(round(r.tax_amount * k.base / r.tax_base, 2)), 0), coalesce(sum(round(r.deductible_amount * k.base / r.tax_base, 2)), 0)
      into v_inv_tax, v_inv_ded
    from erp.v_invoice_register r
    cross join lateral (select sum(l.sign * l.amount) as base from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id
                        where l.invoice_id = r.invoice_id and l.tax_code = r.tax_code and g.account_no ~ '^2[12]' and l.amount >= 3005.06) k
    where r.company_id = p_company and r.tax_type = p_tax_type and r.fiscal_year = p_year and r.invoice_type = 'purchase' and r.tax_base <> 0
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

CREATE OR REPLACE FUNCTION erp.set_pro_rata(p_company uuid, p_tax_type text, p_year integer, p_pct numeric)
 RETURNS void
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
begin
  if not erp.is_admin(p_company) then
    raise exception 'Only the company admin can set the pro rata';
  end if;
  if exists (select 1 from erp.pro_rata where company_id = p_company and tax_type = p_tax_type and year = p_year
             and (entry_id is not null or regularized_at is not null)) then   -- 0162: también con ajuste cero
    raise exception 'The % pro rata of % is already regularized: undo the regularization first', p_tax_type, p_year;
  end if;
  if (select vat_regime from erp.companies where id = p_company) = 'equivalence_surcharge' then
    raise exception 'A retailer under the equivalence surcharge does not apply the pro rata';
  end if;
  perform set_config('erp.pro_rata_engine', 'on', true);
  if p_pct is null then
    delete from erp.pro_rata where company_id = p_company and tax_type = p_tax_type and year = p_year;
  else
    insert into erp.pro_rata (company_id, tax_type, year, provisional_pct)
    values (p_company, p_tax_type, p_year, p_pct)
    on conflict (company_id, tax_type, year) do update set provisional_pct = excluded.provisional_pct,
      definitive_pct = null, regularization_amount = null;
  end if;
  perform set_config('erp.pro_rata_engine', 'off', true);
end $function$
;

CREATE OR REPLACE FUNCTION erp.post_pro_rata_regularization(p_company uuid, p_tax_type text, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  c        jsonb;
  v_fy     erp.fiscal_years;
  v_entry  uuid;
  v_no     int;
  v_st     text;
  v_tax    text := case p_tax_type when 'VAT' then 'IVA' else 'IGIC' end;
  l        jsonb;
begin
  if not erp.can_write(p_company) then
    raise exception 'No permission to regularize the pro rata in this company';
  end if;
  c := erp.pro_rata_calc(p_company, p_tax_type, p_year);
  if (c->>'regularized')::boolean then
    raise exception 'The % pro rata of % is already regularized', p_tax_type, p_year;
  end if;
  if (c->>'q4_settled')::boolean then
    raise exception 'Q4 % is already settled: cancel that settlement first (the regularization goes in Q4)', p_year;
  end if;

  perform set_config('erp.pro_rata_engine', 'on', true);
  if jsonb_array_length(c->'lines') > 0 then
    -- Cuentas de ajuste (6341 / 6342 / 6391 / 6392) si no existen
    for l in select * from jsonb_array_elements(c->'lines') loop
      if not exists (select 1 from erp.gl_accounts where company_id = p_company and account_no = l->>'account_no') then
        v_st := 'linked';
        perform erp.ensure_tax_account(p_company, l->>'account_no',
          case when l->>'account_no' like '634%' then 'Ajustes negativos en ' else 'Ajustes positivos en ' end || v_tax
            || case when l->>'account_no' ~ '^63[49]2' then ' de inversiones' else ' de activo corriente' end,   -- 0162
          case when l->>'account_no' like '634%' then 'Negative ' || p_tax_type || ' adjustments' else 'Positive ' || p_tax_type || ' adjustments' end,
          v_st);
      end if;
    end loop;
    select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (p_company, v_fy.id, v_fy.ending_date,
            'Regularización de la prorrata de ' || v_tax || ' ' || p_year || ': definitiva ' || (c->>'definitive_pct')
              || ' % (provisional ' || (c->>'provisional_pct') || ' %)',
            'PRORRATA-' || p_year)
    returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
    select v_entry, p_company, x.ord, g.id, (x.l->>'debit')::numeric, (x.l->>'credit')::numeric
    from jsonb_array_elements(c->'lines') with ordinality as x(l, ord)
    join erp.gl_accounts g on g.company_id = p_company and g.account_no = x.l->>'account_no';
    update erp.journal_lines set tax_code = null where entry_id = v_entry;   -- no es una operación del libro registro
    v_no := erp.post_entry(v_entry);
  end if;

  update erp.pro_rata
  set definitive_pct = (c->>'definitive_pct')::numeric, regularization_amount = (c->>'adjustment')::numeric,
      entry_id = v_entry, regularized_at = now()
  where company_id = p_company and tax_type = p_tax_type and year = p_year;

  -- La definitiva de este año es la provisional del siguiente
  insert into erp.pro_rata (company_id, tax_type, year, provisional_pct)
  values (p_company, p_tax_type, p_year + 1, (c->>'definitive_pct')::numeric)
  on conflict (company_id, tax_type, year) do update set provisional_pct = excluded.provisional_pct
    where erp.pro_rata.entry_id is null and erp.pro_rata.regularized_at is null;   -- 0162
  perform set_config('erp.pro_rata_engine', 'off', true);

  return jsonb_build_object('definitive_pct', c->'definitive_pct', 'adjustment', c->'adjustment', 'entry_no', v_no);
end $function$
;

CREATE OR REPLACE FUNCTION erp.post_tax_settlement(p_company uuid, p_tax_type text, p_year integer, p_quarter integer, p_refund boolean DEFAULT false, p_accept_difference boolean DEFAULT false)
 RETURNS TABLE(settlement_id uuid, entry_no integer, final_result numeric, outcome text)
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  c         jsonb;
  pr        jsonb;   -- 0162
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

  -- 0162: la prorrata definitiva se regulariza en la última liquidación del año (Ley 37/1992, art. 105.Cuatro; Ley 20/1991, art. 38.3)
  if p_quarter = 4 and exists (select 1 from erp.pro_rata x where x.company_id = p_company and x.tax_type = p_tax_type and x.year = p_year) then
    pr := erp.pro_rata_calc(p_company, p_tax_type, p_year);
    if not (pr->>'regularized')::boolean then
      raise exception 'The % pro rata of % is not regularized: do it before settling Q4 (adjustment %)', p_tax_type, p_year, pr->>'current_adjustment';
    end if;
    if (pr->>'outdated')::boolean then
      raise exception 'The % pro rata regularization of % is out of date: undo it and repeat it before settling Q4 (posted %, now %)', p_tax_type, p_year,
        coalesce(pr->>'adjustment', '0'), pr->>'current_adjustment';
    end if;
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
  v_pro jsonb; v_pc jsonb;   -- 0162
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

  -- ----- 0162 · La prorrata: «soportado», en las liquidaciones, es solo lo que se deduce. Aquí está el resto -----
  if exists (select 1 from erp.pro_rata x where x.company_id = p_company and x.tax_type = v_type and x.year = p_year) then
    v_pc := erp.pro_rata_calc(p_company, v_type, p_year);
    select jsonb_build_object('porcentaje_provisional', v_pc -> 'provisional_pct', 'porcentaje_definitivo', case when p_date = v_end and (v_pc ->> 'regularized')::boolean then v_pc -> 'definitive_pct' end,
      'cuota_soportada', coalesce(sum(q.tax), 0), 'deducible', coalesce(sum(q.ded), 0), 'no_deducible', coalesce(sum(q.tax - q.ded), 0),
      'por_trimestre', jsonb_agg(jsonb_build_object('trimestre', format(case when p_en then 'Q%s %s' else '%sT %s' end, q.n, p_year), 'cuota_soportada', q.tax, 'deducible', q.ded, 'no_deducible', q.tax - q.ded) order by q.n),
      'regularizacion', case when p_date < v_end then null when not (v_pc ->> 'regularized')::boolean then case when p_en then 'pending' else 'pendiente' end
                             when (v_pc ->> 'outdated')::boolean then case when p_en then 'out of date: undo it and repeat it' else 'desactualizada: hay que deshacerla y repetirla' end
                             else case when p_en then 'done' else 'hecha' end end,
      'ajuste', case when p_date = v_end then case when (v_pc ->> 'regularized')::boolean and not (v_pc ->> 'outdated')::boolean then v_pc -> 'adjustment' else v_pc -> 'current_adjustment' end end,
      'nota', case when p_en then 'General pro rata: only part of the input tax is deducted. The rest is a higher cost in the same expense or asset accounts of each purchase. In the settlements, soportado is only the deducted part. This ERP does not do the special pro rata.'
                   else 'Prorrata general: solo se deduce una parte de la cuota soportada. El resto es más coste, en las mismas cuentas de gasto o de activo de cada compra. En las liquidaciones, soportado es solo la parte que se deduce. Este ERP no hace la prorrata especial.' end)
      into v_pro
    from (select extract(quarter from r.posting_date)::int as n, sum(r.tax_amount) as tax, sum(r.deductible_amount) as ded from erp.v_invoice_register r
          where r.company_id = p_company and r.tax_type = v_type and r.fiscal_year = p_year and r.invoice_type = 'purchase' and r.posting_date <= p_date and r.tax_amount <> 0 group by 1) q;
  end if;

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
    'filas', v_rows, 'liquidaciones_' || lower(v_type), v_set, 'sin_liquidar', nullif(v_missing, '[]'::jsonb), 'trimestre_en_curso', v_open, 'prorrata', v_pro, 'impuesto_sobre_beneficios', v_corp,
    'fuente', case when p_en then 'Taxes calculated by the ERP, ' else 'Impuestos calculados por el ERP, ' end || v_day, 'pantalla', 'settlement'));
end $function$
;

-- ---------- Permisos ----------
revoke execute on function erp.nondeductible_split(jsonb, text, numeric, boolean), erp.advance_nondeductible(uuid, text, numeric) from public, anon;
grant execute on function erp.nondeductible_split(jsonb, text, numeric, boolean), erp.advance_nondeductible(uuid, text, numeric) to authenticated;
revoke execute on function erp.stock_line_nondeductible(uuid, integer) from public, anon, authenticated;
