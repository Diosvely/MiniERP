-- =====================================================================
-- erp.related_invoice_payload · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.related_invoice_payload(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_lines jsonb := '[]'; v_new jsonb := '[]'; l jsonb; v_price numeric; v_fair numeric; v_left numeric; v_amt numeric; v_f numeric; n int; i int := 0; v_113 text; t record;
begin
  p := p - 'related_price';
  if jsonb_typeof(p->'lines') is distinct from 'array' then return p; end if;
  if exists (select 1 from jsonb_array_elements(p->'lines') x where x ? 'related_diff') then
    p := p || jsonb_build_object('lines', (select jsonb_agg(x - 'related_diff' order by o) from jsonb_array_elements(p->'lines') with ordinality y(x, o)));
  end if;
  if not coalesce((p->>'related_party')::boolean, false) then return p; end if;
  if coalesce(upper(nullif(btrim(p->>'currency_code'), '')), 'EUR') <> 'EUR' then raise exception 'A related-party invoice goes in euros in this lab'; end if;
  if coalesce((p->>'is_advance')::boolean, false) or exists (select 1 from jsonb_array_elements(p->'lines') x
       where nullif(x->>'advance_invoice_id', '') is not null or coalesce((x->>'outlay')::boolean, false) or coalesce((x->>'discount')::boolean, false)
          or btrim(x->>'account_no') ~ '^(606|608|609|706|708|709)') then
    raise exception 'A related-party invoice has no advances, outlays or discounts in this lab';
  end if;
  v_fair := round(nullif(btrim(p->>'fair_value'), '')::numeric, 2);
  if v_fair is null then raise exception 'Write the fair value: what an independent party would charge'; end if;
  if v_fair <= 0 then raise exception 'The fair value cannot be negative or zero'; end if;
  select sum(round(nullif(x->>'amount', '')::numeric, 2)), count(*) into v_price, n from jsonb_array_elements(p->'lines') x;
  if coalesce(v_price, 0) <= 0 then return p; end if;   -- las líneas ya dan su propio error
  p := p || jsonb_build_object('related_price', v_price, 'fair_value', v_fair);
  if v_price = v_fair then return p; end if;

  v_left := v_fair;
  for l in select x from jsonb_array_elements(p->'lines') with ordinality y(x, o) order by o loop
    i := i + 1;
    v_amt := round((l->>'amount')::numeric, 2);
    v_f := case when i = n then v_left else round(v_amt * v_fair / v_price, 2) end;
    if v_f <= 0 then raise exception 'The fair value is too small for the lines of this invoice'; end if;
    v_left := v_left - v_f;
    v_lines := v_lines || (l || jsonb_build_object('amount', v_f));
    v_new := v_new || jsonb_build_object('tax_code', l->>'tax_code', 'd', v_amt - v_f);
  end loop;
  select rpad('113', c.posting_account_digits - 1, '0') || '1' into v_113 from erp.companies c where c.id = (p->>'company_id')::uuid;
  for t in select x->>'tax_code' as code, sum((x->>'d')::numeric) as d from jsonb_array_elements(v_new) x group by 1 having sum((x->>'d')::numeric) <> 0 order by 1 loop
    v_lines := v_lines || jsonb_build_object('account_no', v_113, 'amount', abs(t.d), 'tax_code', t.code, 'related_diff', sign(t.d)::int,
      'description', case when (t.d > 0) = (p->>'invoice_type' = 'purchase') then 'Reparto al socio (precio distinto del valor razonable)'
                          else 'Aportación del socio (precio distinto del valor razonable)' end);
  end loop;
  return p || jsonb_build_object('lines', v_lines);
end $function$
;
