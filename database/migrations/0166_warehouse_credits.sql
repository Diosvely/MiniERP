-- =====================================================================
-- 0166 · v1.21.11 · ABONOS DE PROVEEDOR EN EL ALMACÉN Y CIERRE POR CUENTA (auditoría 08, ADR 0142)
-- ---------------------------------------------------------------------
--   1. Un abono del proveedor entra en el almacén: devolución (con cantidad) o rebaja de precio (sin ella). Lo que corresponde a
--      material ya gastado baja el consumo (ICAC 14-4-2015, norma undécima, 5 y 7).
--   2. El mes cuadra cuenta por cuenta, también con la 606, 608 y 609. Un mes cerrado no admite compras y el ejercicio no se
--      cierra con meses de almacén abiertos. Al activar el almacén se avisa del saldo anterior de la 31 y la 32.
--   3. Un vale devuelto entero deja el consumo en cero, sin céntimos sueltos.
--   4. El deterioro de la 31 y la 32 se registra en el inventario del cierre (PGC, NRV 10.ª, 2).
--   5. El auditor reconoce los cierres del propio ERP y compara la 31 y la 32 con el kárdex.
-- No cambia ningún asiento ni movimiento registrado. Va después de la 0165. Pruebas: fase 148. Re-ejecutable.
-- =====================================================================

-- Lo ya registrado conserva su regla (1); lo nuevo nace con la 2
alter table erp.stock_moves add column if not exists value_rule smallint not null default 1;
alter table erp.stock_moves alter column value_rule set default 2;
alter table erp.stock_moves add column if not exists credit_of uuid references erp.stock_moves (id) on delete cascade;
alter table erp.stock_moves add column if not exists spent_amount numeric(14, 2);
create index if not exists stock_moves_credit_of_idx on erp.stock_moves (credit_of);
comment on column erp.stock_moves.value_rule is 'Regla de redondeo: 1, la de antes de la v1.21.11; 2, reparte el valor que queda (ADR 0142)';
comment on column erp.stock_moves.credit_of is 'En un abono del proveedor, la compra a la que corresponde (ADR 0142)';
comment on column erp.stock_moves.spent_amount is 'En un abono del proveedor, la parte de material ya gastado: baja el consumo (ADR 0142)';
alter table erp.stock_moves drop constraint if exists stock_moves_kind_check;
alter table erp.stock_moves add constraint stock_moves_kind_check check (kind in ('purchase', 'issue', 'return', 'count', 'vendor_return', 'price'));
alter table erp.stock_moves drop constraint if exists stock_moves_check;
alter table erp.stock_moves add constraint stock_moves_check check ((kind in ('purchase', 'vendor_return', 'price')) = (amount_input is not null));
alter table erp.stock_moves drop constraint if exists stock_moves_credit_check;
alter table erp.stock_moves add constraint stock_moves_credit_check check (case kind when 'vendor_return' then credit_of is not null when 'price' then true else credit_of is null end);

-- La cuenta de compras a la que pertenece una cuenta: la 6081 y la 6091 son de la 601; la 6082, de la 602
create or replace function erp.stock_purchase_account(p_account text) returns text
language sql immutable set search_path = erp, public as $$
  select case when p_account ~ '^60[12]' then left(p_account, 3) when p_account ~ '^60[689][12]' then '60' || substr(p_account, 4, 1) end;
$$;

-- a + b × f, clave a clave (las partes de cada compra)
create or replace function erp.stock_shares(p_a jsonb, p_b jsonb, p_f numeric) returns jsonb
language sql immutable set search_path = erp, public as $$
  select coalesce(p_a, '{}') || coalesce((select jsonb_object_agg(b.key, round(greatest(0, coalesce((p_a->>b.key)::numeric, 0) + b.value::numeric * p_f), 9))
                                          from jsonb_each_text(p_b) b), '{}');
$$;

-- El valor del kárdex por cuenta contable al último mes de almacén cerrado (o al último cambio de criterio)
create or replace function erp.stock_kardex_balance(p_company uuid, p_to date) returns table(acc uuid, book numeric)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_cut date;
begin
  if p_company is null or not erp.can_read(p_company) or not exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= p_to) then return; end if;
  select greatest((select max((make_date(m.year, m.month, 1) + interval '1 month' - interval '1 day')::date) from erp.stock_months m
                   where m.company_id = p_company and m.status = 'closed' and (make_date(m.year, m.month, 1) + interval '1 month' - interval '1 day')::date <= p_to),
                  (select max(make_date(c.year, 1, 1)) from erp.stock_method_changes c where c.company_id = p_company and make_date(c.year, 1, 1) <= p_to)) into v_cut;
  return query
    select (select g.id from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like ma.stock_account || '%'
            order by g.account_no limit 1) as acc2, sum(coalesce(k.balance_value, 0))
    from erp.materials ma
    left join lateral (select v.balance_value from erp.stock_valuate(ma.id) with ordinality v
                       where v.move_date < v_cut or (v.move_date = v_cut and (v.kind = 'method_change' or extract(day from v_cut) > 1))
                       order by v.ordinality desc limit 1) k on true
    where ma.company_id = p_company and exists (select 1 from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like ma.stock_account || '%')
    group by 1;
end $$;

-- El saldo de la 31 y la 32 anterior al almacén: el kárdex empieza en cero y no lo conoce. Deja de avisar cuando la cuenta ya
-- coincide con el kárdex
create or replace function erp.stock_previous_balance(p_company uuid) returns jsonb
language sql stable security definer set search_path = erp, public set jit = off as $$
  select case when p_company is not null and erp.can_read(p_company) then coalesce((
    select jsonb_agg(jsonb_build_object('account', b.account_no, 'balance', b.balance) order by b.account_no)
    from (select g.account_no, sum(l.debit - l.credit) as balance
          from erp.stock_settings s join erp.journal_entries e on e.company_id = s.company_id and e.status = 'posted' and e.entry_type <> 'closing'
            and (e.posting_date < s.start_date or (e.entry_type = 'opening' and e.posting_date = s.start_date))
            and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          join erp.journal_lines l on l.entry_id = e.id
          join erp.gl_accounts g on g.id = l.gl_account_id and g.account_no ~ '^3[12]'
          where s.company_id = p_company group by 1 having sum(l.debit - l.credit) <> 0) b
    join erp.gl_accounts a on a.company_id = p_company and a.account_no = b.account_no
    where (select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id and e.status = 'posted' and e.entry_type <> 'closing'
           where l.gl_account_id = a.id and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id))
          <> coalesce((select k.book from erp.stock_kardex_balance(p_company, 'infinity') k where k.acc = a.id), 0)), '[]') end;
$$;

-- La valoración. Cada movimiento lleva su regla (value_rule): la 1 es la de antes y se queda en lo ya registrado; con la 2 las
-- salidas y las devoluciones reparten el VALOR que queda, así que un vale devuelto entero deja el consumo en cero.
-- shares: por compra, las unidades que siguen en el almacén (sh), las compradas netas (nb) y lo que costaron (cv).
drop function if exists erp.stock_valuate(uuid, text);
create function erp.stock_valuate(p_material uuid, p_method text default null)
returns table(move_id uuid, move_date date, kind text, method text, qty numeric, unit_cost numeric, amount numeric, balance_qty numeric,
              balance_value numeric, avg_cost numeric, lots jsonb, state jsonb, spent numeric, shares jsonb)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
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
end $$;

CREATE OR REPLACE FUNCTION erp.stock_revalue(p_material uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_last record; v_co uuid;
begin
  select company_id into v_co from erp.materials where id = p_material;
  with v as (select * from erp.stock_valuate(p_material))
  update erp.stock_moves m set qty = v.qty, unit_cost = v.unit_cost, amount = v.amount, balance_qty = v.balance_qty,
    balance_value = v.balance_value, avg_cost = v.avg_cost, lots = v.lots, spent_amount = v.spent   -- 0166
  from v where v.move_id = m.id;
  delete from erp.stock_lots where material_id = p_material;
  select v.* into v_last from erp.stock_valuate(p_material) with ordinality v order by v.ordinality desc limit 1;   -- 0137
  if found and v_last.method = 'fifo' then
    insert into erp.stock_lots (company_id, material_id, move_id, lot_date, unit_cost, qty_in, qty_left)
    select v_co, p_material, nullif(l->>'move_id', '')::uuid, (l->>'date')::date, (l->>'cost')::numeric,
           (l->>'qty_in')::numeric, (l->>'qty')::numeric
    from jsonb_array_elements(v_last.state) l;
  end if;
end $function$
;

CREATE OR REPLACE FUNCTION erp.stock_rows(p_material uuid, p_method text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('n', v.n, 'id', v.move_id, 'date', v.move_date, 'kind', v.kind, 'method', v.method,
           'qty_input', m.qty_input, 'qty', v.qty, 'unit_cost', v.unit_cost, 'amount', v.amount,
           'balance_qty', v.balance_qty, 'balance_value', v.balance_value, 'avg_cost', v.avg_cost,
           'lots', v.lots, 'state', v.state, 'center', c.code, 'center_name', c.name, 'center_name_en', c.name_en,
           'spent', v.spent, 'credit_of', m.credit_of, 'credit_of_ext', ci.external_document_no, 'return_of', m.return_of, 'return_of_date', ri.move_date, 'order_id', m.order_id, 'order', (select w.code from erp.work_orders w where w.id = m.order_id), 'note', m.note,
           'invoice_id', m.invoice_id, 'invoice_no', i.invoice_no, 'invoice_ext', i.external_document_no,
           'returnable', case when m.kind = 'issue' then m.qty_input - coalesce((select sum(x.qty_input) from erp.stock_moves x where x.return_of = m.id), 0) end)
           order by v.n), '[]')
  from (select row_number() over () as n, s.* from erp.stock_valuate(p_material, p_method) s) v
  left join erp.stock_moves m on m.id = v.move_id   -- 0137: la fila del cambio de criterio no es un movimiento
  left join erp.cost_centers c on c.id = m.center_id
  left join erp.stock_moves ri on ri.id = m.return_of
  left join erp.invoices i on i.id = m.invoice_id
  left join erp.stock_moves cm on cm.id = m.credit_of   -- 0166: la compra a la que corresponde el abono
  left join erp.invoices ci on ci.id = cm.invoice_id;
$function$
;

