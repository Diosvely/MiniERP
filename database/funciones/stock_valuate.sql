-- =====================================================================
-- erp.stock_valuate · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0137_errors_estimates_related 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_valuate(p_material uuid, p_method text DEFAULT NULL::text)
 RETURNS TABLE(move_id uuid, move_date date, kind text, method text, qty numeric, unit_cost numeric, amount numeric, balance_qty numeric, balance_value numeric, avg_cost numeric, lots jsonb, state jsonb, spent numeric, shares jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
#variable_conflict use_variable
declare
  r record; chg record; v_co uuid; v_method text; v_new text; v_year int; v_track boolean;
  bq numeric := 0; bv numeric := 0; av numeric;
  l_id uuid[] := '{}'; l_date date[] := '{}'; l_cost numeric[] := '{}'; l_left numeric[] := '{}'; l_in numeric[] := '{}'; l_val numeric[] := '{}';
  sh jsonb := '{}'; nb jsonb := '{}'; cv jsonb := '{}'; mp jsonb;
  taken jsonb := '{}'; tk jsonb; e jsonb; out_lots jsonb; ids text[]; p text; vk text;
  q numeric; t numeric; a numeric; uc numeric; d numeric; i int; n int; rem numeric; x numeric; f numeric; own numeric; sp numeric;
  tot numeric; cum numeric; part numeric; s numeric; red numeric;
begin
  select m.company_id into v_co from erp.materials m where m.id = p_material;
  if v_co is null then return; end if;
  -- las partes por compra solo hacen falta si hay algún abono del proveedor
  v_track := exists (select 1 from erp.stock_moves sm where sm.material_id = p_material and sm.kind in ('vendor_return', 'price'));
  -- 0137: los movimientos y, si hubo un cambio de criterio, su fila del 1 de enero (con el método nuevo en r.new_method)
  for r in select sm.id, sm.move_date, sm.kind, sm.seq, sm.qty_input, sm.amount_input, sm.return_of, null::text as new_method,
                  sm.value_rule as rule, sm.credit_of, sm.invoice_id
           from erp.stock_moves sm where sm.material_id = p_material
           union all
           select null, make_date(c.year, 1, 1), 'method_change', 0, null, null, null, c.method, 2, null, null
           from erp.stock_method_changes c where c.company_id = v_co and p_method is null
           order by 2, 8 nulls last, 4 loop
    continue when r.kind = 'method_change' and v_year is null;   -- aún no había nada en el almacén
    -- El método del año (al cambiar de año con otro método, el saldo pasa entero de uno a otro)
    if v_year is distinct from extract(year from r.move_date)::int then
      v_year := extract(year from r.move_date)::int;
      v_new := coalesce(p_method, erp.stock_method(v_co, v_year));
      if v_method is not null and v_new <> v_method and bq > 0 and r.kind <> 'method_change' then
        if v_new = 'fifo' then
          l_id := array[null::uuid]; l_date := array[make_date(v_year, 1, 1)]; l_cost := array[round(bv / bq, 6)];
          l_left := array[bq]; l_in := array[bq]; l_val := array[bv];
        else
          av := round(bv / bq, 6); l_id := '{}'; l_date := '{}'; l_cost := '{}'; l_left := '{}'; l_in := '{}'; l_val := '{}';
        end if;
        taken := '{}';
      end if;
      v_method := v_new;
    end if;

    out_lots := null; a := 0; uc := null; sp := 0;
    if r.kind = 'method_change' then
      -- 0137 · cambio de criterio: el saldo pasa a ser el que habría con el método nuevo desde el principio
      select y.balance_value as bv, y.avg_cost as av, y.state as st, y.shares as shr into chg
      from erp.stock_valuate(p_material, r.new_method) with ordinality y where y.move_date < r.move_date order by y.ordinality desc limit 1;
      q := 0; a := chg.bv - bv; bv := chg.bv; taken := '{}';
      sh := chg.shr->'sh'; nb := chg.shr->'nb'; cv := chg.shr->'cv';
      l_id := '{}'; l_date := '{}'; l_cost := '{}'; l_left := '{}'; l_in := '{}'; l_val := '{}';
      if v_method = 'fifo' then
        select coalesce(array_agg(nullif(z->>'move_id', '')::uuid order by (z->>'lot')::int), '{}'), coalesce(array_agg((z->>'date')::date order by (z->>'lot')::int), '{}'),
               coalesce(array_agg((z->>'cost')::numeric order by (z->>'lot')::int), '{}'), coalesce(array_agg((z->>'qty')::numeric order by (z->>'lot')::int), '{}'),
               coalesce(array_agg((z->>'qty_in')::numeric order by (z->>'lot')::int), '{}'), coalesce(array_agg((z->>'value')::numeric order by (z->>'lot')::int), '{}')
          into l_id, l_date, l_cost, l_left, l_in, l_val
        from jsonb_array_elements(chg.st) z;
      else av := chg.av; end if;

    elsif r.kind = 'purchase' then
      q := r.qty_input; a := r.amount_input; uc := round(a / q, 6);
      if v_method = 'average' then
        av := case when bq <= 0 or av is null then uc when r.rule = 1 then round((bq * av + a) / (bq + q), 6) else round((bv + a) / (bq + q), 6) end;
      else
        l_id := l_id || r.id; l_date := l_date || r.move_date; l_cost := l_cost || uc; l_left := l_left || q; l_in := l_in || q; l_val := l_val || a;
      end if;
      if v_track then
        sh := sh || jsonb_build_object(r.id, q); nb := nb || jsonb_build_object(r.id, q); cv := cv || jsonb_build_object(r.id, a);
      end if;
      bq := bq + q; bv := bv + a;

    elsif r.kind = 'issue' or (r.kind = 'count' and r.qty_input < bq) then
      q := case when r.kind = 'issue' then r.qty_input else bq - r.qty_input end;
      if q > bq then
        raise exception 'Not enough stock on %: there are % and the voucher asks for %', r.move_date, bq, q;
      end if;
      if v_method = 'average' then
        uc := av;
        a := case when q = bq then bv when r.rule = 1 then round(q * av, 2) else round(bv * q / bq, 2) end;
        mp := erp.stock_shares('{}', sh, q / bq); sh := erp.stock_shares(sh, mp, -1);
        tk := jsonb_build_array(jsonb_build_object('qty', q, 'cost', av, 'value', a, 'sh', mp));
      else
        tk := '[]'; out_lots := '[]'; rem := q; n := coalesce(array_length(l_left, 1), 0);
        for i in 1 .. n loop
          exit when rem <= 0;
          if l_left[i] > 0 then
            t := least(rem, l_left[i]);
            x := case when r.rule = 1 then round(t * l_cost[i], 2) when t = l_left[i] then l_val[i] else round(l_val[i] * t / l_left[i], 2) end;
            mp := case when l_id[i] is null then erp.stock_shares('{}', sh - l_id::text[], t / l_left[i])
                       when sh ? l_id[i]::text then jsonb_build_object(l_id[i], t) else '{}' end;
            sh := erp.stock_shares(sh, mp, -1);
            l_left[i] := l_left[i] - t; rem := rem - t;
            l_val[i] := case when l_left[i] = 0 then 0 else l_val[i] - x end;
            a := a + x;
            tk := tk || jsonb_build_object('lot', i, 'date', l_date[i], 'qty', t, 'cost', l_cost[i], 'value', x, 'sh', mp);
            out_lots := out_lots || jsonb_build_object('lot', i, 'date', l_date[i], 'qty', t, 'cost', l_cost[i]);
          end if;
        end loop;
        if q = bq or (r.rule = 2 and a > bv) then a := bv; end if;
        uc := case when q > 0 then round(a / q, 6) end;
      end if;
      if r.kind = 'issue' then taken := taken || jsonb_build_object(r.id::text, tk); end if;
      bq := bq - q; bv := bv - a; q := -q;

    elsif r.kind = 'return' then
      q := r.qty_input; tk := taken->(r.return_of::text);
      if tk is null then raise exception 'The return must refer to an issue voucher of this material in the same year'; end if;
      if q > (select coalesce(sum((z->>'qty')::numeric), 0) from jsonb_array_elements(tk) z) then
        raise exception 'More is returned than what that voucher took (or than what is left to return)';
      end if;
      out_lots := '[]'; rem := q;
      for i in reverse jsonb_array_length(tk) - 1 .. 0 loop
        exit when rem <= 0;
        e := tk->i;
        t := least(rem, (e->>'qty')::numeric);
        continue when t <= 0;
        f := t / (e->>'qty')::numeric;
        x := case when r.rule = 1 then round(t * (e->>'cost')::numeric, 2) when f = 1 then (e->>'value')::numeric else round((e->>'value')::numeric * f, 2) end;
        a := a + x; rem := rem - t;
        sh := erp.stock_shares(sh, e->'sh', f);
        tk := jsonb_set(tk, array[i::text], e || jsonb_build_object('qty', (e->>'qty')::numeric - t, 'value', (e->>'value')::numeric - x, 'sh', erp.stock_shares('{}', e->'sh', 1 - f)));
        if v_method = 'fifo' then
          l_left[(e->>'lot')::int] := l_left[(e->>'lot')::int] + t; l_val[(e->>'lot')::int] := l_val[(e->>'lot')::int] + x;
          out_lots := out_lots || jsonb_build_object('lot', (e->>'lot')::int, 'date', e->>'date', 'qty', t, 'cost', (e->>'cost')::numeric);
        end if;
      end loop;
      if v_method = 'average' then
        out_lots := null; uc := (tk->0->>'cost')::numeric;
        av := case when bq <= 0 or av is null then uc else round((bq * av + q * uc) / (bq + q), 6) end;
      else
        uc := round(a / q, 6);
      end if;
      taken := taken || jsonb_build_object(r.return_of::text, tk);
      bq := bq + q; bv := bv + a;

    elsif r.kind = 'vendor_return' then
      -- 0166 · el material vuelve al proveedor: sale del almacén lo que costó lo que queda de esa compra (ICAC 14-4-2015, undécima.5)
      q := r.qty_input; p := r.credit_of::text; n := coalesce(array_length(l_left, 1), 0);
      if q > bq then raise exception 'Not enough stock to return to the vendor: there are % and the credit memo returns %', bq, q; end if;
      if q > coalesce((nb->>p)::numeric, 0) then raise exception 'More is returned to the vendor than what that invoice brought (% left)', coalesce((nb->>p)::numeric, 0); end if;
      x := (cv->>p)::numeric / (nb->>p)::numeric;   -- lo que costó cada unidad de esa compra
      if v_method = 'average' then
        f := least(1, round((sh->>p)::numeric / (nb->>p)::numeric, 6));
        a := case when q = bq then bv else greatest(0, least(bv, round(q * bv / bq + q * (x - bv / bq) * f, 2))) end;
        own := least(q, (sh->>p)::numeric);
        sh := erp.stock_shares(sh, jsonb_build_object(p, own), -1);
        if q > own then sh := erp.stock_shares(sh, erp.stock_shares('{}', sh, (q - own) / (bq - own)), -1); end if;
      else
        rem := q; own := 0; out_lots := '[]';
        -- primero lo que queda de esa compra y, si falta, por el orden del FIFO
        for i in select k from generate_series(1, n) k where l_left[k] > 0 order by (l_id[k]::text is not distinct from p) desc, k loop
          exit when rem <= 0;
          t := least(rem, l_left[i]);
          part := case when t = l_left[i] then l_val[i] else round(l_val[i] * t / l_left[i], 2) end;
          if l_id[i]::text = p then own := own + t; end if;
          mp := case when l_id[i] is null then erp.stock_shares('{}', sh - l_id::text[], t / l_left[i])
                     when sh ? l_id[i]::text then jsonb_build_object(l_id[i], t) else '{}' end;
          sh := erp.stock_shares(sh, mp, -1);
          l_left[i] := l_left[i] - t; rem := rem - t; l_val[i] := case when l_left[i] = 0 then 0 else l_val[i] - part end;
          a := a + part;
          out_lots := out_lots || jsonb_build_object('lot', i, 'date', l_date[i], 'qty', t, 'cost', l_cost[i]);
        end loop;
        if q = bq or a > bv then a := bv; end if;
        f := case when own = q then 1 else 0 end;
      end if;
      if f = 1 and q < bq and abs(r.amount_input - a) <= 0.01 then   -- el céntimo del redondeo
        if v_method = 'fifo' then
          i := (out_lots->0->>'lot')::int;
          if l_left[i] > 0 then l_val[i] := l_val[i] + a - r.amount_input; a := r.amount_input; end if;
        else a := r.amount_input; end if;
      end if;
      nb := nb || jsonb_build_object(p, (nb->>p)::numeric - q); cv := cv || jsonb_build_object(p, (cv->>p)::numeric - q * x);
      sp := r.amount_input - a; uc := round(a / q, 6);
      bq := bq - q; bv := bv - a; q := -q;
      if v_method = 'average' and bq > 0 then av := round(bv / bq, 6); end if;

    elsif r.kind = 'price' then
      -- 0166 · una rebaja: baja el valor de lo que sigue en el almacén y, por lo ya gastado, el consumo (undécima.7)
      q := 0;
      if r.credit_of is not null then ids := array[r.credit_of::text];
      else   -- un rappel sin factura concreta: las compras a ese proveedor de los doce meses anteriores
        select coalesce(array_agg(sm.id::text order by sm.move_date, sm.seq), '{}') into ids
        from erp.stock_moves sm join erp.invoices o on o.id = sm.invoice_id join erp.invoices c on c.id = r.invoice_id
        where sm.material_id = p_material and sm.kind = 'purchase' and o.partner_id = c.partner_id
          and sm.move_date > (r.move_date - interval '1 year')::date and sm.move_date <= r.move_date and nb ? sm.id::text;
      end if;
      select coalesce(sum((nb->>k)::numeric), 0) into tot from unnest(ids) k;
      cum := 0; x := 0;   -- x: lo ya repartido
      foreach p in array ids loop
        continue when tot = 0 or (nb->>p)::numeric = 0;
        cum := cum + (nb->>p)::numeric;
        part := round(r.amount_input * cum / tot, 2) - x; x := x + part;
        s := least(bv - a, round(part * least(1, (sh->>p)::numeric / (nb->>p)::numeric), 2));
        if v_method = 'fifo' and s > 0 then
          i := coalesce(array_position(l_id, p::uuid), array_position(l_id, null));
          s := least(s, coalesce(l_val[i], 0));
          if s > 0 then l_val[i] := l_val[i] - s; l_cost[i] := round(l_val[i] / l_left[i], 6); end if;
        end if;
        a := a + s;
        -- lo que vuelva de un vale vuelve ya rebajado: su parte de la rebaja está en el consumo
        for vk in select jsonb_object_keys(taken) loop
          tk := taken->vk;
          for i in 0 .. jsonb_array_length(tk) - 1 loop
            e := tk->i; red := round(part * coalesce((e->'sh'->>p)::numeric, 0) / (nb->>p)::numeric, 2);
            if red > 0 then
              e := e || jsonb_build_object('value', greatest(0, (e->>'value')::numeric - red));
              taken := jsonb_set(taken, array[vk, i::text], e || jsonb_build_object('cost', round((e->>'value')::numeric / (e->>'qty')::numeric, 6)));
            end if;
          end loop;
        end loop;
        cv := cv || jsonb_build_object(p, (cv->>p)::numeric - part);
      end loop;
      sp := r.amount_input - a; bv := bv - a;
      if v_method = 'average' and bq > 0 then av := round(bv / bq, 6); end if;

    else   -- recuento que sobra o que cuadra
      d := r.qty_input - bq; q := d;
      if d > 0 then
        if v_method = 'average' then
          if av is null then raise exception 'There is no cost to value the surplus: register a purchase first'; end if;
          uc := av; a := case when r.rule = 1 or bq = 0 then round(d * av, 2) else round(bv * d / bq, 2) end;
        else
          n := coalesce(array_length(l_cost, 1), 0);
          if n = 0 then raise exception 'There is no cost to value the surplus: register a purchase first'; end if;
          uc := l_cost[n]; a := round(d * uc, 2);
          l_id := l_id || r.id; l_date := l_date || r.move_date; l_cost := l_cost || uc; l_left := l_left || d; l_in := l_in || d; l_val := l_val || a;
        end if;
        bq := bq + d; bv := bv + a;
      else
        uc := coalesce(av, case when coalesce(array_length(l_cost, 1), 0) > 0 then l_cost[array_length(l_cost, 1)] end);
      end if;
    end if;

    move_id := r.id; move_date := r.move_date; kind := r.kind; method := v_method;
    qty := q; unit_cost := uc; amount := a; balance_qty := bq; balance_value := bv;
    avg_cost := case when v_method = 'average' then av when bq > 0 then round(bv / bq, 6) end;
    lots := out_lots; spent := sp; shares := jsonb_build_object('sh', sh, 'nb', nb, 'cv', cv);
    state := case when v_method = 'fifo' then
      (select coalesce(jsonb_agg(jsonb_build_object('lot', k, 'move_id', l_id[k], 'date', l_date[k], 'cost', l_cost[k],
                                                    'qty_in', l_in[k], 'qty', l_left[k], 'value', l_val[k]) order by k), '[]')
       from generate_series(1, coalesce(array_length(l_left, 1), 0)) k) end;
    return next;
  end loop;
end $function$
;
