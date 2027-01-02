-- =====================================================================
-- erp.fx_invoice_payload · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_invoice_payload(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_cur    text := upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR'));
  v_rate   numeric := nullif(btrim(p->>'fx_rate'), '')::numeric;
  v_credit boolean := coalesce(p->>'document_kind', 'invoice') = 'credit_memo';
  c        erp.invoices;
  adv      erp.invoices;
  w        jsonb := '[]'::jsonb;   -- { l, n, fc, eur, sign, tax, adv }
  v_left   jsonb := '{}'::jsonb;   -- lo que queda de cada anticipo mientras se recorren las líneas: { id: [euros, divisa] }
  x        record;
  g        record;
  k        text;
  v_fc     numeric;
  v_eur    numeric;
  a_eur    numeric;
  a_fc     numeric;
  v_split  boolean;
  v_target numeric;
  v_cum    numeric;
  v_done   numeric;
begin
  if v_cur !~ '^[A-Z]{3}$' then
    raise exception 'The currency must be a 3-letter code (EUR, USD, GBP…)';
  end if;
  if v_cur = 'EUR' then
    if v_rate is not null and v_rate <> 1 then raise exception 'An invoice in euros has exchange rate 1'; end if;
    return p || jsonb_build_object('currency_code', 'EUR', 'fx_rate', 1);
  end if;
  if v_credit and nullif(p->>'corrected_invoice_id', '') is not null then
    select * into c from erp.invoices i where i.id = (p->>'corrected_invoice_id')::uuid and i.company_id = (p->>'company_id')::uuid;
    if c.currency_code = v_cur then v_rate := c.fx_rate; else c := null; end if;   -- el abono va al tipo de su factura
  end if;
  if v_rate is null or v_rate <= 0 then
    raise exception 'Write the exchange rate of the day: 1 € = x %', v_cur;
  end if;
  if nullif(btrim(p->>'withholding_code'), '') is not null then
    raise exception 'An invoice in % cannot have an IRPF withholding in this lab', v_cur;
  end if;

  for x in select t.l, t.n, nullif(t.l->>'advance_invoice_id', '')::uuid as adv, nullif(t.l->>'tax_code', '') as tax, btrim(t.l->>'account_no') as acc,
                  nullif(btrim(t.l->>'amount'), '')::numeric as amt
           from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) with ordinality t(l, n) order by t.n loop
    v_fc := x.amt; v_eur := erp.fx_to_eur(v_fc, v_rate); k := null;
    if x.adv is not null then
      select * into adv from erp.invoices i where i.id = x.adv;
      if adv.id is not null and adv.currency_code <> v_cur then
        raise exception 'The advance % is in %: deduct it in an invoice in the same currency', adv.invoice_no, adv.currency_code;
      end if;
      if adv.id is not null and adv.is_advance and (not v_credit or c.id is not null) then
        k := x.adv::text;
        if not v_left ? k then
          if v_credit then   -- devolver el anticipo: lo que esa factura descontó y sigue sin devolver
            select -sum(l.sign * l.amount), -sum(l.sign * coalesce(l.amount_fc, round(l.amount * i.fx_rate, 2))) into a_eur, a_fc
            from erp.invoice_lines l join erp.invoices i on i.id = l.invoice_id where l.advance_invoice_id = x.adv and (i.id = c.id or i.corrected_invoice_id = c.id);
          else
            a_eur := erp.advance_pending(x.adv); a_fc := erp.advance_pending_fc(x.adv);
          end if;
          v_left := v_left || jsonb_build_object(k, jsonb_build_array(coalesce(a_eur, 0), coalesce(a_fc, 0)));
        end if;
      end if;
    elsif c.id is not null and c.is_advance then   -- rectificar un anticipo: al valor que tiene en libros
      k := c.id::text;
      if not v_left ? k then v_left := v_left || jsonb_build_object(k, jsonb_build_array(erp.advance_pending(c.id), erp.advance_pending_fc(c.id))); end if;
    elsif c.id is not null then   -- abonar una línea: los euros con los que entró, en proporción a la divisa
      select l.amount, l.amount_fc into a_eur, a_fc from erp.invoice_lines l join erp.gl_accounts ga on ga.id = l.gl_account_id
      where l.invoice_id = c.id and l.advance_invoice_id is null and l.amount_fc is not null and ga.account_no = x.acc and l.tax_code = x.tax
      order by l.line_no = nullif(x.l->>'corrected_line_no', '')::int desc nulls last, l.amount_fc = v_fc desc, l.line_no limit 1;
      if not found then
        select sum(l.sign * l.amount), sum(l.sign * l.amount_fc) into a_eur, a_fc from erp.invoice_lines l
        where l.invoice_id = c.id and l.advance_invoice_id is null and l.tax_code = x.tax having bool_and(l.amount_fc is not null);
      end if;
      if a_fc > 0 and a_eur > 0 and v_fc > 0 then v_eur := erp.fx_book_part(a_eur, a_fc, v_fc); end if;
    end if;
    if k is not null and v_fc > 0 then
      a_eur := (v_left->k->>0)::numeric; a_fc := (v_left->k->>1)::numeric;
      if v_fc > a_fc then
        if x.adv is null then
          raise exception 'Only % of advance % is left to correct (you wrote %)', erp.fx_text(greatest(a_fc, 0), v_cur), coalesce(c.external_document_no, c.invoice_no), erp.fx_text(v_fc, v_cur);
        elsif v_credit then
          raise exception 'Line %: that invoice only deducted % of the advance (you wrote %)', x.n, erp.fx_text(greatest(a_fc, 0), v_cur), erp.fx_text(v_fc, v_cur);
        end if;
        raise exception 'Line %: only % of that advance is left to deduct', x.n, erp.fx_text(greatest(a_fc, 0), v_cur);
      end if;
      v_eur := erp.fx_book_part(a_eur, a_fc, v_fc);
      v_left := v_left || jsonb_build_object(k, jsonb_build_array(a_eur - v_eur, a_fc - v_fc));
    end if;
    w := w || jsonb_build_object('l', x.l, 'n', x.n, 'fc', v_fc, 'eur', v_eur, 'adv', x.adv is not null, 'tax', x.tax,
      'sign', case when (select ga.template_account from erp.gl_accounts ga where ga.company_id = (p->>'company_id')::uuid and ga.account_no = x.acc)
                        in ('606', '608', '609', '706', '708', '709') then -1 else 1 end);
  end loop;

  -- Por tramos: lo comprado (o vendido) vale lo anticipado más el resto al tipo de la factura
  if not v_credit and exists (select 1 from jsonb_array_elements(w) e where (e->>'adv')::boolean) then
    if (select sum(case when (e->>'adv')::boolean then -1 else (e->>'sign')::int end * (e->>'fc')::numeric) from jsonb_array_elements(w) e) < 0 then
      raise exception 'The invoice total is negative: register it as a credit memo';
    end if;
    -- impuesto a impuesto, para que cada base lleve su tramo; si uno no llega a cubrir su anticipo, todo junto
    select bool_and(q.base >= q.ant) into v_split from (
      select coalesce(sum((e->>'sign')::int * (e->>'fc')::numeric) filter (where not (e->>'adv')::boolean), 0) as base,
             coalesce(sum((e->>'fc')::numeric) filter (where (e->>'adv')::boolean), 0) as ant
      from jsonb_array_elements(w) e group by e->>'tax') q;
    for g in select case when v_split then e->>'tax' end as tax, sum((e->>'eur')::numeric) filter (where (e->>'adv')::boolean) as ant_eur,
                    sum((e->>'fc')::numeric) filter (where (e->>'adv')::boolean) as ant_fc,
                    sum((e->>'sign')::int * (e->>'fc')::numeric) filter (where not (e->>'adv')::boolean) as base_fc
             from jsonb_array_elements(w) e group by 1 having bool_or((e->>'adv')::boolean) loop
      v_target := g.ant_eur + erp.fx_to_eur(g.base_fc - g.ant_fc, v_rate); v_cum := 0; v_done := 0;
      for x in select (e.v->>'fc')::numeric as fc, (e.v->>'sign')::int as sign, e.o from jsonb_array_elements(w) with ordinality e(v, o)
               where not (e.v->>'adv')::boolean and (not v_split or e.v->>'tax' is not distinct from g.tax) order by e.o loop
        v_cum := v_cum + x.sign * x.fc;
        v_eur := round(v_target * v_cum / g.base_fc, 2) - v_done; v_done := v_done + v_eur;
        w := jsonb_set(w, array[(x.o - 1)::text, 'eur'], to_jsonb(x.sign * v_eur));
      end loop;
    end loop;
  end if;
  return p || jsonb_build_object('currency_code', v_cur, 'fx_rate', v_rate, 'lines',
    (select coalesce(jsonb_agg((e.v->'l') || jsonb_build_object('amount_fc', e.v->'fc', 'amount', e.v->'eur') order by e.o), '[]'::jsonb) from jsonb_array_elements(w) with ordinality e(v, o)));
end $function$
;