CREATE OR REPLACE FUNCTION erp.stock_move_json(p_move uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('id', m.id, 'date', m.move_date, 'kind', m.kind, 'material', ma.code, 'qty_input', m.qty_input,
    'qty', m.qty, 'unit_cost', m.unit_cost, 'amount', m.amount, 'balance_qty', m.balance_qty, 'balance_value', m.balance_value,
    'avg_cost', m.avg_cost, 'center', c.code, 'return_of', m.return_of, 'invoice_id', m.invoice_id, 'note', m.note, 'lots', m.lots, 'spent', m.spent_amount, 'credit_of', m.credit_of)
  from erp.stock_moves m join erp.materials ma on ma.id = m.material_id left join erp.cost_centers c on c.id = m.center_id
  where m.id = p_move;
$function$
;

CREATE OR REPLACE FUNCTION erp.stock_period_totals(p_rows jsonb, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  with r as (select x, (x->>'date')::date as d, x->>'kind' as k, (x->>'amount')::numeric as a, (x->>'qty')::numeric as q,
                    coalesce((x->>'spent')::numeric, 0) as s   -- 0166
             from jsonb_array_elements(coalesce(p_rows, '[]')) x),
  op as (select x from r where d < p_from or (d = p_from and k = 'method_change')   -- 0137: el cambio de criterio, en el saldo inicial
         order by d desc, (x->>'n')::int desc limit 1),
  cl as (select x from r where d <= p_to order by d desc, (x->>'n')::int desc limit 1)
  select jsonb_build_object(
    'opening_qty', coalesce((select (x->>'balance_qty')::numeric from op), 0),
    'opening_value', coalesce((select (x->>'balance_value')::numeric from op), 0),
    -- 0166: las compras, ya sin los abonos del proveedor. Un abono baja el almacén (amount) y, por lo ya gastado, el consumo (spent)
    'purchases', coalesce((select sum(case k when 'purchase' then a else -a - s end) from r where d between p_from and p_to and k in ('purchase', 'vendor_return', 'price')), 0),
    'credits', coalesce((select sum(a + s) from r where d between p_from and p_to and k in ('vendor_return', 'price')), 0),
    'spent', coalesce((select sum(s) from r where d between p_from and p_to and k in ('vendor_return', 'price')), 0),
    'purchases_qty', coalesce((select sum(q) from r where d between p_from and p_to and k in ('purchase', 'vendor_return')), 0),
    'issues', coalesce((select sum(a) from r where d between p_from and p_to and k = 'issue'), 0),
    'returns', coalesce((select sum(a) from r where d between p_from and p_to and k = 'return'), 0),
    'consumption', coalesce((select sum(case k when 'issue' then a else -a end) from r where d between p_from and p_to and k in ('issue', 'return')), 0),
    'consumption_qty', coalesce((select sum(-q) from r where d between p_from and p_to and k in ('issue', 'return')), 0),
    'differences', coalesce((select sum(case when q < 0 then a else -a end) from r where d between p_from and p_to and k = 'count'), 0),
    'differences_qty', coalesce((select sum(q) from r where d between p_from and p_to and k = 'count'), 0),
    'closing_qty', coalesce((select (x->>'balance_qty')::numeric from cl), 0),
    'closing_value', coalesce((select (x->>'balance_value')::numeric from cl), 0));
$function$
;

CREATE OR REPLACE FUNCTION erp.stock_compare_methods(p_company uuid, p_material text, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_mat erp.materials; v_from date; v_to date; ra jsonb; rf jsonb; ta jsonb; tf jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Material not found (or no permission)'; end if;
  select * into v_mat from erp.materials where company_id = p_company and code = upper(btrim(p_material));
  if not found then raise exception 'Material not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  ra := erp.stock_rows(v_mat.id, 'average');
  rf := erp.stock_rows(v_mat.id, 'fifo');
  ta := erp.stock_period_totals(ra, v_from, v_to);
  tf := erp.stock_period_totals(rf, v_from, v_to);
  return jsonb_build_object(
    'material', jsonb_build_object('code', v_mat.code, 'name', v_mat.name, 'name_en', v_mat.name_en, 'unit', v_mat.unit),
    'year', p_year, 'month', p_month, 'method', erp.stock_method(p_company, p_year),
    'average', ta || jsonb_build_object('total', (ta->>'consumption')::numeric - (ta->>'spent')::numeric + (ta->>'differences')::numeric + (ta->>'closing_value')::numeric),
    'fifo', tf || jsonb_build_object('total', (tf->>'consumption')::numeric - (tf->>'spent')::numeric + (tf->>'differences')::numeric + (tf->>'closing_value')::numeric),
    'difference', jsonb_build_object(
      'consumption', (ta->>'consumption')::numeric - (tf->>'consumption')::numeric,
      'differences', (ta->>'differences')::numeric - (tf->>'differences')::numeric,
      'closing_value', (ta->>'closing_value')::numeric - (tf->>'closing_value')::numeric,
      'total', (ta->>'consumption')::numeric - (ta->>'spent')::numeric + (ta->>'differences')::numeric + (ta->>'closing_value')::numeric
             - (tf->>'consumption')::numeric + (tf->>'spent')::numeric - (tf->>'differences')::numeric - (tf->>'closing_value')::numeric),
    'moves_average', coalesce((select jsonb_agg(x order by (x->>'n')::int) from jsonb_array_elements(ra) x where (x->>'date')::date between v_from and v_to), '[]'),
    'moves_fifo', coalesce((select jsonb_agg(x order by (x->>'n')::int) from jsonb_array_elements(rf) x where (x->>'date')::date between v_from and v_to), '[]'));
end $function$
;

-- Un abono del proveedor con material: con cantidad es una devolución; sin ella, una rebaja de precio
CREATE OR REPLACE FUNCTION erp.stock_invoice_lines(p_invoice uuid, p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_inv erp.invoices; l record; n int := 0; x jsonb; i int := 0; v_credit boolean; v_buy erp.stock_moves; v_buys int; v_doc text;
begin
  select * into v_inv from erp.invoices where id = p_invoice;
  if not found or not erp.can_write(v_inv.company_id) or coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then
    raise exception 'Invoice not found (or no permission)';
  end if;
  v_credit := v_inv.document_kind = 'credit_memo';   -- 0166: el abono también entra en el almacén
  select coalesce(o.external_document_no, o.invoice_no) into v_doc from erp.invoices o where o.id = v_inv.corrected_invoice_id;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    i := i + 1;
    continue when nullif(btrim(x->>'material'), '') is null;
    if v_inv.invoice_type <> 'purchase' then raise exception 'Only received invoices bring material into the warehouse'; end if;
    if not exists (select 1 from erp.materials m where m.company_id = v_inv.company_id and m.code = upper(btrim(x->>'material'))) then
      raise exception 'Unknown material: %', x->>'material';
    end if;
    if coalesce((x->>'quantity')::numeric, 0) < 0 or (not v_credit and coalesce((x->>'quantity')::numeric, 0) = 0) then raise exception 'Line %: the material needs its quantity', i; end if;
  end loop;
  for l in select il.*, g.account_no, m.code, m.purchase_account from erp.invoice_lines il
           join erp.gl_accounts g on g.id = il.gl_account_id join erp.materials m on m.id = il.material_id
           where il.invoice_id = p_invoice order by il.line_no loop
    if v_credit and erp.stock_purchase_account(l.account_no) is distinct from l.purchase_account then
      raise exception 'Line %: a credit memo of material % goes to account %, 606%, 608% or 609% (not %)', l.line_no, l.code, l.purchase_account,
        right(l.purchase_account, 1), right(l.purchase_account, 1), right(l.purchase_account, 1), l.account_no;
    end if;
    if not v_credit and l.account_no not like l.purchase_account || '%' then
      raise exception 'Line %: material % is bought to account % (not %)', l.line_no, l.code, l.purchase_account, l.account_no;
    end if;
    if v_credit then
      -- la compra que se abona: la de la factura corregida; si trae el material en varias líneas, hay que elegir
      v_buy := null; v_buys := 0;
      if v_inv.corrected_invoice_id is not null then
        select count(*) into v_buys from erp.stock_moves b where b.invoice_id = v_inv.corrected_invoice_id and b.material_id = l.material_id and b.kind = 'purchase'
          and (l.corrected_line_no is null or b.invoice_line = l.corrected_line_no);
        if v_buys = 0 then raise exception 'Invoice % did not bring material % into the warehouse: register the credit memo without material', v_doc, l.code; end if;
        if v_buys > 1 then raise exception 'Invoice % brings material % in several lines: choose which one the credit memo corrects', v_doc, l.code; end if;
        select * into v_buy from erp.stock_moves b where b.invoice_id = v_inv.corrected_invoice_id and b.material_id = l.material_id and b.kind = 'purchase'
          and (l.corrected_line_no is null or b.invoice_line = l.corrected_line_no);
      elsif coalesce(l.quantity, 0) > 0 then
        raise exception 'To return material to the vendor, choose the invoice that brought it';
      elsif not exists (select 1 from erp.stock_moves b join erp.invoices o on o.id = b.invoice_id where b.material_id = l.material_id and b.kind = 'purchase'
                        and o.partner_id = v_inv.partner_id and b.move_date > (v_inv.posting_date - interval '1 year')::date and b.move_date <= v_inv.posting_date) then
        raise exception 'There are no purchases of material % to this vendor in the last twelve months', l.code;
      end if;
      perform erp.stock_post_move(jsonb_build_object('company_id', v_inv.company_id, 'material_id', l.material_id,
        'kind', case when coalesce(l.quantity, 0) > 0 then 'vendor_return' else 'price' end, 'date', v_inv.posting_date, 'qty', coalesce(l.quantity, 0),
        'amount', l.amount - erp.stock_line_nondeductible(p_invoice, l.line_no), 'credit_of', v_buy.id, 'invoice_id', p_invoice, 'invoice_line', l.line_no,
        'note', left(coalesce(l.description, v_inv.description), 200)));
      n := n + 1; continue;
    end if;
    perform erp.stock_post_move(jsonb_build_object('company_id', v_inv.company_id, 'material_id', l.material_id, 'kind', 'purchase',
      'date', v_inv.posting_date, 'qty', l.quantity, 'amount', l.amount + erp.stock_line_nondeductible(p_invoice, l.line_no), 'invoice_id', p_invoice, 'invoice_line', l.line_no,
      'note', coalesce(l.description, v_inv.description)));
    n := n + 1;
  end loop;
  return n;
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
  if v_type = 'purchase' and v_kind = 'credit_memo' then perform erp.stock_credit_guard(v_inv); end if;   -- 0166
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

CREATE OR REPLACE FUNCTION erp.stock_post_move(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_kind text := p->>'kind';
  v_date date := nullif(p->>'date', '')::date;
  v_qty numeric := round((p->>'qty')::numeric, 3);
  v_amount numeric;
  v_mat erp.materials; v_center erp.cost_centers; v_issue erp.stock_moves;
  v_bal numeric; v_left numeric; v_id uuid;
  v_order erp.work_orders;   -- 0121: el pedido del vale
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_mat from erp.materials where company_id = v_company
    and (id = nullif(p->>'material_id', '')::uuid or code = upper(btrim(p->>'material')));
  if not found then raise exception 'Unknown material: %', coalesce(p->>'material', p->>'material_id'); end if;
  if v_kind is null or v_kind not in ('purchase', 'issue', 'return', 'vendor_return', 'price') then raise exception 'Move type: purchase, issue voucher or return'; end if;
  if v_qty is null or v_qty < 0 or (v_qty = 0 and v_kind <> 'price') then raise exception 'The quantity must be greater than zero'; end if;
  -- las compras entran solo desde la factura recibida (erp.post_invoice, con material y cantidad en la línea)
  if v_kind in ('purchase', 'vendor_return', 'price') and (coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' or nullif(p->>'invoice_id', '') is null) then
    raise exception 'Purchases enter the warehouse from the received invoice (lines with material and quantity)';
  end if;
  perform erp.stock_check_move(v_company, v_mat.id, v_date);
  -- 0121 · el vale a un pedido (o la devolución de un vale de un pedido): el pedido tiene que seguir abierto
  if v_kind = 'issue' and nullif(btrim(p->>'order'), '') is not null then
    select * into v_order from erp.work_orders where company_id = v_company and code = upper(btrim(p->>'order'));
    if not found then raise exception 'Unknown order: %', p->>'order'; end if;
    perform erp.order_check_move(v_order, v_date);
  end if;
  select coalesce((select m.balance_qty from erp.stock_moves m where m.material_id = v_mat.id order by m.move_date desc, m.seq desc limit 1), 0)
  into v_bal;

  if v_kind = 'purchase' then
    v_amount := round(coalesce((p->>'amount')::numeric, v_qty * (p->>'price')::numeric), 2);
    if v_amount is null or v_amount <= 0 then raise exception 'The purchase needs its amount without taxes'; end if;
  elsif v_kind in ('vendor_return', 'price') then   -- 0166: los abonos del proveedor
    v_amount := round((p->>'amount')::numeric, 2);
    if v_amount is null or v_amount <= 0 then raise exception 'The credit memo needs its amount without taxes'; end if;
  elsif v_kind = 'issue' then
    select * into v_center from erp.cost_centers where company_id = v_company
      and (code = upper(btrim(p->>'center')) or (nullif(btrim(p->>'center'), '') is null and id = v_order.center_id));   -- 0121: el taller del pedido
    if not found then raise exception 'Choose the cost centre of the voucher'; end if;
    if v_center.kind <> 'production' then raise exception 'Materials go to a production centre (not to %)', v_center.code; end if;
    -- sin stock negativo
    if v_qty > v_bal then
      raise exception 'Not enough stock: there are % % of % and the voucher asks for %', v_bal, v_mat.unit, v_mat.code, v_qty;
    end if;
  else
    select * into v_issue from erp.stock_moves where id = nullif(p->>'return_of', '')::uuid and material_id = v_mat.id and kind = 'issue';
    if not found then raise exception 'Choose the issue voucher the material comes back from'; end if;
    select v_issue.qty_input - coalesce(sum(r.qty_input), 0) into v_left from erp.stock_moves r where r.return_of = v_issue.id;
    if v_qty > v_left then raise exception 'That voucher has only % % left to return', v_left, v_mat.unit; end if;
    select * into v_center from erp.cost_centers where id = v_issue.center_id;
    if v_issue.order_id is not null then   -- 0121: vuelve al pedido del vale, si sigue abierto
      select * into v_order from erp.work_orders where id = v_issue.order_id;
      perform erp.order_check_move(v_order, v_date);
    end if;
  end if;

  insert into erp.stock_moves (company_id, material_id, move_date, kind, qty_input, amount_input, center_id, return_of,
                               invoice_id, invoice_line, note, order_id, credit_of)
  values (v_company, v_mat.id, v_date, v_kind, v_qty, v_amount, v_center.id, v_issue.id,
          nullif(p->>'invoice_id', '')::uuid, (p->>'invoice_line')::smallint, nullif(btrim(p->>'note'), ''), v_order.id,
          nullif(p->>'credit_of', '')::uuid)
  returning id into v_id;
  perform erp.stock_revalue(v_mat.id);
  return erp.stock_move_json(v_id);
end $function$
;

CREATE OR REPLACE FUNCTION erp.stock_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_rows jsonb; v_accounts jsonb; v_mats jsonb; v_centers jsonb; v_fin numeric; v_fin_rows jsonb;
  v_pur numeric; v_cons numeric; v_diff numeric; v_var numeric; v_sm erp.stock_months; v_start date; v_spent numeric; v_credits numeric; v_bought jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  select start_date into v_start from erp.stock_settings where company_id = p_company;
  if v_start is null then raise exception 'Warehouse not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  select * into v_sm from erp.stock_months where company_id = p_company and year = p_year and month = p_month;

  -- por material: la valoración guardada (la del método de cada año)
  with mats as (select m.*, erp.stock_period_totals(erp.stock_rows(m.id), v_from, v_to) as t
                from erp.materials m where m.company_id = p_company)
  select jsonb_agg(jsonb_build_object('code', code, 'name', name, 'name_en', name_en, 'unit', unit, 'stock_account', stock_account,
                     'purchase_account', purchase_account) || t order by sort, code)
  into v_mats from mats;

  -- por cuenta de existencias: inicial, final y la variación (el asiento)
  select jsonb_agg(jsonb_build_object('stock_account', a.acc, 'variation_account', '61' || substr(a.acc, 2, 1),
           'opening', a.op, 'closing', a.cl, 'variation', a.cl - a.op) order by a.acc),
         coalesce(sum(a.cl - a.op), 0), coalesce(sum(a.pur), 0), coalesce(sum(a.cons), 0), coalesce(sum(a.dif), 0),
         coalesce(sum(a.sp), 0), coalesce(sum(a.cr), 0)
  into v_accounts, v_var, v_pur, v_cons, v_diff, v_spent, v_credits
  from (select x->>'stock_account' as acc, sum((x->>'opening_value')::numeric) as op, sum((x->>'closing_value')::numeric) as cl,
               sum((x->>'purchases')::numeric) as pur, sum((x->>'consumption')::numeric) as cons, sum((x->>'differences')::numeric) as dif,
               sum((x->>'spent')::numeric) as sp, sum((x->>'credits')::numeric) as cr
        from jsonb_array_elements(coalesce(v_mats, '[]')) x group by 1) a;

  -- las compras de la contabilidad del mes en las cuentas de compras de los materiales (0166: y sus 606, 608 y 609)
  select jsonb_agg(jsonb_build_object('account', f.account_no, 'amount', f.amount) order by f.account_no), coalesce(sum(f.amount), 0)
  into v_fin_rows, v_fin
  from (select g.account_no, sum(l.debit - l.credit) as amount
        from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
          and e.posting_date between v_from and v_to
          and exists (select 1 from erp.materials m where m.company_id = p_company and erp.stock_purchase_account(g.account_no) = m.purchase_account)
        group by g.account_no) f;

  -- 0166 · el cuadre, cuenta por cuenta: lo de la contabilidad frente a lo que entró en el kárdex
  select coalesce(jsonb_agg(jsonb_build_object('account', k.acc, 'financial', k.fin, 'kardex', k.kar, 'difference', k.fin - k.kar) order by k.acc), '[]')
  into v_bought
  from (select z.acc, sum(z.fin) as fin, sum(z.kar) as kar from (
          select erp.stock_purchase_account(y->>'account') as acc, (y->>'amount')::numeric as fin, 0::numeric as kar from jsonb_array_elements(coalesce(v_fin_rows, '[]')) y
          union all select y->>'purchase_account', 0, (y->>'purchases')::numeric from jsonb_array_elements(coalesce(v_mats, '[]')) y) z
        group by z.acc having sum(z.fin) <> 0 or sum(z.kar) <> 0) k;

  -- el consumo de los vales por centro (lo que leen los costes)
  select jsonb_agg(jsonb_build_object('center', c.code, 'name', c.name, 'name_en', c.name_en, 'account', x.acc, 'amount', x.amount) order by c.sort, c.code, x.acc)
  into v_centers
  from (select m.center_id, ma.purchase_account as acc, sum(case m.kind when 'issue' then m.amount else -m.amount end) as amount
        from erp.stock_moves m join erp.materials ma on ma.id = m.material_id
        where m.company_id = p_company and m.kind in ('issue', 'return') and m.move_date between v_from and v_to
        group by 1, 2) x join erp.cost_centers c on c.id = x.center_id;

  return jsonb_build_object('year', p_year, 'month', p_month, 'from', v_from, 'to', v_to, 'start_date', v_start,
    'active', v_from >= date_trunc('month', v_start)::date,
    'method', erp.stock_method(p_company, p_year),
    'status', case when v_sm.status = 'closed' then 'closed' else 'open' end,
    'entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date) from erp.journal_entries e where e.id = v_sm.entry_id),
    'materials', coalesce(v_mats, '[]'), 'accounts', coalesce(v_accounts, '[]'), 'centers', coalesce(v_centers, '[]'),
    'purchases_financial', v_fin, 'purchases_financial_rows', coalesce(v_fin_rows, '[]'), 'purchases_kardex', v_pur,
    'purchases_check', v_bought, 'credits', v_credits, 'spent_credits', v_spent,
    'variation', v_var, 'consumption', v_cons, 'differences', v_diff,
    'check', jsonb_build_object('left', v_fin - v_var, 'right', v_cons + v_diff - v_spent, 'difference', v_fin - v_var - v_cons - v_diff + v_spent,
                                'balanced', v_fin - v_var = v_cons + v_diff - v_spent
                                            and not exists (select 1 from jsonb_array_elements(v_bought) y where (y->>'difference')::numeric <> 0)),
    'previous_closed', not exists (
      select 1 from generate_series(date_trunc('month', v_start)::date, v_from - interval '1 month', interval '1 month') g
      where not exists (select 1 from erp.stock_months s where s.company_id = p_company and s.status = 'closed'
                        and s.year = extract(year from g)::int and s.month = extract(month from g)::int)));
end $function$
;

CREATE OR REPLACE FUNCTION erp.stock_close_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  s jsonb; a jsonb; v_date date; v_fy erp.fiscal_years; v_entry uuid; v_no int; v_n int := 0; v_id uuid;
  v_stock uuid; v_var_acc uuid; v_digits int; v_amt numeric; v_case text;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  perform pg_advisory_xact_lock(hashtext('stock_close:' || p_company::text));
  s := erp.stock_month(p_company, p_year, p_month);
  if not (s->>'active')::boolean then raise exception 'The warehouse starts on %: nothing to close in %/%', s->>'start_date', lpad(p_month::text, 2, '0'), p_year; end if;
  if s->>'status' = 'closed' then raise exception 'The warehouse of this month is already closed'; end if;
  if not (s->>'previous_closed')::boolean then raise exception 'An earlier warehouse month is still open: close it first'; end if;
  v_date := (s->>'to')::date;
  select * into v_fy from erp.fiscal_years where company_id = p_company and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if not (s#>>'{check,balanced}')::boolean and (s#>>'{check,difference}')::numeric = 0 then   -- 0166: el total puede cuadrar con dos cuentas mal
    raise exception 'The warehouse balances in total but not by account: %. Every purchase and credit memo of a material must enter through its invoice.',
      (select string_agg((y->>'account') || ' ' || (y->>'difference'), ', ') from jsonb_array_elements(s->'purchases_check') y where (y->>'difference')::numeric <> 0);
  end if;
  if not (s#>>'{check,balanced}')::boolean then
    raise exception 'The warehouse does not balance: purchases % − change in inventories % = % but vouchers and stock differences add up to % (difference %). Every purchase of a material must enter through its invoice.',
      s->>'purchases_financial', s->>'variation', s#>>'{check,left}', s#>>'{check,right}', s#>>'{check,difference}';
  end if;

  if exists (select 1 from jsonb_array_elements(s->'accounts') x where (x->>'variation')::numeric <> 0) then
    select posting_account_digits into v_digits from erp.companies where id = p_company;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
    values (p_company, v_fy.id, v_date, 'Cierre de almacén · existencias finales del kárdex · ' || lpad(p_month::text, 2, '0') || '/' || p_year)
    returning id into v_entry;
    for a in select * from jsonb_array_elements(s->'accounts') loop
      v_amt := (a->>'variation')::numeric;
      continue when v_amt = 0;
      select id into v_stock from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like (a->>'stock_account') || '%' order by account_no limit 1;
      if v_stock is null then
        v_stock := erp.create_posting_account(p_company, rpad(a->>'stock_account', v_digits - 1, '0') || '1',
                     case substr(a->>'stock_account', 2, 1) when '1' then 'Materias primas' else 'Otros aprovisionamientos' end);
      end if;
      select id into v_var_acc from erp.gl_accounts where company_id = p_company and account_type = 'posting' and account_no like (a->>'variation_account') || '%' order by account_no limit 1;
      if v_var_acc is null then
        v_var_acc := erp.create_posting_account(p_company, rpad(a->>'variation_account', v_digits - 1, '0') || '1',
                       case substr(a->>'stock_account', 2, 1) when '1' then 'Variación de existencias de materias primas' else 'Variación de existencias de otros aprovisionamientos' end);
      end if;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, p_company, v_n + 1, case when v_amt > 0 then v_stock else v_var_acc end, abs(v_amt), 0, 'Existencias finales del kárdex'),
        (v_entry, p_company, v_n + 2, case when v_amt > 0 then v_var_acc else v_stock end, 0, abs(v_amt), 'Existencias finales del kárdex');
      v_n := v_n + 2;
    end loop;
  end if;

  insert into erp.stock_months (company_id, year, month, status, entry_id, reverse_entry_id, summary, closed_at)
  values (p_company, p_year, p_month, 'closed', v_entry, null, s, now())
  on conflict (company_id, year, month) do update set status = 'closed', entry_id = excluded.entry_id, reverse_entry_id = null,
    summary = excluded.summary, closed_at = now()
  returning id into v_id;
  if v_entry is not null then v_no := erp.post_entry(v_entry); end if;

  -- Si la empresa es la de un caso, el asiento cuenta como el paso «cierre de almacén» de su lista
  select case_key into v_case from erp.companies where id = p_company;
  if v_entry is not null and v_case is not null then
    insert into erp.case_entries (company_id, n, entry_id)
    select p_company, st.n, v_entry from erp.case_steps st where st.case_key = v_case and st.screen = 'stock'
    order by st.n desc limit 1
    on conflict do nothing;
  end if;
  return jsonb_build_object('entry_no', v_no, 'variation', s->'variation', 'check', s->'check');
end $function$
;

CREATE OR REPLACE FUNCTION erp.save_stock_settings(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_start date := nullif(p->>'start_date', '')::date;
  v_method text := nullif(p->>'method', '');
  v_year int := coalesce((p->>'year')::int, extract(year from v_start)::int);
  v_old erp.stock_settings;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_old from erp.stock_settings where company_id = v_company;
  if v_start is null then v_start := v_old.start_date; end if;
  if v_start is null then raise exception 'Choose the day the warehouse starts'; end if;
  if v_method is not null and v_method not in ('average', 'fifo') then
    raise exception 'Valuation method: weighted average or FIFO (LIFO is not allowed, NRV 10)';
  end if;
  if v_old.start_date is distinct from v_start and exists (select 1 from erp.stock_moves where company_id = v_company and move_date < v_start) then
    raise exception 'There are warehouse moves before %: the warehouse cannot start later', v_start;
  end if;
  if v_method is not null and v_year is not null and erp.stock_method(v_company, v_year) <> v_method
     and exists (select 1 from erp.stock_moves where company_id = v_company and extract(year from move_date) = v_year) then
    raise exception 'The valuation method cannot change in a year with warehouse moves (%): choose it for the next year', v_year;
  end if;
  insert into erp.stock_settings (company_id, start_date) values (v_company, v_start)
  on conflict (company_id) do update set start_date = excluded.start_date, updated_at = now();
  if v_method is not null and v_year is not null then
    insert into erp.stock_methods (company_id, year, method) values (v_company, v_year, v_method)
    on conflict (company_id, year) do update set method = excluded.method;
  end if;
  return jsonb_build_object('previous_balance', erp.stock_previous_balance(v_company), 'start_date', v_start, 'year', v_year, 'method', erp.stock_method(v_company, coalesce(v_year, extract(year from v_start)::int)));
end $function$
;

CREATE OR REPLACE FUNCTION erp.stock_overview(p_company uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select case when p_company is null or not erp.can_read(p_company) then null else jsonb_build_object(
    'settings', (select jsonb_build_object('start_date', s.start_date) from erp.stock_settings s where s.company_id = p_company),
    'previous_balance', erp.stock_previous_balance(p_company),   -- 0166
    'methods', coalesce((select jsonb_agg(jsonb_build_object('year', m.year, 'method', m.method) order by m.year)
                         from erp.stock_methods m where m.company_id = p_company), '[]'),
    'materials', coalesce((select jsonb_agg(jsonb_build_object('code', ma.code, 'name', ma.name, 'name_en', ma.name_en, 'unit', ma.unit,
                     'stock_account', ma.stock_account, 'purchase_account', ma.purchase_account,
                     'balance_qty', coalesce(l.balance_qty, 0), 'balance_value', coalesce(l.balance_value, 0), 'avg_cost', l.avg_cost,
                     'last_date', l.move_date, 'moves', (select count(*) from erp.stock_moves x where x.material_id = ma.id))
                     order by ma.sort, ma.code)
                   from erp.materials ma
                   left join lateral (select v.balance_qty, v.balance_value, v.avg_cost, v.move_date from erp.stock_valuate(ma.id) with ordinality v
                                      order by v.ordinality desc limit 1) l on true   -- 0137: también tras un cambio de criterio
                   where ma.company_id = p_company), '[]'),
    'centers', coalesce((select jsonb_agg(jsonb_build_object('code', c.code, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code)
                         from erp.cost_centers c where c.company_id = p_company and c.kind = 'production'), '[]'),
    'months', coalesce((select jsonb_agg(jsonb_build_object('year', s.year, 'month', s.month, 'status', s.status) order by s.year, s.month)
                        from erp.stock_months s where s.company_id = p_company), '[]'),
    'last_move', (select max(m.move_date) from erp.stock_moves m where m.company_id = p_company),
    -- 0121: los pedidos abiertos (un vale puede ir a uno de ellos)
    'orders', coalesce((select jsonb_agg(jsonb_build_object('code', w.code, 'description', w.description, 'description_en', w.description_en,
                         'center', (select c.code from erp.cost_centers c where c.id = w.center_id)) order by w.code)
                       from erp.work_orders w where w.company_id = p_company and w.status = 'open'), '[]')) end;
$function$
;

CREATE OR REPLACE FUNCTION erp.cost_month_inputs(p_month uuid)
 RETURNS TABLE(id uuid, month_id uuid, company_id uuid, center_id uuid, product_id uuid, account text, concept text, description text, quantity numeric, unit text, amount numeric, sort integer, behavior text, source text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with m as (select cm.id, cm.company_id, erp.cost_has_payroll(cm.id) as pay, erp.stock_active(cm.company_id, cm.year, cm.month) as stock,
                    make_date(cm.year, cm.month, 1) as d0, (make_date(cm.year, cm.month, 1) + interval '1 month' - interval '1 day')::date as d1
             from erp.cost_months cm where cm.id = p_month),
  sv as (   -- 0120: los vales y los recuentos del mes
    select sm.center_id, ma.purchase_account as acc,
           sum(case sm.kind when 'issue' then sm.amount when 'return' then -sm.amount else 0 end) as consumption,
           sum(case when sm.kind = 'count' and sm.qty < 0 then sm.amount when sm.kind = 'count' then -sm.amount else 0 end) as diff,
           sum(case when sm.kind in ('vendor_return', 'price') then -coalesce(sm.spent_amount, 0) else 0 end) as spent   -- 0166
    from m join erp.stock_moves sm on sm.company_id = m.company_id and sm.move_date between m.d0 and m.d1
    join erp.materials ma on ma.id = sm.material_id
    where m.stock group by sm.center_id, ma.purchase_account),
  pl as (select * from erp.cost_payroll_labour(p_month)),
  outc as (select c.id from erp.cost_centers c join m on c.company_id = m.company_id where c.kind = 'outside' order by c.sort, c.code limit 1)
  select i.id, i.month_id, i.company_id, i.center_id, i.product_id, i.account, i.concept, i.description, i.quantity::numeric, i.unit,
         i.amount::numeric, i.sort, i.behavior, 'parte'
  from erp.cost_inputs i join m on m.id = i.month_id
  where not (m.pay and i.concept = 'labour') and not (m.stock and i.concept = 'material')
  union all
  select null, m.id, m.company_id, sv.center_id, null, sv.acc, 'material', 'Vales de almacén', null, null, sv.consumption,
         (800 + row_number() over (order by sv.acc))::int, null, 'stock'
  from m join sv on sv.center_id is not null where sv.consumption <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, sv.acc, 'other', 'Diferencias de inventario (gasto del periodo)', null, null,
         sum(sv.diff), (850 + row_number() over (order by sv.acc))::int, null, 'stock_difference'
  from m join sv on true join outc on true group by m.id, m.company_id, outc.id, sv.acc having sum(sv.diff) <> 0
  union all   -- 0166: la parte de los abonos del proveedor que corresponde a material ya gastado
  select null, m.id, m.company_id, outc.id, null, sv.acc, 'other', 'Abonos del proveedor de material ya gastado', null, null,
         sum(sv.spent), (870 + row_number() over (order by sv.acc))::int, null, 'stock_credit'
  from m join sv on true join outc on true group by m.id, m.company_id, outc.id, sv.acc having sum(sv.spent) <> 0
  union all
  select null, m.id, m.company_id, pl.center_id, null, '64', 'labour', 'Mano de obra de la nómina', pl.hours, null, pl.amount,
         (900 + row_number() over (order by c.sort, c.code))::int, 'fixed', 'payroll'
  from m join pl on pl.center_id is not null join erp.cost_centers c on c.id = pl.center_id
  where m.pay and pl.amount <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, '64', 'labour', 'Nómina sin horas por centro', 0, null, pl.amount, 990, 'fixed', 'payroll_unassigned'
  from m join pl on pl.center_id is null join outc on true
  where m.pay and pl.amount <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, '641', 'labour', 'Indemnizaciones (fuera del coste del producto)', null, null,
         sum(pl.indemnity), 991, 'fixed', 'payroll_indemnity'
  from m join pl on true join outc on true where m.pay group by m.id, m.company_id, outc.id having sum(pl.indemnity) <> 0
  union all
  select null, m.id, m.company_id, outc.id, null, '64', 'labour', 'Vacaciones del finiquito y su Seguridad Social (fuera del coste)', null, null,
         sum(pl.holidays), 992, 'fixed', 'payroll_holidays'
  from m join pl on true join outc on true where m.pay group by m.id, m.company_id, outc.id having sum(pl.holidays) <> 0;
$function$
;

CREATE OR REPLACE FUNCTION erp.cost_month_calc(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  m erp.cost_months; v_from date; v_to date; v_prev uuid; v_ready boolean;
  v_steps jsonb; v_products jsonb; v_scrap jsonb; v_wip jsonb; v_wh jsonb; v_balance jsonb; v_outside numeric; v_out jsonb;
  v_mat numeric; v_conv numeric; v_over numeric; v_prod numeric; v_fin numeric;
  v_finished numeric; v_wip_close numeric; v_wip_open numeric; v_abn numeric;
  v_sub numeric; v_subs jsonb; v_lines jsonb; v_by_center jsonb; v_by_product jsonb; v_standard jsonb;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  v_from := make_date(m.year, m.month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  v_prev := erp.cost_prev_month(p_month);
  -- ¿Están cerradas todas las anteriores? (si no, la existencia inicial aún puede cambiar)
  v_ready := not exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'draft'
                         and (x.year, x.month) < (m.year, m.month));

  -- Fase a fase, por producto: lo recibido del centro anterior + lo añadido en el centro − lo que se queda en curso −
  -- la merma anormal = lo que pasa al siguiente
  with recursive
  fl as (
    select f.product_id, f.center_id, c.code as center, c.sort, c.kind, c.out_unit, c.base, c.normal_scrap_pct,
           f.qty_in, f.qty_out, f.qty_scrap, f.wip_qty, f.wip_pct,
           case when c.normal_scrap_pct is null then f.qty_scrap
                else least(f.qty_scrap, round(f.qty_in * c.normal_scrap_pct / 100, 3)) end as normal_scrap,
           case when c.normal_scrap_pct is null then 0
                else greatest(f.qty_scrap - round(f.qty_in * c.normal_scrap_pct / 100, 3), 0) end as abnormal_scrap,
           coalesce(a.materials, 0) as materials, coalesce(a.conversion, 0) as conversion,
           coalesce(w.qty, 0) as open_qty, coalesce(w.value_material, 0) as open_m, coalesce(w.value_conversion, 0) as open_c,
           row_number() over (partition by f.product_id order by c.sort, c.code) as step
    from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id
    left join erp.cost_allocations(p_month) a on a.center_id = f.center_id and a.product_id = f.product_id
    left join erp.cost_wip w on w.month_id = v_prev and w.center_id = f.center_id and w.product_id = f.product_id
    where f.month_id = p_month),
  chain as (
    select fl.*, 0::numeric as received, s.*
    from fl cross join lateral erp.cost_step(0, fl.open_m, fl.open_c, fl.materials, fl.conversion, fl.qty_out, fl.wip_qty,
                                             fl.wip_pct, fl.abnormal_scrap) s
    where fl.step = 1
    union all
    select fl.*, ch.transferred, s.*
    from fl join chain ch on ch.product_id = fl.product_id and fl.step = ch.step + 1
    cross join lateral erp.cost_step(ch.transferred, fl.open_m, fl.open_c, fl.materials, fl.conversion, fl.qty_out, fl.wip_qty,
                                     fl.wip_pct, fl.abnormal_scrap) s)
  select jsonb_agg(jsonb_build_object('product', p.code, 'center', ch.center, 'step', ch.step, 'kind', ch.kind,
           'unit', ch.out_unit, 'base', ch.base, 'qty_in', ch.qty_in, 'qty_out', ch.qty_out, 'qty_scrap', ch.qty_scrap,
           'normal_scrap_pct', ch.normal_scrap_pct, 'normal_scrap', ch.normal_scrap, 'abnormal_scrap', ch.abnormal_scrap,
           'wip_qty', ch.wip_qty, 'wip_pct', ch.wip_pct, 'open_wip_qty', ch.open_qty, 'open_wip', ch.open_m + ch.open_c,
           'eq_mat', ch.eq_mat, 'eq_conv', ch.eq_conv, 'mat_unit', ch.mat_unit, 'conv_unit', ch.conv_unit,
           'received', ch.received, 'materials', ch.materials, 'conversion', ch.conversion,
           'added', ch.materials + ch.conversion, 'gross', ch.gross,
           'wip_material', ch.wip_mat, 'wip_conversion', ch.wip_conv, 'wip_value', ch.wip_mat + ch.wip_conv,
           'abnormal_cost', ch.abnormal_cost, 'accumulated', ch.transferred,
           'unit_cost', case when ch.qty_out > 0 then round(ch.transferred / ch.qty_out, 6) end)
           order by p.sort, p.code, ch.step) into v_steps
  from chain ch join erp.cost_products p on p.id = ch.product_id;

  -- Por producto: el coste de producción (lo que sale del último centro), las cajas y el coste por caja y por frasco
  select jsonb_agg(y.x order by y.sort, y.code) into v_products from (
    select p.sort, p.code, jsonb_build_object('product', p.code, 'name', p.name, 'name_en', p.name_en, 'jars_per_box', p.jars_per_box,
             'kg_per_jar', p.kg_per_jar, 'sale_price', p.sale_price,
             'cost', (s->>'accumulated')::numeric, 'boxes', (s->>'qty_out')::numeric,
             'per_box', case when (s->>'qty_out')::numeric > 0 then round((s->>'accumulated')::numeric / (s->>'qty_out')::numeric, 6) end,
             'per_jar', case when (s->>'qty_out')::numeric > 0 then round((s->>'accumulated')::numeric / (s->>'qty_out')::numeric / p.jars_per_box, 6) end,
             'sold', (select cs.boxes from erp.cost_sales cs where cs.month_id = p_month and cs.product_id = p.id)) as x
    from erp.cost_products p
    join lateral (select s from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code
                  order by (s->>'step')::int desc limit 1) last on true
    where p.company_id = m.company_id) y;

  -- La merma: la normal (informativa: al coste por unidad que entra, la absorben las unidades buenas) y la anormal
  -- (a la PyG: al coste por unidad buena esperada del centro)
  select jsonb_agg(jsonb_build_object('product', s->>'product', 'center', s->>'center', 'qty', (s->>'qty_scrap')::numeric,
           'normal_pct', (s->>'normal_scrap_pct')::numeric, 'normal_qty', (s->>'normal_scrap')::numeric,
           'unit_cost', round(((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 6),
           'cost', round((s->>'normal_scrap')::numeric * ((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 2),
           'abnormal_qty', (s->>'abnormal_scrap')::numeric,
           'abnormal_unit_cost', case when (s->>'abnormal_scrap')::numeric > 0
                                      then round((s->>'abnormal_cost')::numeric / (s->>'abnormal_scrap')::numeric, 6) end,
           'abnormal_cost', (s->>'abnormal_cost')::numeric)
           order by t.o) into v_scrap
  from jsonb_array_elements(coalesce(v_steps, '[]')) with ordinality as t(s, o)
  where (s->>'qty_scrap')::numeric > 0 and (s->>'qty_in')::numeric > 0;

  -- La producción en curso: la final (del mes) y la inicial (del mes anterior cerrado)
  select jsonb_agg(jsonb_build_object('product', s->>'product', 'center', s->>'center', 'unit', s->>'unit',
           'qty', (s->>'wip_qty')::numeric, 'pct', (s->>'wip_pct')::numeric,
           'eq_conv', (s->>'wip_qty')::numeric * (s->>'wip_pct')::numeric / 100,
           'mat_unit', (s->>'mat_unit')::numeric, 'conv_unit', (s->>'conv_unit')::numeric,
           'value_material', (s->>'wip_material')::numeric, 'value_conversion', (s->>'wip_conversion')::numeric,
           'value', (s->>'wip_value')::numeric, 'open_qty', (s->>'open_wip_qty')::numeric, 'open_value', (s->>'open_wip')::numeric)
           order by t.o) into v_wip
  from jsonb_array_elements(coalesce(v_steps, '[]')) with ordinality as t(s, o)
  where (s->>'wip_qty')::numeric > 0 or (s->>'open_wip')::numeric <> 0;

  -- Totales de la analítica
  select coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept = 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept <> 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'finished'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'outside'), 0)
  into v_mat, v_conv, v_over, v_outside
  from erp.cost_month_inputs(p_month) i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month;
  v_prod := v_mat + v_conv + v_over;
  select coalesce(sum((x->>'cost')::numeric), 0) into v_finished from jsonb_array_elements(coalesce(v_products, '[]')) x;
  select coalesce(sum((x->>'wip_value')::numeric), 0), coalesce(sum((x->>'open_wip')::numeric), 0),
         coalesce(sum((x->>'abnormal_cost')::numeric), 0)
  into v_wip_close, v_wip_open, v_abn from jsonb_array_elements(coalesce(v_steps, '[]')) x;

  -- v0.74.0 · La subactividad de cada centro (norma 4.ª.2.b): fuera del coste, a la PyG
  select jsonb_agg(jsonb_build_object('center', c.code, 'name', c.name, 'name_en', c.name_en, 'unit', c.out_unit, 'base', c.base,
           'capacity', s.capacity, 'activity', s.activity,
           'pct', case when s.capacity > 0 then round(s.activity / s.capacity * 100, 2) end,
           'fixed', s.fixed_cost, 'variable', s.variable_cost, 'actual', s.fixed_cost + s.variable_cost,
           'subactivity', s.subactivity, 'absorbed', s.fixed_cost + s.variable_cost - s.subactivity,
           'rate', case when s.activity > 0 then round((s.fixed_cost + s.variable_cost - s.subactivity) / s.activity, 6) end)
           order by c.sort, c.code), coalesce(sum(s.subactivity), 0)
  into v_subs, v_sub
  from erp.cost_subactivity(p_month) s join erp.cost_centers c on c.id = s.center_id
  where exists (select 1 from erp.cost_flows f where f.month_id = p_month and f.center_id = s.center_id);

  -- v0.74.0 · Las desviaciones frente a la ficha de costo del año, sobre el trabajo hecho en el mes:
  --   precio:      (precio real − estándar) × cantidad real
  --   cantidad:    (cantidad real − norma × trabajo del mes) × precio estándar
  --   conversión:  conversión que entra en el coste (real − subactividad) − tasa estándar × actividad real
  --   rendimiento: la merma anormal (capa 2), que ya va a la PyG
  -- El trabajo del mes en cajas sale de la norma de la base del centro (la línea de conversión de la ficha): así cada
  -- centro se mide en su unidad y la producción en curso inicial no se compara con el estándar del mes.
  with act as (select * from erp.cost_activity(p_month)),
  al as (select * from erp.cost_allocations(p_month)),
  sl as (select * from erp.cost_standard_lines(m.company_id, m.year)),
  conv_std as (select sl.product_id, sl.center_id, sl.norm, sl.price from sl where sl.kind = 'conversion'),
  real_m as (
    select i.center_id, i.product_id, i.description, sum(coalesce(i.quantity, 0)) as q, sum(i.amount) as a
    from erp.cost_month_inputs(p_month) i where i.month_id = p_month and i.concept = 'material' and i.product_id is not null
    group by i.center_id, i.product_id, i.description),
  std_m as (
    select sl.* from sl where sl.kind = 'material'
      and exists (select 1 from act where act.center_id = sl.center_id and act.product_id = sl.product_id)),
  mat as (
    select coalesce(s.center_id, r.center_id) as center_id, coalesce(s.product_id, r.product_id) as product_id,
           coalesce(s.concept, r.description) as concept, s.unit, coalesce(r.q, 0) as q, coalesce(r.a, 0) as a, s.price as sp,
           case when s.product_id is not null then round(a.eu_mat * s.norm / nullif(cs.norm, 0), 3) end as sq, coalesce(s.sort, 999) as sort
    from std_m s full join real_m r on r.center_id = s.center_id and r.product_id = s.product_id and r.description = s.concept
    left join conv_std cs on cs.center_id = coalesce(s.center_id, r.center_id) and cs.product_id = coalesce(s.product_id, r.product_id)
    left join act a on a.center_id = coalesce(s.center_id, r.center_id) and a.product_id = coalesce(s.product_id, r.product_id)),
  lines as (
    -- materiales: precio y cantidad
    select x.center_id, x.product_id, 'price' as type, x.concept, x.unit, x.q as actual_qty, x.sq as std_qty,
           case when x.q > 0 then round(x.a / x.q, 6) end as actual_price, x.sp as std_price,
           x.a as actual, round(coalesce(x.sq, 0) * coalesce(x.sp, 0), 2) as standard,
           case when x.sp is null then 0 else round(x.a - x.q * x.sp, 2) end as amount, x.sort
    from mat x
    union all
    select x.center_id, x.product_id, 'quantity', x.concept, x.unit, x.q, x.sq,
           case when x.q > 0 then round(x.a / x.q, 6) end, x.sp, x.a, round(coalesce(x.sq, 0) * coalesce(x.sp, 0), 2),
           case when x.sp is null then x.a else round((x.q - coalesce(x.sq, 0)) * x.sp, 2) end, x.sort
    from mat x
    union all
    -- conversión: presupuesto (ya sin la subactividad)
    select a.center_id, a.product_id, 'conversion', 'conversion', c.out_unit, a.eu_conv, a.eu_conv, null, cs.price,
           coalesce(al.conversion, 0), round(a.eu_conv * cs.price, 2), coalesce(al.conversion, 0) - round(a.eu_conv * cs.price, 2), 1000
    from act a join conv_std cs on cs.center_id = a.center_id and cs.product_id = a.product_id
    join erp.cost_centers c on c.id = a.center_id
    left join al on al.center_id = a.center_id and al.product_id = a.product_id
    union all
    -- rendimiento: la merma anormal (ya va a la PyG)
    select c.id, p.id, 'yield', 'abnormal_scrap', s->>'unit', (s->>'abnormal_scrap')::numeric, 0, null, null,
           (s->>'abnormal_cost')::numeric, 0, (s->>'abnormal_cost')::numeric, 1001
    from jsonb_array_elements(coalesce(v_steps, '[]')) s
    join erp.cost_centers c on c.company_id = m.company_id and c.code = s->>'center'
    join erp.cost_products p on p.company_id = m.company_id and p.code = s->>'product'
    where (s->>'abnormal_cost')::numeric <> 0)
  select jsonb_agg(jsonb_build_object('center', c.code, 'product', p.code, 'type', l.type, 'concept', l.concept, 'unit', l.unit,
           'actual_qty', l.actual_qty, 'std_qty', l.std_qty, 'actual_price', l.actual_price, 'std_price', l.std_price,
           'actual', l.actual, 'standard', l.standard, 'amount', l.amount)
           order by c.sort, c.code, p.sort, p.code, l.sort, l.type desc)
  into v_lines
  from lines l join erp.cost_centers c on c.id = l.center_id join erp.cost_products p on p.id = l.product_id
;

  -- Resumen por centro y por producto: precio + cantidad + conversión = desviación; el rendimiento, aparte (a la PyG)
  select jsonb_agg(jsonb_build_object('center', z.k, 'price', z.pr, 'quantity', z.qt, 'conversion', z.cv, 'yield', z.yl,
           'total', z.pr + z.qt + z.cv) order by z.o, z.k) into v_by_center
  from (select x->>'center' as k, min(c.sort) as o,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'price'), 0) as pr,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'quantity'), 0) as qt,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'conversion'), 0) as cv,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'yield'), 0) as yl
        from jsonb_array_elements(coalesce(v_lines, '[]')) x join erp.cost_centers c on c.company_id = m.company_id and c.code = x->>'center'
        group by x->>'center') z;
  select jsonb_agg(jsonb_build_object('product', z.k, 'price', z.pr, 'quantity', z.qt, 'conversion', z.cv, 'yield', z.yl,
           'total', z.pr + z.qt + z.cv) order by z.o, z.k) into v_by_product
  from (select x->>'product' as k, min(p.sort) as o,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'price'), 0) as pr,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'quantity'), 0) as qt,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'conversion'), 0) as cv,
               coalesce(sum((x->>'amount')::numeric) filter (where x->>'type' = 'yield'), 0) as yl
        from jsonb_array_elements(coalesce(v_lines, '[]')) x join erp.cost_products p on p.company_id = m.company_id and p.code = x->>'product'
        group by x->>'product') z;

  -- Real frente a estándar, por producto: real + en curso final + merma anormal = en curso inicial + estándar del
  -- trabajo del mes + desviaciones (check = 0). Sin producción en curso, real − cajas × estándar por caja = desviación.
  select jsonb_agg(jsonb_build_object('product', y.code, 'boxes', y.boxes, 'std_per_box', y.spb,
           'std_cost', round(y.boxes * y.spb, 2), 'std_work', y.sw, 'opening_wip', y.ow, 'closing_wip', y.cw, 'abnormal', y.ab,
           'real', y.real, 'real_per_box', case when y.boxes > 0 then round(y.real / y.boxes, 6) end,
           'per_box_difference', case when y.boxes > 0 and y.spb is not null then round(y.real / y.boxes - y.spb, 6) end,
           'variance', y.var, 'check', y.real + y.cw + y.ab - y.ow - y.sw - y.var) order by y.sort, y.code)
  into v_standard
  from (
    select p.code, p.sort, (x->>'boxes')::numeric as boxes, (x->>'cost')::numeric as real,
           (select round(sum(sl.amount), 6) from erp.cost_standard_lines(m.company_id, m.year) sl where sl.product_id = p.id) as spb,
           coalesce((select sum((l->>'standard')::numeric) from jsonb_array_elements(coalesce(v_lines, '[]')) l
                     where l->>'product' = p.code and l->>'type' in ('price', 'conversion')), 0) as sw,
           coalesce((select sum((s->>'open_wip')::numeric) from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code), 0) as ow,
           coalesce((select sum((s->>'wip_value')::numeric) from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code), 0) as cw,
           coalesce((select sum((s->>'abnormal_cost')::numeric) from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code), 0) as ab,
           coalesce((select (b->>'total')::numeric from jsonb_array_elements(coalesce(v_by_product, '[]')) b where b->>'product' = p.code), 0) as var
    from erp.cost_products p join jsonb_array_elements(coalesce(v_products, '[]')) x on x->>'product' = p.code
    where p.company_id = m.company_id
      and exists (select 1 from erp.cost_standards s where s.product_id = p.id and s.year = m.year)) y;

  -- El almacén de productos terminados a precio medio ponderado, con la existencia inicial del mes anterior cerrado:
  -- coste medio = (valor inicial + coste del mes) / (cajas iniciales + producidas); valor final = cajas finales × valor
  -- total / cajas totales, redondeado a céntimos
  select jsonb_agg(jsonb_build_object('product', z.code, 'opening_boxes', z.ob, 'opening_value', z.ov, 'produced', z.boxes,
           'production_cost', z.cost, 'sold', z.sold, 'closing_boxes', z.ob + z.boxes - z.sold,
           'unit_cost', round((z.ov + z.cost) / nullif(z.ob + z.boxes, 0), 6),
           'closing_value', coalesce(round((z.ob + z.boxes - z.sold) * (z.ov + z.cost) / nullif(z.ob + z.boxes, 0), 2), 0))
           order by z.sort, z.code) into v_wh
  from (
    select p.code, p.sort, (x->>'boxes')::numeric as boxes, (x->>'cost')::numeric as cost, coalesce((x->>'sold')::numeric, 0) as sold,
           coalesce(v.closing_boxes, 0) as ob, coalesce(v.closing_value, 0) as ov
    from erp.cost_products p
    join jsonb_array_elements(coalesce(v_products, '[]')) x on x->>'product' = p.code
    left join erp.cost_valuations v on v.month_id = v_prev and v.product_id = p.id
    where p.company_id = m.company_id) z;

  -- Lo no incorporable, por centro y cuenta
  select jsonb_agg(jsonb_build_object('center', c.code, 'account', i.account, 'description', i.description, 'amount', i.amount)
                   order by c.code, i.sort) into v_out
  from erp.cost_month_inputs(p_month) i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month and c.kind = 'outside';

  -- El cuadre: por cuenta del grupo 6, la analítica frente a la financiera del mes. Cada subcuenta de la financiera va
  -- a la cuenta de la analítica que más se le parece (el prefijo más largo); lo que no encaja sale en «6» (otras).
  with codes as (select distinct i.account as code from erp.cost_month_inputs(p_month) i where i.month_id = p_month),
  ana as (select i.account as code, sum(i.amount) as amount from erp.cost_month_inputs(p_month) i where i.month_id = p_month group by i.account),
  fin_lines as (
    select case when g.account_no ~ '^61[12]' and erp.stock_active(m.company_id, m.year, m.month)
                then '60' || substr(g.account_no, 3)
                when g.account_no ~ '^60[689][12]' and erp.stock_active(m.company_id, m.year, m.month) then '60' || substr(g.account_no, 4)   -- 0166
                else g.account_no end as account_no,   -- 0120
           sum(l.debit - l.credit) as amount
    from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = m.company_id and e.status = 'posted' and e.entry_type = 'normal'
      and e.posting_date between v_from and v_to and g.account_no like '6%'
    group by 1),
  fin as (
    select coalesce((select c.code from codes c where fl.account_no like c.code || '%' order by length(c.code) desc limit 1), '6') as code,
           sum(fl.amount) as amount
    from fin_lines fl group by 1),
  rows as (
    select coalesce(a.code, f.code) as code, coalesce(a.amount, 0) as analytic, coalesce(f.amount, 0) as financial
    from ana a full join fin f on f.code = a.code)
  select jsonb_agg(jsonb_build_object('account', r.code, 'analytic', r.analytic, 'financial', r.financial,
                   'difference', r.analytic - r.financial,
                   'name', (select g.name from erp.gl_accounts g where g.company_id = m.company_id and g.account_no = r.code limit 1),
                   'name_en', (select g.name_en from erp.gl_accounts g where g.company_id = m.company_id and g.account_no = r.code limit 1))
                   order by r.code), coalesce(sum(r.financial), 0)
  into v_balance, v_fin from rows r;

  return jsonb_build_object(
    'month', jsonb_build_object('id', m.id, 'company_id', m.company_id, 'year', m.year, 'month', m.month, 'status', m.status,
               'from', v_from, 'to', v_to, 'previous_closed', v_ready,
               'close_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                               from erp.journal_entries e where e.id = m.close_entry_id),
               'reverse_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                                 from erp.journal_entries e where e.id = m.reverse_entry_id),
               'wip_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                             from erp.journal_entries e where e.id = m.wip_entry_id),
               'wip_reverse_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                                     from erp.journal_entries e where e.id = m.wip_reverse_entry_id)),
    'steps', coalesce(v_steps, '[]'), 'products', coalesce(v_products, '[]'), 'scrap', coalesce(v_scrap, '[]'),
    'wip', coalesce(v_wip, '[]'), 'warehouse', coalesce(v_wh, '[]'),
    'outside', coalesce(v_out, '[]'),
    'totals', jsonb_build_object('materials', v_mat, 'conversion', v_conv, 'overhead', v_over, 'production', v_prod,
               'outside', v_outside, 'analytic', v_prod + v_outside, 'financial', v_fin, 'difference', v_prod + v_outside - v_fin,
               'finished', v_finished, 'wip_closing', v_wip_close, 'wip_opening', v_wip_open, 'abnormal', v_abn,
               'wip_variation', v_wip_close - v_wip_open, 'subactivity', v_sub),
    -- Dónde ha ido el coste incurrido en fábrica: terminado + en curso (variación) + merma anormal + subactividad = incurrido
    'destination', jsonb_build_object('incurred', v_prod, 'finished', v_finished, 'wip', v_wip_close, 'wip_opening', v_wip_open,
               'abnormal', v_abn, 'subactivity', v_sub, 'outside', v_outside,
               'difference', v_prod + v_wip_open - v_finished - v_wip_close - v_abn - v_sub),
    -- v0.74.0 · la subactividad por centro y las desviaciones frente a la ficha de costo del año
    'subactivity', coalesce(v_subs, '[]'),
    'variances', jsonb_build_object('lines', coalesce(v_lines, '[]'), 'by_center', coalesce(v_by_center, '[]'),
               'by_product', coalesce(v_by_product, '[]'), 'standard', coalesce(v_standard, '[]'),
               'total', coalesce((select sum((b->>'total')::numeric) from jsonb_array_elements(coalesce(v_by_product, '[]')) b), 0)),
    -- v0.80.0 · de dónde sale la mano de obra del mes: de la nómina (si la hay) o del parte
    'payroll', erp.cost_payroll_summary(p_month),
    'balance', coalesce(v_balance, '[]'),
    'balanced', coalesce(v_balance, '[]') <> '[]'::jsonb
                and not exists (select 1 from jsonb_array_elements(v_balance) b where (b->>'difference')::numeric <> 0),
    'valuations', coalesce((select jsonb_agg(jsonb_build_object('product', p.code, 'opening_boxes', v.opening_boxes,
                      'opening_value', v.opening_value, 'produced', v.produced, 'production_cost', v.production_cost,
                      'sold', v.sold, 'closing_boxes', v.closing_boxes, 'unit_cost', v.unit_cost, 'closing_value', v.closing_value)
                      order by p.sort, p.code)
                    from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = m.id), '[]'));
end $function$
;

CREATE OR REPLACE FUNCTION erp.order_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; r erp.overhead_rates; om erp.order_months; v_prev erp.order_months;
  v_lines jsonb; v_orders jsonb := '[]'; x record; c jsonb; v_state text; v_prev_cost numeric; v_wip_real numeric;
  v_lab numeric; v_fixed numeric; v_var numeric; v_admin numeric; v_real numeric; v_applied numeric; v_hours numeric; v_normal numeric;
  v_idle numeric; v_rem numeric; v_small boolean; v_rule text; v_cos_rem numeric := 0;
  v_alloc jsonb := '{}'; v_cum numeric := 0; v_prevround numeric := 0; v_share numeric;
  v_wip numeric := 0; v_fin numeric := 0; v_wip0 numeric := 0; v_fin0 numeric := 0; v_cogs numeric := 0;
  v_sales numeric; v_g6 numeric; v_cons numeric; v_diff numeric; v_noorder numeric; v_base_pyg numeric; v_result numeric;
  v_stock boolean;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Order month not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  select * into r from erp.overhead_rates where company_id = p_company and year = p_year;
  select * into om from erp.order_months where company_id = p_company and year = p_year and month = p_month;
  select * into v_prev from erp.order_months where company_id = p_company and status = 'closed' and (year, month) < (p_year, p_month)
  order by year desc, month desc limit 1;
  v_wip0 := coalesce((v_prev.summary->>'wip')::numeric, 0);
  v_fin0 := coalesce((v_prev.summary->>'finished')::numeric, 0);
  v_stock := erp.stock_active(p_company, p_year, p_month);

  -- Costes reales del mes
  select coalesce(sum(amount) filter (where concept = 'labour'), 0), coalesce(sum(amount) filter (where concept = 'overhead_fixed'), 0),
         coalesce(sum(amount) filter (where concept = 'overhead_variable'), 0), coalesce(sum(amount) filter (where concept = 'admin'), 0)
  into v_lab, v_fixed, v_var, v_admin
  from erp.order_month_costs where company_id = p_company and year = p_year and month = p_month;
  v_real := v_fixed + v_var;

  -- Las líneas del mes y la actividad
  select coalesce(sum(applied), 0), coalesce(sum(machine_hours), 0) into v_applied, v_hours from erp.order_month_lines(p_company, p_year, p_month);
  v_normal := case when r.normal_hours is not null then round(r.normal_hours / 12, 2) end;
  v_idle := erp.order_idle_cost(v_fixed, v_hours, coalesce(v_normal, 0));
  v_rem := v_real - v_idle - v_applied;
  v_small := erp.order_remainder_small(v_rem, v_applied);
  v_rule := case when v_rem = 0 then 'none' when v_small then 'cost_of_sales' else 'allocate' end;

  -- El estado de cada pedido a fin de mes y su reparto del resto (redondeo acumulado en orden de código)
  for x in select l.*, w.status as cur_status, w.finish_date, w.delivery_date, w.price, w.description, w.description_en
           from erp.order_month_lines(p_company, p_year, p_month) l join erp.work_orders w on w.id = l.order_id order by l.code loop
    v_cum := v_cum + coalesce(x.applied, 0);
    v_share := case when v_applied > 0 then round(v_rem * v_cum / v_applied, 2) - v_prevround else 0 end;
    v_prevround := v_prevround + v_share;
    v_state := case when x.delivery_date is not null and x.delivery_date <= v_to then 'delivered'
                    when x.finish_date is not null and x.finish_date <= v_to then 'finished' else 'wip' end;
    if v_rule = 'allocate' or (v_rule = 'cost_of_sales' and v_rem < 0 and v_state = 'wip') then
      v_alloc := v_alloc || jsonb_build_object(x.code, v_share);
    end if;
    v_orders := v_orders || jsonb_build_object('order_id', x.order_id, 'code', x.code, 'description', x.description,
      'description_en', x.description_en, 'state', v_state, 'price', x.price, 'material', x.material, 'labour_hours', x.labour_hours,
      'labour', x.labour, 'hour_cost', x.hour_cost, 'machine_hours', x.machine_hours, 'applied', x.applied,
      'adjustment', coalesce((v_alloc->>x.code)::numeric, 0));
  end loop;
  v_cos_rem := v_rem - coalesce((select sum(value::numeric) from jsonb_each_text(v_alloc)), 0);

  -- El coste acumulado de cada pedido a fin de mes (lo anterior + lo de este mes + su reparto)
  select coalesce(jsonb_agg(o), '[]') into v_lines from (
    select o || jsonb_build_object('previous', p.prev, 'cost',
             p.prev + (o->>'material')::numeric + coalesce((o->>'labour')::numeric, 0) + coalesce((o->>'applied')::numeric, 0) + (o->>'adjustment')::numeric) as o
    from jsonb_array_elements(v_orders) o
    cross join lateral (select (erp.order_cost_to((o->>'order_id')::uuid, extract(year from v_from - 1)::int,
                                                  extract(month from v_from - 1)::int)->>'total')::numeric as prev) p) z;
  -- Los pedidos sin actividad este mes que siguen en curso o terminados (vienen de antes)
  for x in select w.* from erp.work_orders w where w.company_id = p_company
           and not exists (select 1 from jsonb_array_elements(v_lines) o where (o->>'order_id')::uuid = w.id)
           and (w.delivery_date is null or w.delivery_date >= v_from)
           and exists (select 1 from erp.order_activity_months(p_company) a where (a.year, a.month) < (p_year, p_month)) loop
    c := erp.order_cost_to(x.id, p_year, p_month);
    continue when (c->>'total')::numeric = 0;
    v_state := case when x.delivery_date is not null and x.delivery_date <= v_to then 'delivered'
                    when x.finish_date is not null and x.finish_date <= v_to then 'finished' else 'wip' end;
    v_lines := v_lines || jsonb_build_object('order_id', x.id, 'code', x.code, 'description', x.description, 'description_en', x.description_en,
      'state', v_state, 'price', x.price, 'material', 0, 'labour_hours', 0, 'labour', 0, 'machine_hours', 0, 'applied', 0, 'adjustment', 0,
      'previous', (c->>'total')::numeric, 'cost', (c->>'total')::numeric);
  end loop;

  select coalesce(sum((o->>'cost')::numeric) filter (where o->>'state' = 'wip'), 0),
         coalesce(sum((o->>'cost')::numeric) filter (where o->>'state' = 'finished'), 0),
         coalesce(sum((o->>'cost')::numeric) filter (where o->>'state' = 'delivered'), 0)
  into v_wip, v_fin, v_cogs from jsonb_array_elements(v_lines) o;

  -- La producción en curso nunca por encima del coste real (norma 2.ª.4): su coste real lleva su parte de los
  -- indirectos reales sin la subactividad
  select coalesce(sum((o->>'previous')::numeric + (o->>'material')::numeric + coalesce((o->>'labour')::numeric, 0)
           + case when v_applied > 0 then round((v_real - v_idle) * (o->>'applied')::numeric / v_applied, 2) else 0 end), 0)
  into v_wip_real from jsonb_array_elements(v_lines) o where o->>'state' = 'wip';

  -- Contabilidad del mes: ventas (grupo 70), grupo 6, y el cuadre con el kárdex y los costes del mes
  select coalesce(sum(l.credit - l.debit) filter (where g.account_no like '70%'), 0),
         coalesce(sum(l.debit - l.credit) filter (where g.account_no like '6%'), 0),
         coalesce(sum(l.credit - l.debit) filter (where g.account_no ~ '^[67]'), 0)
  into v_sales, v_g6, v_base_pyg
  from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal' and e.posting_date between v_from and v_to
    and not exists (select 1 from erp.order_months m where m.company_id = p_company
                    and (e.id in (m.entry_id, m.reverse_entry_id) or e.reversal_of = m.entry_id));
  select coalesce(sum(case m.kind when 'issue' then m.amount when 'return' then -m.amount end) filter (where m.kind in ('issue', 'return')), 0),
         coalesce(sum(case when m.qty < 0 then m.amount else -m.amount end) filter (where m.kind = 'count'), 0)
         - coalesce(sum(m.spent_amount) filter (where m.kind in ('vendor_return', 'price')), 0),   -- 0166: los abonos de lo ya gastado
         coalesce(sum(case m.kind when 'issue' then m.amount when 'return' then -m.amount end) filter (where m.kind in ('issue', 'return') and m.order_id is null), 0)
  into v_cons, v_diff, v_noorder
  from erp.stock_moves m where m.company_id = p_company and m.move_date between v_from and v_to;

  v_result := v_sales - v_cogs - v_cos_rem - v_idle - v_admin - v_diff - v_noorder;

  return jsonb_build_object('year', p_year, 'month', p_month, 'from', v_from, 'to', v_to,
    'status', case when om.status = 'closed' then 'closed' else 'open' end,
    'entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date) from erp.journal_entries e where e.id = om.entry_id),
    'stock_active', v_stock,
    'rate', case when r.year is not null then jsonb_build_object('year', r.year, 'budget_fixed', r.budget_fixed, 'budget_variable', r.budget_variable,
              'normal_hours', r.normal_hours, 'rate', r.rate, 'rate_fixed', r.rate_fixed, 'rate_variable', r.rate_variable) end,
    'orders', v_lines,
    'costs', coalesce((select jsonb_agg(jsonb_build_object('concept', concept, 'account', account, 'description', description, 'amount', amount) order by sort)
                       from erp.order_month_costs where company_id = p_company and year = p_year and month = p_month), '[]'),
    'labour', v_lab, 'labour_hours', (select coalesce(sum(labour_hours), 0) from erp.order_month_lines(p_company, p_year, p_month)),
    'hour_cost', (select max(hour_cost) from erp.order_month_lines(p_company, p_year, p_month)),
    'overhead', jsonb_build_object('real', v_real, 'fixed', v_fixed, 'variable', v_var, 'applied', v_applied, 'difference', v_real - v_applied,
      'actual_hours', v_hours, 'normal_hours', v_normal, 'idle', v_idle, 'remainder', v_rem,
      'remainder_pct', case when v_applied > 0 then round(abs(v_rem) * 100 / v_applied, 1) end,
      'rule', v_rule, 'remainder_to_cos', v_cos_rem, 'allocated', v_rem - v_cos_rem, 'allocation', v_alloc),
    'wip', v_wip, 'finished', v_fin, 'wip_opening', v_wip0, 'finished_opening', v_fin0, 'wip_real', v_wip_real,
    'management', jsonb_build_object('sales', v_sales, 'cost_of_orders', v_cogs, 'margin', v_sales - v_cogs, 'remainder', v_cos_rem,
      'idle', v_idle, 'admin', v_admin, 'stock_differences', v_diff, 'material_without_order', v_noorder, 'result', v_result),
    'accounting', jsonb_build_object('before_close', v_base_pyg, 'wip_variation', v_wip - v_wip0, 'finished_variation', v_fin - v_fin0,
      'result', v_base_pyg + v_wip - v_wip0 + v_fin - v_fin0),
    'check', jsonb_build_object('group6', v_g6, 'materials', v_cons + v_diff, 'costs', v_lab + v_real + v_admin,
      'difference', v_g6 - v_cons - v_diff - v_lab - v_real - v_admin, 'balanced', v_g6 = v_cons + v_diff + v_lab + v_real + v_admin),
    'previous_closed', not exists (select 1 from erp.order_activity_months(p_company) a where (a.year, a.month) < (p_year, p_month)
                        and not exists (select 1 from erp.order_months m where m.company_id = p_company and m.status = 'closed'
                                        and m.year = a.year and m.month = a.month)),
    'later_closed', exists (select 1 from erp.order_months m where m.company_id = p_company and m.status = 'closed' and (m.year, m.month) > (p_year, p_month)));
end $function$
;

CREATE OR REPLACE FUNCTION erp.post_entry(p_entry uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  v_e       erp.journal_entries;
  v_debit   numeric(15,2);
  v_credit  numeric(15,2);
  v_lines   int;
  v_period  erp.accounting_periods;
  v_fy      erp.fiscal_years;
  v_no      int;
begin
  select * into v_e from erp.journal_entries where id = p_entry for update;
  if not found then
    raise exception 'Entry not found (or no permission)';
  end if;
  if v_e.status <> 'draft' then
    raise exception 'Entry is already posted with number %', v_e.entry_no;
  end if;

  select coalesce(sum(debit), 0), coalesce(sum(credit), 0), count(*)
  into v_debit, v_credit, v_lines
  from erp.journal_lines where entry_id = p_entry;

  if v_lines < 2 then
    raise exception 'An entry needs at least 2 lines (it has %)', v_lines;
  end if;
  if v_debit <> v_credit then
    raise exception 'Unbalanced entry: debit % ≠ credit % (difference %)', v_debit, v_credit, v_debit - v_credit;
  end if;

  -- Bloqueo por ejercicio: si dos usuarios contabilizan a la vez, uno espera → sin huecos ni duplicados
  perform pg_advisory_xact_lock(hashtext(v_e.fiscal_year_id::text));
  select * into v_fy from erp.fiscal_years where id = v_e.fiscal_year_id;
  if v_fy.status <> 'open' then
    raise exception 'Fiscal year % is closed', v_fy.year;
  end if;

  select * into v_period from erp.accounting_periods
  where fiscal_year_id = v_e.fiscal_year_id and v_e.posting_date between starting_date and ending_date;
  if v_period.status <> 'open' then
    raise exception 'Period % of % is closed', v_period.period_no, v_fy.year;
  end if;

  -- 0166 · con el almacén del mes cerrado, sus compras ya no cambian
  if v_e.entry_type = 'normal' and exists (select 1 from erp.stock_months sm where sm.company_id = v_e.company_id and sm.status = 'closed'
       and sm.year = extract(year from v_e.posting_date)::int and sm.month = extract(month from v_e.posting_date)::int)
     and exists (select 1 from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id join erp.materials ma on ma.company_id = v_e.company_id
                 where l.entry_id = p_entry and ma.purchase_account = erp.stock_purchase_account(g.account_no)) then
    raise exception 'The warehouse of %/% (or a later month) is closed: reopen it to add moves',
      lpad(extract(month from v_e.posting_date)::text, 2, '0'), extract(year from v_e.posting_date);
  end if;

  select coalesce(max(entry_no), 0) + 1 into v_no
  from erp.journal_entries where fiscal_year_id = v_e.fiscal_year_id;

  update erp.journal_entries
  set status = 'posted', entry_no = v_no, posted_at = now()
  where id = p_entry;

  return v_no;
end $function$
;

CREATE OR REPLACE FUNCTION erp.year_closing_preview(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy       erp.fiscal_years;
  v_prev     erp.fiscal_years;
  v_next     erp.fiscal_years;
  v_done     erp.year_closings;
  v_checks   jsonb := '[]';
  v_n        int;
  v_txt      text;
  v_result   numeric;
  v_res_no   text := erp.result_account_no(p_company);
  v_pl       jsonb;
  v_close    jsonb;
  v_reg      jsonb;   -- v0.44.0: regularización de los grupos 8 y 9 (cuenta, saldo y su 13x)
begin
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then
    raise exception 'Fiscal year % does not exist', p_year;
  end if;
  select * into v_prev from erp.fiscal_years where company_id = p_company and year = p_year - 1;
  select * into v_next from erp.fiscal_years where company_id = p_company and year = p_year + 1;
  select * into v_done from erp.year_closings where fiscal_year_id = v_fy.id and status = 'posted';

  -- 1) COMPROBACIONES · error = impide cerrar · warning = hay que aceptarlo · info = solo informa
  if v_prev.id is not null and v_prev.status = 'open'
     and exists (select 1 from erp.journal_entries where fiscal_year_id = v_prev.id and status = 'posted') then
    v_checks := v_checks || jsonb_build_object('code', 'previous_year_open', 'severity', 'error', 'detail', p_year - 1);
  end if;

  select count(*) into v_n from erp.journal_entries where fiscal_year_id = v_fy.id and status = 'draft';
  if v_n > 0 then
    v_checks := v_checks || jsonb_build_object('code', 'draft_entries', 'severity', 'error', 'detail', v_n);
  end if;

  -- Trimestres de IVA / IGIC sin liquidar (después del cierre ya no se podrán contabilizar)
  select string_agg(x.tax || ' ' || x.q || 'T', ', ' order by x.tax, x.q) into v_txt
  from (select case s.tax_type when 'VAT' then 'IVA' else 'IGIC' end as tax, q
        from erp.tax_settlement_setup s cross join generate_series(1, 4) q
        where s.company_id = p_company
          and not exists (select 1 from erp.tax_settlements t
                          where t.company_id = p_company and t.tax_type = s.tax_type
                            and t.year = p_year and t.quarter = q and t.status = 'posted')) x;
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'unsettled_quarters', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- Saldos anómalos graves (p. ej. caja acreedora): se arrastrarían al año siguiente
  select string_agg(a.account_no, ', ' order by a.account_no) into v_txt
  from erp.balance_anomalies(p_company, p_year) a where a.severity = 'error';
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'anomalies', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.35.0 · Inmovilizado sin amortizar hasta el final del ejercicio (la amortización es un gasto del año: NRV 2.ª)
  select string_agg(a.code, ', ' order by a.code) into v_txt
  from erp.fixed_assets a
  where a.company_id = p_company and a.status = 'active' and a.start_date <= v_fy.ending_date
    and erp.asset_depr_at(a.id, v_fy.ending_date) > erp.asset_posted(a.id);
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'assets_not_depreciated', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.36.0 · Periodificaciones de un ejercicio anterior sin revertir (el gasto o el ingreso se quedaría en el balance)
  select string_agg(a.code, ', ' order by a.code) into v_txt
  from erp.accruals a
  where a.company_id = p_company and a.status = 'active' and a.cutoff_date < v_fy.starting_date;
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'accruals_unreversed', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.37.0 · Inventario sin contabilizar (hay existencias o compras de aprovisionamientos) y provisiones sin revisar
  if not exists (select 1 from erp.inventory_counts c where c.fiscal_year_id = v_fy.id and c.status = 'posted')
     -- (solo si la empresa tiene cuentas de existencias: una de servicios con alguna compra suelta no tiene almacén)
     and exists (select 1 from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^3[0-6]') then
    v_checks := v_checks || jsonb_build_object('code', 'inventory_not_counted', 'severity', 'warning', 'detail', p_year);
  end if;
  -- 0166 · meses de almacén abiertos: su material seguiría como gasto y la 31 y la 32, sin su saldo
  if v_fy.status = 'open' then
    v_txt := erp.stock_open_months(p_company, p_year);
    if v_txt is not null then
      v_checks := v_checks || jsonb_build_object('code', 'stock_months_open', 'severity', 'error', 'detail', v_txt);
    end if;
  end if;
  select string_agg(pv.code, ', ' order by pv.code) into v_txt
  from erp.provisions pv
  where pv.company_id = p_company and pv.status = 'active'
    and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date < v_fy.starting_date)
    and not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                    and m.movement_date between v_fy.starting_date and v_fy.ending_date);
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'provisions_not_reviewed', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.41.0 · Impuesto sobre Sociedades: va antes de la regularización (en modo estricto, sin él no se cierra)
  if v_fy.status = 'open' and erp.pre_tax_result(p_company, v_fy.id) <> 0
     and not exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then
    v_checks := v_checks || jsonb_build_object('code', 'corporate_tax_missing',
      'severity', case when (select control_mode from erp.companies where id = p_company) = 'strict' then 'error' else 'warning' end,
      'detail', p_year);
  end if;
  -- …y después de contabilizarlo, la 473 (retenciones y pagos a cuenta) tiene que quedar a cero
  if v_fy.status = 'open' and exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then
    select string_agg(g.account_no, ', ') into v_txt from (
      select g.account_no from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
      where e.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted' and e.entry_type not in ('closing_pl', 'closing')
        and g.account_no like '473%' group by g.account_no having sum(l.debit - l.credit) <> 0) g;
    if v_txt is not null then
      v_checks := v_checks || jsonb_build_object('code', 'withholdings_left', 'severity', 'warning', 'detail', v_txt);
    end if;
  end if;

  -- v0.42.0 · el resultado del año anterior sigue en la 129: la junta aún no lo ha repartido (Operaciones societarias)
  if v_fy.status = 'open' and erp.equity_bal(p_company, '129', v_fy.ending_date) <> 0 then
    v_checks := v_checks || jsonb_build_object('code', 'result_not_distributed', 'severity', 'warning',
      'detail', erp.equity_bal(p_company, '129', v_fy.ending_date));
  end if;

  -- v0.44.0 · subvenciones de capital sin imputar este año (Subvenciones): la parte del año iría al año siguiente
  if v_fy.status = 'open' and exists (select 1 from erp.grants g where g.company_id = p_company and g.kind = 'capital' and g.status = 'active') then
    declare gy jsonb := erp.grant_year_end_preview(p_company, v_fy.ending_date);
    begin
      if (gy->>'imputation_total')::numeric > 0 or (gy->>'tax_total')::numeric > 0 then
        v_checks := v_checks || jsonb_build_object('code', 'grants_not_imputed', 'severity', 'warning', 'detail', gy->>'imputation_total');
      end if;
    end;
  end if;

  -- v0.88.0 (AF-45) · el paso 9 del checklist («financiación») sigue pendiente: intereses sin devengar, préstamos sin
  --    reclasificar a corto o cuotas vencidas sin contabilizar. Es un aviso: se puede cerrar aceptándolo
  --    El detalle es el número de préstamos vivos (los mismos que cuenta el paso 9)
  select count(*) into v_n from erp.loans l where l.company_id = p_company and l.status = 'active' and l.start_date <= v_fy.ending_date;
  if v_fy.status = 'open' and v_n > 0 then
    declare pv jsonb := erp.loan_year_end_preview(p_company, v_fy.ending_date);
    begin
      if (pv->>'overdue')::int > 0 or (pv->>'accrual_total')::numeric <> 0 or (pv->>'reclassification_total')::numeric <> 0 then
        v_checks := v_checks || jsonb_build_object('code', 'financing_pending', 'severity', 'warning', 'detail', v_n);
      end if;
    end;
  end if;

  if not exists (select 1 from erp.gl_accounts where company_id = p_company and account_no = v_res_no) then
    v_checks := v_checks || jsonb_build_object('code', 'result_account_created', 'severity', 'info', 'detail', v_res_no);
  end if;
  if v_next.id is null then
    v_checks := v_checks || jsonb_build_object('code', 'next_year_created', 'severity', 'info', 'detail', p_year + 1);
  elsif v_next.status = 'closed' then
    v_checks := v_checks || jsonb_build_object('code', 'next_year_closed', 'severity', 'error', 'detail', p_year + 1);
  end if;

  -- 2) REGULARIZACIÓN: cada cuenta de gastos e ingresos se salda al lado contrario; la diferencia, a la 129
  select -coalesce(sum(b.balance), 0),
         coalesce(jsonb_agg(jsonb_build_object('account_no', b.account_no, 'account_name', b.account_name,
                    'debit', greatest(-b.balance, 0), 'credit', greatest(b.balance, 0)) order by b.account_no), '[]')
    into v_result, v_pl
  from erp.year_account_balances(v_fy.id) b
  where left(b.account_no, 1) in ('6', '7');
  if v_result <> 0 then
    v_pl := v_pl || jsonb_build_object('account_no', v_res_no, 'account_name', 'Resultado del ejercicio',
                      'debit', greatest(-v_result, 0), 'credit', greatest(v_result, 0));
  end if;

  -- 2b) v0.44.0 · REGULARIZACIÓN DE LOS GRUPOS 8 Y 9: cada cuenta se salda contra su 13x. La subcuenta 13x: la primera
  --     que haya o, si no, se crea al cerrar.
  --     v0.60.8 (AF-16): la 13x la decide erp.closing_equity_target (800/802/900/902 → 133; 810/812/910/912 → 1340;
  --     811/813/911/913 → 1341; 82/92 → 135; 84/94 → 13 del mismo tercer dígito; 83 → 130). Una cuenta 8 o 9 sin regla
  --     no se adivina: error group_89_without_rule (se regulariza a mano antes de cerrar)
  select string_agg(b.account_no, ', ' order by b.account_no) into v_txt
  from erp.year_account_balances(v_fy.id) b
  where left(b.account_no, 1) in ('8', '9') and b.balance <> 0 and erp.closing_equity_target(b.account_no) is null;
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'group_89_without_rule', 'severity', 'error', 'detail', v_txt);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('account_no', r.account_no, 'account_name', r.account_name, 'balance', r.balance,
                    'target', coalesce((select min(g.account_no) from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting'
                                         and g.account_no like r.tp || '%'),
                                       (select rpad(r.tp, posting_account_digits - 1, '0') || '1' from erp.companies where id = p_company)))
                  order by r.account_no), '[]')
    into v_reg
  from (select b.account_no, b.account_name, b.balance,
               erp.closing_equity_target(b.account_no) as tp
        from erp.year_account_balances(v_fy.id) b where left(b.account_no, 1) in ('8', '9')) r
  where r.tp is not null;
  v_pl := v_pl
    || (select coalesce(jsonb_agg(jsonb_build_object('account_no', x->>'account_no', 'account_name', x->>'account_name',
                  'debit', greatest(-(x->>'balance')::numeric, 0), 'credit', greatest((x->>'balance')::numeric, 0)) order by x->>'account_no'), '[]')
        from jsonb_array_elements(v_reg) x)
    || (select coalesce(jsonb_agg(jsonb_build_object('account_no', t.target, 'account_name', erp.closing_equity_name(t.target),
                  'debit', greatest(t.bal, 0), 'credit', greatest(-t.bal, 0)) order by t.target), '[]')
        from (select x->>'target' as target, sum((x->>'balance')::numeric) as bal from jsonb_array_elements(v_reg) x group by 1) t where t.bal <> 0);

  -- 3) CIERRE: saldos de balance (grupos 1 a 5) después de la regularización, saldados al lado contrario
  select coalesce(jsonb_agg(jsonb_build_object('account_no', c.account_no, 'account_name', c.account_name,
                    'debit', greatest(-c.balance, 0), 'credit', greatest(c.balance, 0)) order by c.account_no), '[]')
    into v_close
  from (
    select b.account_no, b.account_name,
           b.balance + case when b.account_no = v_res_no then -v_result else 0 end
                     + coalesce((select sum((x->>'balance')::numeric) from jsonb_array_elements(v_reg) x where x->>'target' = b.account_no), 0) as balance
    from erp.year_account_balances(v_fy.id) b
    where left(b.account_no, 1) between '1' and '5'
    union all   -- la 129 aún sin movimientos
    select v_res_no, 'Resultado del ejercicio', -v_result
    where v_result <> 0
      and not exists (select 1 from erp.year_account_balances(v_fy.id) b where b.account_no = v_res_no)
    union all   -- v0.44.0: la 13x aún sin movimientos
    select t.target, erp.closing_equity_name(t.target), t.bal
    from (select x->>'target' as target, sum((x->>'balance')::numeric) as bal from jsonb_array_elements(v_reg) x group by 1) t
    where t.bal <> 0 and not exists (select 1 from erp.year_account_balances(v_fy.id) b where b.account_no = t.target)
  ) c
  where c.balance <> 0;

  return jsonb_build_object(
    'year', p_year, 'status', v_fy.status,
    'closing_date', v_fy.ending_date, 'opening_date', v_fy.ending_date + 1,
    'checks', v_checks,
    'can_close', v_fy.status = 'open' and not exists (select 1 from jsonb_array_elements(v_checks) c where c->>'severity' = 'error'),
    'has_warnings', exists (select 1 from jsonb_array_elements(v_checks) c where c->>'severity' = 'warning'),
    'result', coalesce(v_done.result, v_result),
    'result_account_no', v_res_no,
    'closing_pl_lines', v_pl,
    'closing_lines', v_close,
    'closed', v_done.id is not null,
    'closing_id', v_done.id,
    'entries', case when v_done.id is null then null else jsonb_build_object(
       'closing_pl', (select entry_no from erp.journal_entries where id = v_done.closing_pl_entry_id),
       'closing',    (select entry_no from erp.journal_entries where id = v_done.closing_entry_id),
       'opening',    (select entry_no from erp.journal_entries where id = v_done.opening_entry_id)) end,
    'can_reopen', v_done.id is not null and coalesce(v_next.status, 'open') = 'open');
