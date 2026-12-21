-- =====================================================================
-- erp.fx_invoice_payload · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency   →   la vigente es la de 0130_foreign_currency
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.fx_invoice_payload(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_cur   text := upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR'));
  v_rate  numeric := nullif(btrim(p->>'fx_rate'), '')::numeric;
  v_lines jsonb := '[]'::jsonb;
  l       jsonb;
  r       numeric;
  adv     erp.invoices;
begin
  if v_cur !~ '^[A-Z]{3}$' then
    raise exception 'The currency must be a 3-letter code (EUR, USD, GBP…)';
  end if;
  if v_cur = 'EUR' then
    if v_rate is not null and v_rate <> 1 then raise exception 'An invoice in euros has exchange rate 1'; end if;
    return p || jsonb_build_object('currency_code', 'EUR', 'fx_rate', 1);
  end if;
  if v_rate is null or v_rate <= 0 then
    raise exception 'Write the exchange rate of the day: 1 € = x %', v_cur;
  end if;
  if nullif(btrim(p->>'withholding_code'), '') is not null then
    raise exception 'An invoice in % cannot have an IRPF withholding in this lab', v_cur;
  end if;
  for l in select x.value from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) x loop
    r := v_rate;
    if nullif(l->>'advance_invoice_id', '') is not null then
      select * into adv from erp.invoices where id = (l->>'advance_invoice_id')::uuid;
      if adv.id is not null and adv.currency_code <> v_cur then
        raise exception 'The advance % is in %: deduct it in an invoice in the same currency', adv.invoice_no, adv.currency_code;
      end if;
      r := coalesce(adv.fx_rate, v_rate);
    end if;
    v_lines := v_lines || (l || jsonb_build_object('amount_fc', l->'amount',
                                                   'amount', erp.fx_to_eur(nullif(btrim(l->>'amount'), '')::numeric, r)));
  end loop;
  return p || jsonb_build_object('currency_code', v_cur, 'fx_rate', v_rate, 'lines', v_lines);
end $function$
;
