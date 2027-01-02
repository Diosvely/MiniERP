-- =====================================================================
-- erp.invoice_entry_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0011_invoices 0018_withholding_exempt 0019_reverse_charge_surcharge 0020_pro_rata 0041_fixed_assets 0061_equity_integration 0063_financing_integration 0103_treasury_accounts_transfers_advances 0105_bank_reconciliation 0133_online_store_case 0134_construction_case 0135_advisory_case 0137_errors_estimates_related 0159_advances_numbering 0160_refunds_and_locks 0162_pro_rata_cost 0163_intra_eu_periods 0165_assets_by_invoice_line   →   la vigente es la de 0165_assets_by_invoice_line
-- =====================================================================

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