end $function$
;

CREATE OR REPLACE FUNCTION erp.closing_checklist(p_company uuid, p_year integer)
 RETURNS TABLE(step integer, code text, status text, detail jsonb, screen text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy    erp.fiscal_years;
  v_type  text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  v_n     int;
  v_m     int;
  v_txt   text;
begin
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found or not erp.can_read(p_company) then return; end if;

  -- 1) Liquidaciones de IVA / IGIC de los cuatro trimestres
  select count(*) into v_n from erp.tax_settlements s
  where s.company_id = p_company and s.year = p_year and s.status = 'posted' and s.tax_type = v_type;
  select count(*) into v_m from erp.invoices i where i.company_id = p_company and i.fiscal_year_id = v_fy.id;
  step := 1; code := 'settlements'; screen := 'settlement';
  status := case when v_n >= 4 then 'done' when v_m = 0 and v_n = 0 then 'na' else 'pending' end;
  detail := jsonb_build_object('settled', v_n, 'tax', v_type); return next;

  -- 2) Periodificaciones del año anterior revertidas
  select count(*) into v_n from erp.accruals a where a.company_id = p_company and a.status = 'active' and a.cutoff_date < v_fy.starting_date;
  step := 2; code := 'accruals_reversed'; screen := 'adjustments';
  status := case when v_n = 0 then 'done' else 'pending' end; detail := jsonb_build_object('pending', v_n); return next;

  -- 3) Amortización del inmovilizado hasta el 31/12
  select count(*), count(*) filter (where erp.asset_depr_at(a.id, v_fy.ending_date) > erp.asset_posted(a.id)) into v_m, v_n
  from erp.fixed_assets a where a.company_id = p_company and a.status = 'active' and a.start_date <= v_fy.ending_date;
  step := 3; code := 'depreciation'; screen := 'assets';
  status := case when v_m = 0 then 'na' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('assets', v_m, 'pending', v_n); return next;

  -- 4) Deterioro del inmovilizado: el valor recuperable lo estima la empresa
  step := 4; code := 'asset_impairment'; screen := 'assets';
  status := case when v_m = 0 then 'na' else 'review' end;
  detail := jsonb_build_object('impaired', (select count(distinct ev.asset_id) from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
                                            where ev.company_id = p_company and ev.kind = 'impairment' and a.status = 'active')); return next;

  -- 5) Periodificaciones del cierre (las de este año)
  select count(*) into v_n from erp.accruals a where a.company_id = p_company and a.status <> 'cancelled'
    and a.cutoff_date between v_fy.starting_date and v_fy.ending_date;
  step := 5; code := 'accruals'; screen := 'adjustments';
  status := case when v_n > 0 then 'done' else 'review' end; detail := jsonb_build_object('accruals', v_n); return next;

  -- 6) Deterioro de clientes: vencidas hace más de 6 meses sin deterioro, y deterioros de facturas ya cobradas
  select count(*) into v_n from erp.open_items(p_company, v_fy.ending_date) o
  where o.invoice_type = 'sale' and o.pending > 0 and o.due_date + interval '6 months' <= v_fy.ending_date
    and not exists (select 1 from erp.receivable_impairments i where i.invoice_id = o.invoice_id and i.status = 'active');
  select count(*) into v_m from erp.receivable_impairments i join erp.open_items(p_company, v_fy.ending_date) o on o.invoice_id = i.invoice_id
  where i.company_id = p_company and i.status = 'active' and i.method = 'individual' and o.pending <= 0;
  step := 6; code := 'bad_debts'; screen := 'adjustments';
  status := case when v_m > 0 then 'pending' when v_n > 0 then 'review' else 'done' end;
  detail := jsonb_build_object('overdue_6m', v_n, 'collected', v_m); return next;

  -- 7) Provisiones revisadas este año
  select count(*), count(*) filter (where not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                                                      and m.movement_date between v_fy.starting_date and v_fy.ending_date))
  into v_m, v_n from erp.provisions pv where pv.company_id = p_company and pv.status = 'active'
    and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date <= v_fy.ending_date);
  step := 7; code := 'provisions'; screen := 'adjustments';
  status := case when v_m = 0 then 'review' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('active', v_m, 'not_reviewed', v_n); return next;

  -- 8) Inventario del cierre (si hay existencias o compras de aprovisionamientos)
  select count(*) into v_n from erp.inventory_counts c where c.fiscal_year_id = v_fy.id and c.status = 'posted';
  -- v0.37.0 (0048): con cuentas de existencias, falta; sin ellas pero con compras de aprovisionamientos, revisar
  select count(*) into v_m from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^3[0-6]';
  -- v0.83.0 (0122) · AF-108: con el almacén activo, la 31 / 32 la deja el cierre mensual del almacén (post_inventory la
  -- rechaza, AF-105): no cuenta aquí. Sin otras existencias, el paso queda «revisar» (hay compras) o «no aplica».
  if exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= v_fy.ending_date) then
    select count(*) into v_m from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting'
      and g.account_no ~ '^3[0-6]' and g.account_no !~ '^3[12]';
    -- 0166: los meses abiertos y el deterioro anterior de la 31 y la 32 también son del inventario
    v_txt := erp.stock_open_months(p_company, p_year);
    if exists (select 1 from erp.inventory_preview(p_company, v_fy.ending_date) i where i.account_no ~ '^3[12]' and i.prev_impairment <> 0) then v_m := v_m + 1; end if;
  else v_txt := null;
  end if;
  step := 8; code := 'inventory'; screen := 'adjustments';
  status := case when v_txt is not null then 'pending' when v_n > 0 then 'done' when v_m > 0 then 'pending'
                 when exists (select 1 from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id
                              join erp.gl_accounts g on g.id = l.gl_account_id
                              where e.fiscal_year_id = v_fy.id and e.status = 'posted' and g.account_no ~ '^60[0-2]') then 'review'
                 else 'na' end;
  detail := jsonb_build_object('posted', v_n > 0, 'open_months', v_txt, 'stock_active', exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= v_fy.ending_date)); return next;

  -- 9) v0.43.0 · Financiación: intereses devengados y reclasificación a corto de los préstamos vivos (y ninguna cuota
  --    vencida sin contabilizar)
  select count(*) into v_m from erp.loans l where l.company_id = p_company and l.status = 'active' and l.start_date <= v_fy.ending_date;
  step := 9; code := 'financing'; screen := 'financing';
  if v_m = 0 then
    status := 'na'; detail := jsonb_build_object('loans', 0);
  else
    declare pv jsonb := erp.loan_year_end_preview(p_company, v_fy.ending_date);
    begin
      status := case when (pv->>'overdue')::int > 0 or (pv->>'accrual_total')::numeric <> 0 or (pv->>'reclassification_total')::numeric <> 0
                     then 'pending' else 'done' end;
      detail := jsonb_build_object('loans', v_m, 'accrual', pv->'accrual_total', 'reclassification', pv->'reclassification_total', 'overdue', pv->'overdue');
    end;
  end if;
  return next;

  -- 10) v0.44.0 · Subvenciones: la imputación del año de las de capital (después de la amortización, paso 3)
  select count(*) into v_m from erp.grants g where g.company_id = p_company and g.kind = 'capital' and g.status = 'active' and g.grant_date <= v_fy.ending_date;
  step := 10; code := 'grants'; screen := 'grants';
  if v_m = 0 then
    status := 'na'; detail := jsonb_build_object('grants', 0);
  else
    declare gy jsonb := erp.grant_year_end_preview(p_company, v_fy.ending_date);
    begin
      status := case when (gy->>'imputation_total')::numeric > 0 or (gy->>'tax_total')::numeric > 0 or (gy->>'depreciation_pending')::int > 0 then 'pending' else 'done' end;
      detail := jsonb_build_object('grants', v_m, 'imputation', gy->'imputation_total', 'depreciation_pending', gy->'depreciation_pending');
    end;
  end if;
  return next;

  -- 11) v0.89.0 · Activos financieros: intereses por el TIE, valor razonable de los de negociar y deterioro de los de coste
  select count(*), count(*) filter (where not exists (
           select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.event_date = v_fy.ending_date
             and e.kind = case a.category when 'amortized_cost' then 'interest' when 'trading' then 'fair_value' else 'impairment' end))
    into v_m, v_n
  from erp.financial_assets a where a.company_id = p_company and a.status = 'active' and a.purchase_date <= v_fy.ending_date;
  step := 11; code := 'financial_assets'; screen := 'investments';
  status := case when v_m = 0 then 'na' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('assets', v_m, 'pending', v_n); return next;

  -- 12) v0.91.0 · Diferencias de cambio: las partidas monetarias vivas en divisa (clientes y proveedores), al tipo del
  --     31-12. Pide el tipo de cierre de cada divisa viva; las no monetarias (anticipos 407, inmovilizado) no entran.
  select coalesce(jsonb_agg(distinct x.currency_code), '[]'::jsonb), count(*),
         count(*) filter (where not exists (select 1 from erp.invoice_fx_revaluations r
                                            where r.invoice_id = x.invoice_id and r.revaluation_date = v_fy.ending_date))
    into detail, v_m, v_n
  from erp.fx_open_items(p_company, v_fy.ending_date) x where x.pending_fc <> 0;
  step := 12; code := 'fx_differences'; screen := 'closing';
  status := case when v_m = 0 then 'na' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('currencies', detail, 'invoices', v_m, 'pending', v_n); return next;

  -- 13) Comprobaciones del auditor sin avisos ni errores
  select count(*), string_agg(c.code, ', ' order by c.sort) into v_n, v_txt
  from erp.run_audit_checks(p_company, p_year, v_fy.ending_date) c where c.status in ('warning', 'error');
  step := 13; code := 'audit_checks'; screen := 'checks';
  status := case when v_n = 0 then 'done' else 'pending' end; detail := jsonb_build_object('open', v_n, 'codes', v_txt); return next;

  -- 14) v0.41.0 · Impuesto sobre Sociedades (antes de la regularización)
  step := 14; code := 'corporate_tax'; screen := 'corporate_tax';
  status := case when exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then 'done'
                 when erp.pre_tax_result(p_company, v_fy.id) = 0 then 'na' else 'pending' end;
  detail := jsonb_build_object('pre_tax_result', erp.pre_tax_result(p_company, v_fy.id)); return next;

  -- 15) Cierre del ejercicio (regularización, cierre y apertura)
  step := 15; code := 'close'; screen := 'closing';
  status := case when v_fy.status = 'closed' then 'done' else 'pending' end;
  detail := jsonb_build_object('fiscal_year_status', v_fy.status); return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.post_inventory(p jsonb)
 RETURNS TABLE(count_id uuid, entry_no integer, variation numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'count_date')::date;
  v_fy      uuid;
  v_entry   uuid;
  v_count   uuid;
  x         jsonb;
  g         erp.gl_accounts;
  v_init    numeric; v_final numeric; v_imp numeric; v_prev numeric;
  v_var     uuid; v_alw uuid;
  v_n       int := 0;
  v_total   numeric := 0;
  v_no      int;
  v_missing text;
  v_stock   boolean; v_mine boolean; v_seen uuid[] := '{}';   -- 0166
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register inventories in this company'; end if;
  if v_date is null then raise exception 'The count date is required'; end if;
  v_fy := erp.adjust_fiscal_year(v_company, v_date);
  if exists (select 1 from erp.inventory_counts c where c.fiscal_year_id = v_fy and c.status = 'posted') then
    raise exception 'The inventory of this fiscal year is already posted: undo it first';
  end if;
  if jsonb_array_length(coalesce(p->'lines', '[]')) = 0 then raise exception 'The inventory needs at least one stock account'; end if;
  -- todas las cuentas con saldo tienen que estar en el recuento
  -- 0121 · AF-105: con el almacén activo, la 31 y la 32 las recoge cada mes el cierre de almacén (desde el kárdex);
  -- el inventario del cierre no las registra otra vez
  -- 0166: aquí sí se registra su deterioro, con el mismo saldo que dejó el kárdex y los meses del almacén cerrados
  v_stock := erp.stock_active(v_company, extract(year from v_date)::int, extract(month from v_date)::int);
  if v_stock and exists (select 1 from jsonb_array_elements(p->'lines') l join erp.gl_accounts sg on sg.company_id = v_company and sg.account_no = l->>'account_no'
                         where l->>'account_no' ~ '^3[12]' and round(coalesce((l->>'final_value')::numeric, 0), 2) <> erp.account_balance_in_year(sg.id, v_fy, v_date)) then
    raise exception 'With the warehouse active, accounts 31 and 32 come from the monthly warehouse close (the kardex): leave them out of the year-end count';
  end if;
  if v_stock and exists (select 1 from jsonb_array_elements(p->'lines') l where l->>'account_no' ~ '^3[12]') then
    v_missing := erp.stock_open_months(v_company, extract(year from v_date)::int, v_date);
    if v_missing is not null then raise exception 'Close the warehouse first (%): the impairment of accounts 31 and 32 is measured on its final stock', v_missing; end if;
  end if;
  -- 0166 · NRV 10.ª, 2: una materia prima no se deteriora si el producto en el que entra se venderá por encima de su coste
  select string_agg(l->>'account_no', ', ') into v_missing from jsonb_array_elements(p->'lines') l
  where l->>'account_no' ~ '^3[12]' and coalesce((l->>'impairment')::numeric, 0) > 0 and not coalesce((l->>'below_cost')::boolean, false);
  if v_missing is not null then
    raise exception 'Raw materials and supplies (%) are only impaired when the product they go into will be sold below cost: confirm it first', v_missing;
  end if;
  select string_agg(i.account_no, ', ') into v_missing from erp.inventory_preview(v_company, v_date) i
  where i.initial_value <> 0 and i.account_no not in (select l->>'account_no' from jsonb_array_elements(p->'lines') l)
    and not (i.account_no ~ '^3[12]' and v_stock and i.prev_impairment = 0);   -- 0166: con deterioro anterior, también: hay que revisarlo
  if v_missing is not null then raise exception 'Include every stock account with a balance in the count: %', v_missing; end if;

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (v_company, v_fy, v_date, 'Regularización de existencias al ' || to_char(v_date, 'DD/MM/YYYY'))
  returning id into v_entry;
  insert into erp.inventory_counts (company_id, fiscal_year_id, count_date, entry_id)
  values (v_company, v_fy, v_date, v_entry) returning id into v_count;

  for x in select * from jsonb_array_elements(p->'lines') loop
    select * into g from erp.gl_accounts
    where company_id = v_company and account_no = x->>'account_no' and account_type = 'posting';
    if not found or g.account_no !~ '^3[0-6]' then raise exception 'Account % is not a stock account (30-36)', x->>'account_no'; end if;
    v_final := round(coalesce((x->>'final_value')::numeric, 0), 2);
    v_imp := round(coalesce((x->>'impairment')::numeric, 0), 2);
    if v_final < 0 or v_imp < 0 then raise exception 'The count and the impairment cannot be negative'; end if;
    if v_imp > v_final then raise exception 'The impairment of % cannot exceed its value (%)', g.account_no, v_final; end if;
    v_init := erp.account_balance_in_year(g.id, v_fy, v_date);
    v_var := erp.inventory_account(v_company, g.account_no, 'variation');
    v_alw := erp.inventory_account(v_company, g.account_no, 'allowance');
    v_prev := case when v_alw = any (v_seen) then 0 else -erp.account_balance_in_year(v_alw, v_fy, v_date) end;   -- 0166: una sola vez por cuenta 39
    v_seen := v_seen || v_alw;
    v_mine := not (v_stock and g.account_no ~ '^3[12]');   -- la existencia de la 31 y la 32 ya la apuntó el almacén
    -- baja de la existencia inicial y alta de la final
    if v_init <> 0 and v_mine then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, v_company, v_n + 1, v_var, greatest(v_init, 0), greatest(-v_init, 0), 'Existencia inicial · ' || g.name),
        (v_entry, v_company, v_n + 2, g.id, greatest(-v_init, 0), greatest(v_init, 0), 'Existencia inicial · ' || g.name);
      v_n := v_n + 2;
    end if;
    if v_final > 0 and v_mine then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, v_company, v_n + 1, g.id, v_final, 0, 'Existencia final · ' || g.name),
        (v_entry, v_company, v_n + 2, v_var, 0, v_final, 'Existencia final · ' || g.name);
      v_n := v_n + 2;
    end if;
    -- deterioro: se revierte el anterior y se dota el nuevo
    if v_prev > 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, v_company, v_n + 1, v_alw, v_prev, 0, 'Reversión del deterioro anterior · ' || g.name),
        (v_entry, v_company, v_n + 2, erp.inventory_account(v_company, g.account_no, 'reversal'), 0, v_prev, 'Reversión del deterioro anterior · ' || g.name);
      v_n := v_n + 2;
    end if;
    if v_imp > 0 then
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
        (v_entry, v_company, v_n + 1, erp.inventory_account(v_company, g.account_no, 'expense'), v_imp, 0, 'Deterioro · ' || g.name),
        (v_entry, v_company, v_n + 2, v_alw, 0, v_imp, 'Deterioro · ' || g.name);
      v_n := v_n + 2;
    end if;
    insert into erp.inventory_count_lines (count_id, company_id, stock_account_id, variation_account_id, initial_value, final_value, impairment, prev_impairment)
    values (v_count, v_company, g.id, v_var, v_init, v_final, v_imp, v_prev);
    v_total := v_total + v_final - v_init;
  end loop;
  if v_n = 0 then raise exception 'Nothing to post: every stock account is zero'; end if;
  v_no := erp.adjust_finish(v_entry);
  count_id := v_count; entry_no := v_no; variation := v_total;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.audit_lines(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS TABLE(entry_id uuid, entry_no integer, posting_date date, k uuid, source text, account_no text, account_name text, debit numeric, credit numeric, tax_code text)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 20000
 SET search_path TO 'erp', 'public'
AS $function$
  with docs as (
    select i.entry_id as k, 1 as p, 'invoice' as s from erp.invoices i where i.company_id = p_company
    union all select s.entry_id, 2, 'settlement' from erp.tax_settlements s where s.company_id = p_company
    union all select p.entry_id, 3, 'pro_rata' from erp.pro_rata p where p.company_id = p_company
    -- v0.36.0: periodificaciones y deterioros (antes que los cobros: la insolvencia firme también lo es)
    union all select x, 4, 'accrual' from erp.accruals ac, unnest(array[ac.entry_id, ac.reversal_entry_id]) x where ac.company_id = p_company
    union all select x, 5, 'impairment' from erp.receivable_impairments ri, unnest(array[ri.entry_id, ri.end_entry_id]) x where ri.company_id = p_company
    union all select w.entry_id, 5, 'impairment' from erp.receivable_writeoffs w where w.company_id = p_company
    -- v0.37.0: provisiones · v0.36.0: existencias
    union all select pm.entry_id, 6, 'provision' from erp.provision_movements pm where pm.company_id = p_company
    union all select ic.entry_id, 7, 'inventory' from erp.inventory_counts ic where ic.company_id = p_company
    -- 0133 · v0.94.0: el recuento del comercio, la mercancía devuelta, las devoluciones esperadas y las liquidaciones de intermediarios
    union all select x, 7, 'inventory' from erp.goods_counts gc, unnest(array[gc.entry_id, gc.undo_entry_id]) x where gc.company_id = p_company
    union all select sr.stock_entry_id, 7, 'inventory' from erp.sales_returns sr where sr.company_id = p_company
    union all select x, 6, 'provision' from erp.return_months rm, unnest(rm.entry_ids) x where rm.company_id = p_company
    -- 0134 · v0.95.0: el grado de avance de los contratos y las retenciones de garantía
    union all select x, 4, 'accrual' from erp.contract_months cm, unnest(cm.entry_ids) x where cm.company_id = p_company
    union all select rv.entry_id, 13, 'payment' from erp.retention_moves rv where rv.company_id = p_company
    -- 0137 · v0.98.0: errores y cambios de criterio (con lo que se imputa después) y hechos posteriores
    union all select pa.entry_id, 4, 'accrual' from erp.prior_period_adjustments pa where pa.company_id = p_company and pa.entry_id is not null
    union all select pr2.entry_id, 4, 'accrual' from (select distinct x.entry_id from erp.prior_period_releases x where x.company_id = p_company) pr2
    union all select x, 4, 'accrual' from erp.subsequent_events se, unnest(se.entry_ids) x where se.company_id = p_company and cardinality(se.impairment_ids) = 0
    -- 0135 · v0.96.0: el trabajo en curso por horas y los suplidos
    union all select x, 4, 'accrual' from erp.job_months jm, unnest(jm.entry_ids) x where jm.company_id = p_company
    union all select ol.entry_id, 13, 'payment' from erp.outlays ol where ol.company_id = p_company
    union all select sl.entry_id, 13, 'payment' from erp.settlements sl where sl.company_id = p_company
    -- v0.41.0: Impuesto sobre Sociedades · v0.42.0: operaciones societarias
    union all select x, 8, 'corporate_tax' from erp.corporate_tax_returns ct, unnest(array[ct.current_entry_id, ct.deferred_entry_id]) x where ct.company_id = p_company
    union all select x, 9, 'equity' from erp.equity_operations eo, unnest(eo.entry_ids) x where eo.company_id = p_company
    -- v0.43.0: préstamos y arrendamiento financiero · v0.44.0: subvenciones
    union all select le.entry_id, 10, 'financing' from erp.loan_events le where le.company_id = p_company
    union all select ge.entry_id, 11, 'grant' from erp.grant_events ge where ge.company_id = p_company
    -- v0.38.0: nóminas y sus pagos
    union all select x, 12, 'payroll' from erp.payroll_runs pr, unnest(array[pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id]) x where pr.company_id = p_company
    union all select x, 13, 'payment' from erp.payments py, unnest(array[py.entry_id, py.cancel_entry_id]) x where py.cancelled_on is null and py.company_id = p_company and not py.linked
    union all select d.entry_id, 14, 'asset' from erp.asset_depreciations d where d.company_id = p_company
    union all select fa.disposal_entry_id, 14, 'asset' from erp.fixed_assets fa where fa.company_id = p_company
    union all select ae.entry_id, 14, 'asset' from erp.asset_events ae where ae.company_id = p_company
    -- 0166: los cierres y módulos que entry_is_manual ya conocía y aquí salían como asientos a mano
    union all select sm.entry_id, 7, 'inventory' from erp.stock_months sm where sm.company_id = p_company
    union all select x, 7, 'inventory' from erp.cost_months cm, unnest(array[cm.close_entry_id, cm.wip_entry_id]) x where cm.company_id = p_company
    union all select om.entry_id, 7, 'inventory' from erp.order_months om where om.company_id = p_company
    union all select ic2.entry_id, 7, 'inventory' from erp.internal_consumptions ic2 where ic2.company_id = p_company
    union all select x, 14, 'asset' from erp.asset_operations ao, unnest(ao.entry_ids) x where ao.company_id = p_company
    union all select fx.entry_id, 4, 'accrual' from erp.invoice_fx_revaluations fx where fx.company_id = p_company
    union all select x, 4, 'accrual' from erp.stay_accruals sa, unnest(array[sa.entry_id, sa.reversal_entry_id]) x where sa.company_id = p_company
    union all select x, 13, 'payment' from erp.stays st, unnest(array[st.deposit_entry_id, st.no_show_entry_id, st.cancel_entry_id]) x where st.company_id = p_company
    union all select x, 13, 'payment' from erp.daily_closes dc, unnest(dc.entry_ids) x where dc.company_id = p_company
    union all select be.entry_id, 13, 'payment' from erp.bill_events be where be.company_id = p_company
    union all select br.entry_id, 13, 'payment' from erp.bill_remittances br where br.company_id = p_company
  ), src as (
    select d.k, (array_agg(d.s order by d.p))[1] as s from docs d where d.k is not null group by d.k
  )
  select e.id, e.entry_no, e.posting_date, coalesce(e.reversal_of, e.id),
         coalesce(src.s, case when (case when e.reversal_of is null then e.import_batch_id
                                         else (select o.import_batch_id from erp.journal_entries o where o.id = e.reversal_of) end)
                                   is not null then 'import' else 'manual' end),
         l.account_no, l.name, l.debit, l.credit, l.tax_code
  -- primero los asientos del ejercicio (por su índice) y después los apuntes de cada asiento (por su índice):
  -- v0.52.3 · así no se recorren los apuntes ni los asientos de toda la base, que crecen con las demás empresas
  from (select e.* from erp.journal_entries e
        where e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
          and e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
          and (p_to_date is null or e.posting_date <= p_to_date) and erp.can_report(p_company)
        offset 0) e
  left join src on src.k = coalesce(e.reversal_of, e.id)
  cross join lateral (
    select g.account_no, g.name, jl.debit, jl.credit, jl.tax_code
    from erp.journal_lines jl join erp.gl_accounts g on g.id = jl.gl_account_id
    where jl.entry_id = e.id
    offset 0) l
$function$
;

CREATE OR REPLACE FUNCTION erp.audit_lines_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS SETOF erp.audit_line
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 20000
 SET search_path TO 'erp', 'public'
AS $function$
  with docs as (
    select i.entry_id as k, 1 as p, 'invoice' as s from erp.invoices i where i.company_id = p_company
    union all select s.entry_id, 2, 'settlement' from erp.tax_settlements s where s.company_id = p_company
    union all select p.entry_id, 3, 'pro_rata' from erp.pro_rata p where p.company_id = p_company
    -- v0.36.0: periodificaciones y deterioros (antes que los cobros: la insolvencia firme también lo es)
    union all select x, 4, 'accrual' from erp.accruals ac, unnest(array[ac.entry_id, ac.reversal_entry_id]) x where ac.company_id = p_company
    union all select x, 5, 'impairment' from erp.receivable_impairments ri, unnest(array[ri.entry_id, ri.end_entry_id]) x where ri.company_id = p_company
    union all select w.entry_id, 5, 'impairment' from erp.receivable_writeoffs w where w.company_id = p_company
    -- v0.37.0: provisiones · v0.36.0: existencias
    union all select pm.entry_id, 6, 'provision' from erp.provision_movements pm where pm.company_id = p_company
    union all select ic.entry_id, 7, 'inventory' from erp.inventory_counts ic where ic.company_id = p_company
    -- 0133 · v0.94.0: el recuento del comercio, la mercancía devuelta, las devoluciones esperadas y las liquidaciones de intermediarios
    union all select x, 7, 'inventory' from erp.goods_counts gc, unnest(array[gc.entry_id, gc.undo_entry_id]) x where gc.company_id = p_company
    union all select sr.stock_entry_id, 7, 'inventory' from erp.sales_returns sr where sr.company_id = p_company
    union all select x, 6, 'provision' from erp.return_months rm, unnest(rm.entry_ids) x where rm.company_id = p_company
    -- 0134 · v0.95.0: el grado de avance de los contratos y las retenciones de garantía
    union all select x, 4, 'accrual' from erp.contract_months cm, unnest(cm.entry_ids) x where cm.company_id = p_company
    union all select rv.entry_id, 13, 'payment' from erp.retention_moves rv where rv.company_id = p_company
    -- 0137 · v0.98.0: errores y cambios de criterio (con lo que se imputa después) y hechos posteriores
    union all select pa.entry_id, 4, 'accrual' from erp.prior_period_adjustments pa where pa.company_id = p_company and pa.entry_id is not null
    union all select pr2.entry_id, 4, 'accrual' from (select distinct x.entry_id from erp.prior_period_releases x where x.company_id = p_company) pr2
    union all select x, 4, 'accrual' from erp.subsequent_events se, unnest(se.entry_ids) x where se.company_id = p_company and cardinality(se.impairment_ids) = 0
    -- 0135 · v0.96.0: el trabajo en curso por horas y los suplidos
    union all select x, 4, 'accrual' from erp.job_months jm, unnest(jm.entry_ids) x where jm.company_id = p_company
    union all select ol.entry_id, 13, 'payment' from erp.outlays ol where ol.company_id = p_company
    union all select sl.entry_id, 13, 'payment' from erp.settlements sl where sl.company_id = p_company
    -- v0.41.0: Impuesto sobre Sociedades · v0.42.0: operaciones societarias
    union all select x, 8, 'corporate_tax' from erp.corporate_tax_returns ct, unnest(array[ct.current_entry_id, ct.deferred_entry_id]) x where ct.company_id = p_company
    union all select x, 9, 'equity' from erp.equity_operations eo, unnest(eo.entry_ids) x where eo.company_id = p_company
    -- v0.43.0: préstamos y arrendamiento financiero · v0.44.0: subvenciones
    union all select le.entry_id, 10, 'financing' from erp.loan_events le where le.company_id = p_company
    union all select ge.entry_id, 11, 'grant' from erp.grant_events ge where ge.company_id = p_company
    -- v0.38.0: nóminas y sus pagos
    union all select x, 12, 'payroll' from erp.payroll_runs pr, unnest(array[pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id]) x where pr.company_id = p_company
    union all select x, 13, 'payment' from erp.payments py, unnest(array[py.entry_id, py.cancel_entry_id]) x where py.cancelled_on is null and py.company_id = p_company and not py.linked
    union all select d.entry_id, 14, 'asset' from erp.asset_depreciations d where d.company_id = p_company
    union all select fa.disposal_entry_id, 14, 'asset' from erp.fixed_assets fa where fa.company_id = p_company
    union all select ae.entry_id, 14, 'asset' from erp.asset_events ae where ae.company_id = p_company
    -- 0166: los cierres y módulos que entry_is_manual ya conocía y aquí salían como asientos a mano
    union all select sm.entry_id, 7, 'inventory' from erp.stock_months sm where sm.company_id = p_company
    union all select x, 7, 'inventory' from erp.cost_months cm, unnest(array[cm.close_entry_id, cm.wip_entry_id]) x where cm.company_id = p_company
    union all select om.entry_id, 7, 'inventory' from erp.order_months om where om.company_id = p_company
    union all select ic2.entry_id, 7, 'inventory' from erp.internal_consumptions ic2 where ic2.company_id = p_company
    union all select x, 14, 'asset' from erp.asset_operations ao, unnest(ao.entry_ids) x where ao.company_id = p_company
    union all select fx.entry_id, 4, 'accrual' from erp.invoice_fx_revaluations fx where fx.company_id = p_company
    union all select x, 4, 'accrual' from erp.stay_accruals sa, unnest(array[sa.entry_id, sa.reversal_entry_id]) x where sa.company_id = p_company
    union all select x, 13, 'payment' from erp.stays st, unnest(array[st.deposit_entry_id, st.no_show_entry_id, st.cancel_entry_id]) x where st.company_id = p_company
    union all select x, 13, 'payment' from erp.daily_closes dc, unnest(dc.entry_ids) x where dc.company_id = p_company
    union all select be.entry_id, 13, 'payment' from erp.bill_events be where be.company_id = p_company
    union all select br.entry_id, 13, 'payment' from erp.bill_remittances br where br.company_id = p_company
  ), src as (
    select d.k, (array_agg(d.s order by d.p))[1] as s from docs d where d.k is not null group by d.k
  )
, ents as (
    -- los asientos del ejercicio (por su índice), con su origen
    select e.id, e.entry_no, e.posting_date, coalesce(e.reversal_of, e.id) as k,
           coalesce(src.s, case when (case when e.reversal_of is null then e.import_batch_id
                                           else (select o.import_batch_id from erp.journal_entries o where o.id = e.reversal_of) end)
                                     is not null then 'import' else 'manual' end) as source
    from (select e.* from erp.journal_entries e
          where e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
            and e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
            and (p_to_date is null or e.posting_date <= p_to_date) and erp.can_report(p_company)
          offset 0) e
    left join src on src.k = coalesce(e.reversal_of, e.id)
  ), lines as (
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from erp.journal_lines l
    where l.company_id = p_company
      and l.gl_account_id in (select g.id from erp.gl_accounts g where g.company_id = p_company and g.account_no like '47%')
    union
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from erp.journal_lines l
    where l.company_id = p_company and l.tax_code is not null
    union
    select l.id, l.entry_id, l.gl_account_id, l.debit, l.credit, l.tax_code
    from ents e cross join lateral (select jl.* from erp.journal_lines jl where jl.entry_id = e.id offset 0) l
    where e.source = 'manual'
  )
  select e.id, e.entry_no, e.posting_date, e.k, e.source, g.account_no, g.name, l.debit, l.credit, l.tax_code
  from lines l
  join ents e on e.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id;
$function$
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
                       -- 0166: los cierres de almacén, costes y pedidos, y el consumo interno de cocina
                       or exists (select 1 from erp.stock_months sm where sm.entry_id = e.id)
                       or exists (select 1 from erp.cost_months cm where e.id in (cm.close_entry_id, cm.wip_entry_id))
                       or exists (select 1 from erp.order_months om where om.entry_id = e.id)
                       or exists (select 1 from erp.internal_consumptions ic2 where ic2.entry_id = e.id)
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
        select coalesce(lm.acc, k.acc) as acc, coalesce(k.book, lm.book, 0) as book, coalesce(lm.ledger, 0) as ledger
        from (select acc, coalesce(sum(coalesce(plan, amount)) filter (where module), 0) as book, sum(amount) as ledger from lm group by acc) lm
        -- 0166: con el almacén activo, la 31 y la 32 se comparan con el valor del kárdex al último mes cerrado
        full join (select b.acc, b.book from erp.stock_kardex_balance(p_company, v_to) b where r.code = 'inventory_ledger') k on k.acc = lm.acc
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

-- Las dos compras de Salsas que dejaban sin cierre su mes de almacén. Solo cambia al volver a cargar el caso
CREATE OR REPLACE FUNCTION erp.fx_case_salsas(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  cust uuid; spice uuid; chili uuid; f uuid; v_407 uuid; v_adv text;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.invoices where company_id = e and currency_code <> 'EUR') then return; end if;
  if not exists (select 1 from erp.loans where company_id = e and kind = 'leasing') then return; end if;
  v_407 := erp.adjust_account(e, '407', 'Anticipos a proveedores');
  v_adv := (select account_no from erp.gl_accounts where id = v_407);
  select partner_id into cust  from erp.create_partner(e, 'customer', 'Hot Sauce Imports (ficticio)', null, 'non_eu');
  select partner_id into spice from erp.create_partner(e, 'vendor',   'Spice Traders (ficticio)', null, 'non_eu');
  select partner_id into chili from erp.create_partner(e, 'vendor',   'Chili Growers Co. (ficticio)', null, 'non_eu');

  -- 50. La venta de exportación en dólares
  select invoice_id into f from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'document_kind', 'invoice',
    'partner_id', cust, 'invoice_date', '2026-09-15', 'description', 'Exportación de salsas · 10.000 USD a 1,10 (tipo ficticio)',
    'currency_code', 'USD', 'fx_rate', 1.10,
    'lines', jsonb_build_array(jsonb_build_object('account_no', '70100001', 'amount', 10000, 'tax_code', 'IGIC_EXP',
                                                  'description', 'Salsas para exportación'))));
  perform erp.case_mark(e, 50);
  -- 51. El cobro parcial: 6.000 USD
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'collection', 'partner_id', cust,
    'payment_date', '2026-10-15', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.05,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount_fc', 6000))));
  perform erp.case_mark(e, 51);
  -- 52. La compra de especias en dólares (0166: con su material, que entra en el almacén y sale entero a la molienda)
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'ESPECIAS', 'name', 'Especias', 'name_en', 'Spices', 'unit', 'kg',
    'stock_account', '310', 'purchase_account', '601', 'sort', 20));
  select invoice_id into f from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice',
    'partner_id', spice, 'invoice_date', '2026-11-15', 'external_document_no', 'ST-2026-1115',
    'description', 'Especias · 5.000 USD a 1,06 (tipo ficticio)', 'currency_code', 'USD', 'fx_rate', 1.06,
    'lines', jsonb_build_array(jsonb_build_object('account_no', '60100001', 'amount', 5000, 'tax_code', 'IGIC_NS',
                                                  'description', 'Especias · 500 kg', 'material', 'ESPECIAS', 'quantity', 500))));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ESPECIAS', 'kind', 'issue', 'date', '2026-11-15', 'qty', 500,
    'center', '02', 'note', 'Especias a la molienda'));
  perform erp.case_mark(e, 52);
  -- 53. El anticipo de 2.000 USD a otro proveedor: factura de anticipo y su pago el mismo día (sin diferencia)
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', chili,
    'payment_date', '2026-12-01', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.07,
    'applications', jsonb_build_array(jsonb_build_object('amount_fc', 2000, 'invoice_id',
      (select invoice_id from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice',
         'partner_id', chili, 'invoice_date', '2026-12-01', 'external_document_no', 'CG-2026-1201', 'is_advance', true,
         'description', 'Anticipo de chiles para 2027 · 2.000 USD a 1,07 (tipo ficticio)', 'currency_code', 'USD', 'fx_rate', 1.07,
         'lines', jsonb_build_array(jsonb_build_object('account_no', v_adv, 'amount', 2000, 'tax_code', 'IGIC_NS',
                                                       'description', 'Anticipo de chiles')))))))));
  perform erp.case_mark(e, 53);
  -- 54. El pago de los 5.000 USD de las especias
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', spice,
    'payment_date', '2026-12-20', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.04,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount_fc', 5000))));
  perform erp.case_mark(e, 54);
