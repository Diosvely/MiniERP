-- =====================================================================
-- erp.stock_valuate · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_valuate(p_material uuid, p_method text DEFAULT NULL::text)
 RETURNS TABLE(move_id uuid, move_date date, kind text, method text, qty numeric, unit_cost numeric, amount numeric, balance_qty numeric, balance_value numeric, avg_cost numeric, lots jsonb, state jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
#variable_conflict use_variable
declare
  r record; chg record; v_co uuid; v_method text; v_new text; v_year int;
  bq numeric := 0; bv numeric := 0; av numeric;
  l_id uuid[] := '{}'; l_date date[] := '{}'; l_cost numeric[] := '{}'; l_left numeric[] := '{}'; l_in numeric[] := '{}';
  taken jsonb := '{}'; tk jsonb; e jsonb; out_lots jsonb;
  q numeric; t numeric; a numeric; uc numeric; d numeric; i int; n int; rem numeric;
begin
  select m.company_id into v_co from erp.materials m where m.id = p_material;
  if v_co is null then return; end if;
  -- 0137: los movimientos y, si hubo un cambio de criterio, su fila del 1 de enero (con el método nuevo en r.new_method)
  for r in select sm.id, sm.move_date, sm.kind, sm.seq, sm.qty_input, sm.amount_input, sm.return_of, null::text as new_method
           from erp.stock_moves sm where sm.material_id = p_material
           union all
           select null, make_date(c.year, 1, 1), 'method_change', 0, null, null, null, c.method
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
          l_left := array[bq]; l_in := array[bq];
        else
          av := round(bv / bq, 6); l_id := '{}'; l_date := '{}'; l_cost := '{}'; l_left := '{}'; l_in := '{}';
        end if;
        taken := '{}';
      end if;
      v_method := v_new;
    end if;

    out_lots := null; a := 0; uc := null;
    if r.kind = 'method_change' then
      -- 0137 · cambio de criterio: el saldo pasa a ser el que habría con el método nuevo desde el principio
      select x.balance_value as bv, x.avg_cost as av, x.state as st into chg
      from erp.stock_valuate(p_material, r.new_method) with ordinality x where x.move_date < r.move_date order by x.ordinality desc limit 1;
      q := 0; a := chg.bv - bv; bv := chg.bv; taken := '{}';
      l_id := '{}'; l_date := '{}'; l_cost := '{}'; l_left := '{}'; l_in := '{}';
      if v_method = 'fifo' then
        select coalesce(array_agg(nullif(s->>'move_id', '')::uuid order by (s->>'lot')::int), '{}'), coalesce(array_agg((s->>'date')::date order by (s->>'lot')::int), '{}'),
               coalesce(array_agg((s->>'cost')::numeric order by (s->>'lot')::int), '{}'), coalesce(array_agg((s->>'qty')::numeric order by (s->>'lot')::int), '{}'),
               coalesce(array_agg((s->>'qty_in')::numeric order by (s->>'lot')::int), '{}')
          into l_id, l_date, l_cost, l_left, l_in
        from jsonb_array_elements(chg.st) s;
      else av := chg.av; end if;

    elsif r.kind = 'purchase' then
      q := r.qty_input; a := r.amount_input; uc := round(a / q, 6);
      if v_method = 'average' then
        av := case when bq <= 0 or av is null then uc else round((bq * av + a) / (bq + q), 6) end;
      else
        l_id := l_id || r.id; l_date := l_date || r.move_date; l_cost := l_cost || uc; l_left := l_left || q; l_in := l_in || q;
      end if;
      bq := bq + q; bv := bv + a;

    elsif r.kind = 'issue' or (r.kind = 'count' and r.qty_input < bq) then
      q := case when r.kind = 'issue' then r.qty_input else bq - r.qty_input end;
      if q > bq then
        raise exception 'Not enough stock on %: there are % and the voucher asks for %', r.move_date, bq, q;
      end if;
      if v_method = 'average' then
        uc := av;
        a := case when q = bq then bv else round(q * av, 2) end;
        tk := jsonb_build_array(jsonb_build_object('qty', q, 'cost', av));
      else
        tk := '[]'; rem := q; n := coalesce(array_length(l_left, 1), 0);
        for i in 1 .. n loop
          exit when rem <= 0;
          if l_left[i] > 0 then
            t := least(rem, l_left[i]);
            l_left[i] := l_left[i] - t; rem := rem - t;
            a := a + round(t * l_cost[i], 2);
            tk := tk || jsonb_build_object('lot', i, 'date', l_date[i], 'qty', t, 'cost', l_cost[i]);
          end if;
        end loop;
        if q = bq then a := bv; end if;
        uc := case when q > 0 then round(a / q, 6) end;
        out_lots := tk;
      end if;
      if r.kind = 'issue' then taken := taken || jsonb_build_object(r.id::text, tk); end if;
      bq := bq - q; bv := bv - a; q := -q;

    elsif r.kind = 'return' then
      q := r.qty_input; tk := taken->(r.return_of::text);
      if tk is null then raise exception 'The return must refer to an issue voucher of this material in the same year'; end if;
      if q > (select coalesce(sum((x->>'qty')::numeric), 0) from jsonb_array_elements(tk) x) then
        raise exception 'More is returned than what that voucher took (or than what is left to return)';
      end if;
      if v_method = 'average' then
        uc := (tk->0->>'cost')::numeric;
        a := round(q * uc, 2);
        av := case when bq <= 0 or av is null then uc else round((bq * av + q * uc) / (bq + q), 6) end;
        tk := jsonb_build_array(jsonb_build_object('qty', (tk->0->>'qty')::numeric - q, 'cost', uc));
      else
        out_lots := '[]'; rem := q;
        for i in reverse jsonb_array_length(tk) - 1 .. 0 loop
          exit when rem <= 0;
          e := tk->i;
          t := least(rem, (e->>'qty')::numeric);
          if t > 0 then
            l_left[(e->>'lot')::int] := l_left[(e->>'lot')::int] + t;
            a := a + round(t * (e->>'cost')::numeric, 2);
            rem := rem - t;
            tk := jsonb_set(tk, array[i::text, 'qty'], to_jsonb((e->>'qty')::numeric - t));
            out_lots := out_lots || jsonb_build_object('lot', (e->>'lot')::int, 'date', e->>'date', 'qty', t, 'cost', (e->>'cost')::numeric);
          end if;
        end loop;
        uc := round(a / q, 6);
      end if;
      taken := taken || jsonb_build_object(r.return_of::text, tk);
      bq := bq + q; bv := bv + a;

    else   -- recuento que sobra o que cuadra
      d := r.qty_input - bq; q := d;
      if d > 0 then
        if v_method = 'average' then
          if av is null then raise exception 'There is no cost to value the surplus: register a purchase first'; end if;
          uc := av; a := round(d * av, 2);
        else
          n := coalesce(array_length(l_cost, 1), 0);
          if n = 0 then raise exception 'There is no cost to value the surplus: register a purchase first'; end if;
          uc := l_cost[n]; a := round(d * uc, 2);
          l_id := l_id || r.id; l_date := l_date || r.move_date; l_cost := l_cost || uc; l_left := l_left || d; l_in := l_in || d;
        end if;
        bq := bq + d; bv := bv + a;
      else
        uc := coalesce(av, case when coalesce(array_length(l_cost, 1), 0) > 0 then l_cost[array_length(l_cost, 1)] end);
      end if;
    end if;

    move_id := r.id; move_date := r.move_date; kind := r.kind; method := v_method;
    qty := q; unit_cost := uc; amount := a; balance_qty := bq; balance_value := bv;
    avg_cost := case when v_method = 'average' then av when bq > 0 then round(bv / bq, 6) end;
    lots := out_lots;
    state := case when v_method = 'fifo' then
      (select coalesce(jsonb_agg(jsonb_build_object('lot', k, 'move_id', l_id[k], 'date', l_date[k], 'cost', l_cost[k],
                                                    'qty_in', l_in[k], 'qty', l_left[k]) order by k), '[]')
       from generate_series(1, coalesce(array_length(l_left, 1), 0)) k) end;
    return next;
  end loop;
end $function$
;