end $function$
;

CREATE OR REPLACE FUNCTION erp.fin4_case_stage(e uuid, p_stage integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f erp.invoices; v uuid; q int;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if p_stage = 1 then
    -- 56. Se cobra una factura que estaba pendiente (si no, el banco no llega) y se paga el seguro de 2027, entero a gasto: el error
    select i.* into f from erp.invoices i where i.company_id = e and i.invoice_no = 'F-2026-0002';
    perform erp.case_payment(e, 'collection', f.partner_id, '2026-12-15', f.id);
    perform erp.case_entry(e, '2026-12-28', 'Seguro de la fábrica de 2027 · cargado entero a gasto de 2026', '[["62500001", 2400, 0], ["57200001", 0, 2400]]');
    perform erp.case_mark(e, 56);
  elsif p_stage = 2 then
    -- Los pasos de cierre que quedaban: 42, 48, 49 y 55
    perform erp.post_depreciation(e, '2026-12-31');                                       perform erp.case_mark(e, 49);
    perform erp.loan_year_end(e, '2026-12-31');                                           perform erp.case_mark(e, 48);
    perform erp.fa_year_end(jsonb_build_object('company_id', e, 'date', '2026-12-31', 'values', jsonb_build_array(
      jsonb_build_object('asset_id', (select x.id from erp.financial_assets x where x.company_id = e and x.code = 'ACC-01'), 'unit_price', 10.80),
      jsonb_build_object('asset_id', (select x.id from erp.financial_assets x where x.company_id = e and x.code = 'PART-01'), 'recoverable', 2600))));
    perform erp.case_mark(e, 42);
    perform erp.fx_year_end(e, '2026-12-31', '{"USD": 1.08}');                            perform erp.case_mark(e, 55);
    -- 57. Lo que ajusta: el concurso de un cliente mediano: el que debe lo más cercano a 15.000 € (v1.0.0; antes, el que más debía) · 58. Lo que solo se cuenta: el incendio
    select i.partner_id into v from erp.open_items(e, '2026-12-31') i where i.invoice_type = 'sale' group by i.partner_id order by abs(sum(i.pending) - 15000), sum(i.pending) limit 1;
    perform erp.register_subsequent_event(jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-02-15', 'kind', 'adjusts',
      'description', 'Un cliente entra en concurso de acreedores', 'partner_id', v,
      'notes', 'Ya no podía pagar en diciembre: la deuda existía el 31-12.'));
    perform erp.case_mark(e, 57);
    perform erp.register_subsequent_event(jsonb_build_object('company_id', e, 'year', 2026, 'event_date', '2027-03-10', 'kind', 'disclosure',
      'description', 'Incendio en el almacén de envases', 'estimated_effect', 15000, 'notes', 'Cubierto en parte por el seguro.'));
  elsif p_stage = 3 then
    -- 59. El impuesto y el cierre de 2026 · 60. La formulación
    for q in 1..4 loop perform erp.post_tax_settlement(e, 'IGIC', 2026, q); end loop;
    perform erp.corporate_tax_post(e, 2026);
    perform erp.close_fiscal_year(e, 2026, true);
    perform erp.case_mark(e, 59);
    perform erp.formulate_accounts(e, 2026, '2027-03-31');
  elsif p_stage = 4 then
    -- 61. El molino durará 6 años y no 10 (y la amortización de enero, ya con la cuota nueva)
    select a.id into v from erp.fixed_assets a where a.company_id = e and a.name = 'Molino';
    perform erp.estimate_change(jsonb_build_object('asset_id', v, 'date', '2027-01-01', 'new_life_months', 72,
      'reason', 'Se desgasta más de lo previsto: durará 6 años en total, y no 10'));
    perform erp.post_depreciation(e, '2027-01-31');
    perform erp.case_mark(e, 61);
    -- 62. El aceite, de precio medio a FIFO
    perform erp.inventory_method_change(e, '2027-01-01', 'fifo', 'Materias primas · de precio medio a FIFO');
    perform erp.case_mark(e, 62);
    -- 63. Pimienta comprada a la empresa del socio por 6.000: vale 5.000
    select partner_id into v from erp.create_partner(e, 'vendor', 'Finca El Socio, S.L. (ficticia)', 'B38211090');
    perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'PIMIENTA', 'name', 'Pimienta', 'name_en', 'Pepper', 'unit', 'kg',   -- 0166
      'stock_account', '310', 'purchase_account', '601', 'sort', 30));
    perform erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice', 'partner_id', v,
      'invoice_date', '2027-02-05', 'external_document_no', 'FES-2027-001', 'description', 'Pimienta · 1.000 kg a la empresa del socio',
      'related_party', true, 'relation', 'shareholder_company', 'fair_value', 5000,
      'lines', '[{"account_no": "60100001", "amount": 6000, "tax_code": "IGIC7", "description": "Pimienta · 1.000 kg", "material": "PIMIENTA", "quantity": 1000}]'::jsonb));
    perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'PIMIENTA', 'kind', 'issue', 'date', '2027-02-05', 'qty', 1000,
      'center', '02', 'note', 'Pimienta a la molienda'));
    perform erp.case_mark(e, 63);
    -- 64. El error del seguro, descubierto en abril, y los cuatro meses ya pasados
    v := (erp.prior_period_adjustment(jsonb_build_object('company_id', e, 'kind', 'error', 'affected_year', 2026, 'date', '2027-04-20',
      'description', 'El seguro de 2027 se cargó entero a gasto de 2026', 'account_no', '480', 'amount', 2400, 'tax_rate', 25,
      'release_account_no', '62500001', 'release_start', '2027-01-01', 'release_months', 12))->>'id')::uuid;
    perform erp.prior_period_release(v, '2027-04-30');
    perform erp.case_mark(e, 64);
  end if;
end $function$
;

-- Un abono en la 601, la 602 o sus 606, 608 y 609 de una factura que trajo material tiene que decir de qué material es:
-- si no, el almacén se queda con el valor de antes
create or replace function erp.stock_credit_guard(p_invoice uuid) returns void
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_inv erp.invoices; v_mats text; v_acc text;
begin
  select * into v_inv from erp.invoices where id = p_invoice;
  if v_inv.id is null or not erp.can_write(v_inv.company_id) or v_inv.corrected_invoice_id is null then return; end if;
  select string_agg(distinct m.code, ', ') into v_mats from erp.stock_moves b join erp.materials m on m.id = b.material_id
  where b.invoice_id = v_inv.corrected_invoice_id and b.kind = 'purchase';
  if v_mats is null then return; end if;
  select min(g.account_no) into v_acc from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id
  where l.invoice_id = p_invoice and l.material_id is null and l.advance_invoice_id is null
    and (erp.stock_purchase_account(g.account_no) is not null
         -- la 6080, la 6090 y la 6060 son de mercaderías: solo si la factura también las traía
         or (g.account_no ~ '^60[689]' and not exists (select 1 from erp.invoice_lines o join erp.gl_accounts og on og.id = o.gl_account_id
                                                       where o.invoice_id = v_inv.corrected_invoice_id and og.account_no like '600%')));
  if v_acc is not null then
    raise exception 'The corrected invoice brought material (%) into the warehouse: choose the material in the line of account %, with its quantity if it goes back to the vendor', v_mats, v_acc;
  end if;
end $$;

-- Los meses de almacén del año que siguen abiertos con existencias que cambian o sin cuadrar («05/2026, 06/2026»)
create or replace function erp.stock_open_months(p_company uuid, p_year int, p_to date default null) returns text
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_start date; d date; s jsonb; v text;
begin
  if p_company is null or not erp.can_read(p_company) then return null; end if;
  select date_trunc('month', start_date)::date into v_start from erp.stock_settings where company_id = p_company;
  if v_start is null then return null; end if;
  for d in select g::date from generate_series(greatest(v_start, make_date(p_year, 1, 1)), coalesce(p_to, make_date(p_year, 12, 31)), interval '1 month') g
           where not exists (select 1 from erp.stock_months m where m.company_id = p_company and m.status = 'closed'
                             and m.year = extract(year from g)::int and m.month = extract(month from g)::int) loop
    s := erp.stock_month(p_company, extract(year from d)::int, extract(month from d)::int);
    if not (s#>>'{check,balanced}')::boolean or exists (select 1 from jsonb_array_elements(s->'accounts') a where (a->>'variation')::numeric <> 0) then
      v := concat_ws(', ', v, to_char(d, 'MM/YYYY'));
    end if;
  end loop;
  return v;
end $$;

do $$ declare f text; begin
  foreach f in array array['stock_valuate(uuid, text)', 'stock_shares(jsonb, jsonb, numeric)', 'stock_kardex_balance(uuid, date)'] loop
    execute format('revoke execute on function erp.%s from anon, authenticated, public', f);
  end loop;
  foreach f in array array['stock_credit_guard(uuid)', 'stock_purchase_account(text)', 'stock_previous_balance(uuid)', 'stock_open_months(uuid, integer, date)'] loop
    execute format('revoke execute on function erp.%s from anon, public', f);
    execute format('grant execute on function erp.%s to authenticated', f);
  end loop;
end $$;
notify pgrst, 'reload schema';
